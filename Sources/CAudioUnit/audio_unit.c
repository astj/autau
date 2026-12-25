#include "audio_unit.h"

#include <apple_audio.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { kMaxChannels = 2 };
static const char *const kStateKey = "autau";

typedef struct {
  AURenderCallback callback;
  void *context;
} render_notification;

/// Something the audio thread reads. Never changes once it can be seen; a new one takes its place.
typedef struct shared {
  struct shared *next_retired;
} shared;

typedef struct {
  shared shared;
  HostCallbackInfo info;
} host_callbacks;

typedef struct {
  shared shared;
  UInt32 count;
  render_notification items[];
} notification_list;

typedef struct {
  AudioUnitPropertyID property;
  AudioUnitPropertyListenerProc callback;
  void *context;
} property_listener;

struct aau_unit {
  /// Must be first: the host only knows this part.
  AudioComponentPlugInInterface interface;
  atomic_int references;
  AudioComponentDescription description;
  AudioComponentInstance instance;
  const aau_core_functions *functions;
  void *core;
  ark_kernel *kernel;

  /// Held by everything but rendering. Recursive, as listeners may call back.
  pthread_mutex_t mutex;
  AUPreset preset;
  property_listener *listeners;
  UInt32 listener_count;

  // Used by the audio thread. The first three change only while there is no rendering.
  AudioStreamBasicDescription format;
  UInt32 max_frames;
  float *buffers[kMaxChannels];
  atomic_bool is_initialized;
  atomic_bool is_offline;
  _Atomic OSStatus last_error;

  // Either may be NULL.
  _Atomic(host_callbacks *) host;
  _Atomic(notification_list *) notifications;
  /// How many threads are rendering, and may use what is shared.
  atomic_int readers;
  shared *retired;
};

// MARK: Helpers

static AudioStreamBasicDescription make_format(double sample_rate, UInt32 channels) {
  AudioStreamBasicDescription format = {0};
  format.mSampleRate = sample_rate;
  format.mFormatID = kAudioFormatLinearPCM;
  format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
  format.mBytesPerPacket = format.mBytesPerFrame = sizeof(float);
  format.mFramesPerPacket = 1;
  format.mChannelsPerFrame = channels;
  format.mBitsPerChannel = 8 * sizeof(float);
  return format;
}

static bool is_supported(const AudioStreamBasicDescription *format) {
  // Whether the only channel is interleaved makes no difference.
  const UInt32 ignored = format->mChannelsPerFrame == 1 ? kAudioFormatFlagIsNonInterleaved : 0;
  const UInt32 flags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
  return isfinite(format->mSampleRate) && format->mSampleRate >= 1000 && format->mSampleRate <= 1e6 &&
         format->mFormatID == kAudioFormatLinearPCM && (format->mFormatFlags | ignored) == (flags | ignored) &&
         format->mBytesPerPacket == sizeof(float) && format->mBytesPerFrame == sizeof(float) && format->mFramesPerPacket == 1 &&
         format->mBitsPerChannel == 8 * sizeof(float) && format->mChannelsPerFrame >= 1 && format->mChannelsPerFrame <= kMaxChannels;
}

static void notify(aau_unit *unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element) {
  // Listeners may remove themselves.
  UInt32 count = 0;
  pthread_mutex_lock(&unit->mutex);
  property_listener *listeners = malloc((unit->listener_count + 1) * sizeof *listeners);
  for (UInt32 i = 0; listeners && i < unit->listener_count; i++) {
    if (unit->listeners[i].property == property) listeners[count++] = unit->listeners[i];
  }
  pthread_mutex_unlock(&unit->mutex);
  for (UInt32 i = 0; i < count; i++) {
    listeners[i].callback(listeners[i].context, unit->instance, property, scope, element);
  }
  free(listeners);
}

static CFStringRef create_string(const char *string) { return CFStringCreateWithCString(NULL, string, kCFStringEncodingUTF8); }

static void set_value(CFMutableDictionaryRef dictionary, const char *key, CFTypeRef value) {
  CFStringRef name = create_string(key);
  if (name && value) CFDictionarySetValue(dictionary, name, value);
  if (name) CFRelease(name);
}

static void set_number(CFMutableDictionaryRef dictionary, const char *key, SInt32 value) {
  CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &value);
  set_value(dictionary, key, number);
  if (number) CFRelease(number);
}

/// NULL when there is none of that type.
static CFTypeRef get_value(CFDictionaryRef dictionary, const char *key, CFTypeID type) {
  CFStringRef name = create_string(key);
  if (!name) return NULL;
  CFTypeRef value = CFDictionaryGetValue(dictionary, name);
  CFRelease(name);
  return value && CFGetTypeID(value) == type ? value : NULL;
}

static bool has_number(CFDictionaryRef dictionary, const char *key, SInt32 expected) {
  CFNumberRef number = get_value(dictionary, key, CFNumberGetTypeID());
  SInt32 value;
  return number && CFNumberGetValue(number, kCFNumberSInt32Type, &value) && value == expected;
}

static void free_retired(aau_unit *unit) {
  // Whoever starts to render from here on finds what is current, so the rest is free if nobody renders now.
  if (atomic_load(&unit->readers) != 0) return;
  while (unit->retired) {
    shared *next = unit->retired->next_retired;
    free(unit->retired);
    unit->retired = next;
  }
}

/// Frees `old`, which must not be current any more, once it is not used.
static void retire(aau_unit *unit, shared *old) {
  if (old) {
    old->next_retired = unit->retired;
    unit->retired = old;
  }
  free_retired(unit);
}

// MARK: State

static OSStatus save_state(aau_unit *unit, CFPropertyListRef *result) {
  size_t size = 0;
  void *state = unit->functions->copy_state(unit->core, &size);
  CFDataRef data = state ? CFDataCreate(NULL, state, (CFIndex)size) : NULL;
  CFDataRef parameters = CFDataCreate(NULL, NULL, 0);
  free(state);
  CFMutableDictionaryRef dictionary =
      CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  const bool is_complete = data && parameters && dictionary;
  if (is_complete) {
    set_number(dictionary, kAUPresetVersionKey, 0);
    set_number(dictionary, kAUPresetTypeKey, (SInt32)unit->description.componentType);
    set_number(dictionary, kAUPresetSubtypeKey, (SInt32)unit->description.componentSubType);
    set_number(dictionary, kAUPresetManufacturerKey, (SInt32)unit->description.componentManufacturer);
    set_value(dictionary, kAUPresetNameKey, unit->preset.presetName);
    set_value(dictionary, kAUPresetDataKey, parameters);
    set_value(dictionary, kStateKey, data);
    *result = dictionary;
  } else if (dictionary) {
    CFRelease(dictionary);
  }
  if (data) CFRelease(data);
  if (parameters) CFRelease(parameters);
  return is_complete ? noErr : kAudio_MemFullError;
}

static void set_preset(aau_unit *unit, SInt32 number, CFStringRef name) {
  CFRetain(name);
  CFRelease(unit->preset.presetName);
  unit->preset.presetNumber = number;
  unit->preset.presetName = name;
  notify(unit, kAudioUnitProperty_PresentPreset, kAudioUnitScope_Global, 0);
}

static OSStatus restore_state(aau_unit *unit, CFPropertyListRef list) {
  if (!list || CFGetTypeID(list) != CFDictionaryGetTypeID()) return kAudioUnitErr_InvalidPropertyValue;
  CFDictionaryRef dictionary = list;
  if (!has_number(dictionary, kAUPresetVersionKey, 0) ||
      !has_number(dictionary, kAUPresetSubtypeKey, (SInt32)unit->description.componentSubType) ||
      !has_number(dictionary, kAUPresetManufacturerKey, (SInt32)unit->description.componentManufacturer)) {
    return kAudioUnitErr_InvalidPropertyValue;
  }
  CFDataRef data = get_value(dictionary, kStateKey, CFDataGetTypeID());
  if (!data || !unit->functions->restore_state(unit->core, CFDataGetBytePtr(data), (size_t)CFDataGetLength(data))) {
    return kAudioUnitErr_InvalidPropertyValue;
  }
  CFStringRef name = get_value(dictionary, kAUPresetNameKey, CFStringGetTypeID());
  if (name) set_preset(unit, -1, name);
  return noErr;
}

// MARK: Properties

static OSStatus check_element(AudioUnitScope scope, AudioUnitElement element) {
  if (scope > kAudioUnitScope_Part) return kAudioUnitErr_InvalidScope;
  const bool exists = element == 0 && (scope == kAudioUnitScope_Global || scope == kAudioUnitScope_Output);
  return exists ? noErr : kAudioUnitErr_InvalidElement;
}

static bool get_view(const aau_unit *unit, AudioUnitCocoaViewInfo *info) {
  char bundle[4096], name[256];
  if (!unit->functions->get_view(bundle, sizeof bundle, name, sizeof name)) return false;
  if (info) {
    info->mCocoaAUViewBundleLocation =
        CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)bundle, (CFIndex)strlen(bundle), true);
    info->mCocoaAUViewClass[0] = create_string(name);
  }
  return true;
}

static OSStatus get_property_info(aau_unit *unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                  UInt32 *size, Boolean *is_writable) {
  UInt32 bytes;
  bool writable = false;
  switch (property) {
    case kAudioUnitProperty_StreamFormat:
    case kAudioUnitProperty_SampleRate: {
      const OSStatus error = check_element(scope, element);
      if (error) return error;
      bytes = property == kAudioUnitProperty_StreamFormat ? sizeof(AudioStreamBasicDescription) : sizeof(Float64);
      writable = !atomic_load(&unit->is_initialized);
      break;
    }
    case kAudioUnitProperty_ParameterList:
    case kAudioUnitProperty_ElementCount:
      if (scope > kAudioUnitScope_Part) return kAudioUnitErr_InvalidScope;
      bytes = property == kAudioUnitProperty_ParameterList ? 0 : sizeof(UInt32);
      break;
    default:
      switch (property) {
        case kAudioUnitProperty_ClassInfo: bytes = sizeof(CFPropertyListRef), writable = true; break;
        case kAudioUnitProperty_Latency:
        case kAudioUnitProperty_TailTime: bytes = sizeof(Float64); break;
        case kAudioUnitProperty_SupportedNumChannels: bytes = kMaxChannels * sizeof(AUChannelInfo); break;
        case kAudioUnitProperty_MaximumFramesPerSlice:
        case kAudioUnitProperty_OfflineRender: bytes = sizeof(UInt32), writable = true; break;
        case kAudioUnitProperty_LastRenderError: bytes = sizeof(OSStatus); break;
        case kAudioUnitProperty_HostCallbacks: bytes = sizeof(HostCallbackInfo), writable = true; break;
        case kAudioUnitProperty_PresentPreset: bytes = sizeof(AUPreset), writable = true; break;
        case kMusicDeviceProperty_InstrumentCount: bytes = sizeof(UInt32); break;
        case kAutauProperty_Core: bytes = sizeof(void *); break;
        case kAudioUnitProperty_CocoaUI:
          if (!get_view(unit, NULL)) return kAudioUnitErr_InvalidProperty;
          bytes = sizeof(AudioUnitCocoaViewInfo);
          break;
        default: return kAudioUnitErr_InvalidProperty;
      }
      if (scope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
      if (element != 0) return kAudioUnitErr_InvalidElement;
  }
  if (size) *size = bytes;
  if (is_writable) *is_writable = writable;
  return noErr;
}

/// `size` bytes, as `get_property_info` says.
static OSStatus get_property(aau_unit *unit, AudioUnitPropertyID property, AudioUnitScope scope, void *data, UInt32 size) {
  switch (property) {
    case kAudioUnitProperty_StreamFormat: memcpy(data, &unit->format, size); break;
    case kAudioUnitProperty_SampleRate: *(Float64 *)data = unit->format.mSampleRate; break;
    case kAudioUnitProperty_ParameterList: break;
    case kAudioUnitProperty_ElementCount:
      *(UInt32 *)data = scope == kAudioUnitScope_Global || scope == kAudioUnitScope_Output;
      break;
    case kAudioUnitProperty_ClassInfo: return save_state(unit, data);
    case kAudioUnitProperty_Latency:
    case kAudioUnitProperty_TailTime: *(Float64 *)data = 0; break;
    case kAudioUnitProperty_SupportedNumChannels:
      for (SInt16 i = 0; i < kMaxChannels; i++) {
        ((AUChannelInfo *)data)[i].inChannels = 0;
        ((AUChannelInfo *)data)[i].outChannels = (SInt16)(i + 1);
      }
      break;
    case kAudioUnitProperty_MaximumFramesPerSlice: *(UInt32 *)data = unit->max_frames; break;
    case kAudioUnitProperty_OfflineRender: *(UInt32 *)data = atomic_load(&unit->is_offline); break;
    case kAudioUnitProperty_LastRenderError: *(OSStatus *)data = atomic_exchange(&unit->last_error, noErr); break;
    case kAudioUnitProperty_HostCallbacks: {
      const host_callbacks *host = atomic_load(&unit->host);
      if (host) memcpy(data, &host->info, size);
      else memset(data, 0, size);
      break;
    }
    case kAudioUnitProperty_PresentPreset:
      CFRetain(unit->preset.presetName);
      memcpy(data, &unit->preset, size);
      break;
    // How many instruments there are to choose from, of which none count as one.
    case kMusicDeviceProperty_InstrumentCount: *(UInt32 *)data = 0; break;
    case kAutauProperty_Core: *(void **)data = unit->core; break;
    case kAudioUnitProperty_CocoaUI: get_view(unit, data); break;
  }
  return noErr;
}

static OSStatus set_format(aau_unit *unit, const AudioStreamBasicDescription *format, AudioUnitScope scope) {
  if (!is_supported(format)) return kAudioUnitErr_FormatNotSupported;
  const bool changes_rate = format->mSampleRate != unit->format.mSampleRate;
  if (!changes_rate && format->mChannelsPerFrame == unit->format.mChannelsPerFrame) return noErr;
  if (atomic_load(&unit->is_initialized)) return kAudioUnitErr_Initialized;
  unit->format = make_format(format->mSampleRate, format->mChannelsPerFrame);
  if (changes_rate) unit->functions->set_sample_rate(unit->core, format->mSampleRate);
  notify(unit, kAudioUnitProperty_StreamFormat, scope, 0);
  if (changes_rate) notify(unit, kAudioUnitProperty_SampleRate, scope, 0);
  return noErr;
}

static OSStatus set_property(aau_unit *unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                             const void *data, UInt32 size) {
  UInt32 expected;
  const OSStatus error = get_property_info(unit, property, scope, element, &expected, NULL);
  if (error) return error;
  if (property == kAudioUnitProperty_HostCallbacks) {
    // Older hosts know fewer of them; without data they are taken away.
    host_callbacks *host = calloc(1, sizeof *host);
    if (!host) return kAudio_MemFullError;
    if (data) memcpy(&host->info, data, size < sizeof host->info ? size : sizeof host->info);
    host_callbacks *old = atomic_exchange(&unit->host, host);
    retire(unit, old ? &old->shared : NULL);
    notify(unit, property, scope, element);
    return noErr;
  }
  if (!data || size < expected) return kAudioUnitErr_InvalidPropertyValue;
  switch (property) {
    case kAudioUnitProperty_StreamFormat: return set_format(unit, data, scope);
    case kAudioUnitProperty_SampleRate: {
      AudioStreamBasicDescription format = unit->format;
      format.mSampleRate = *(const Float64 *)data;
      return set_format(unit, &format, scope);
    }
    case kAudioUnitProperty_ClassInfo: return restore_state(unit, *(const CFPropertyListRef *)data);
    case kAudioUnitProperty_MaximumFramesPerSlice: {
      const UInt32 frames = *(const UInt32 *)data;
      if (frames == unit->max_frames) return noErr;
      if (atomic_load(&unit->is_initialized)) return kAudioUnitErr_Initialized;
      if (frames > 1 << 24) return kAudioUnitErr_InvalidPropertyValue;
      unit->max_frames = frames;
      break;
    }
    case kAudioUnitProperty_OfflineRender: atomic_store(&unit->is_offline, *(const UInt32 *)data != 0); break;
    case kAudioUnitProperty_PresentPreset: {
      // There are no factory presets, whose numbers start at 0.
      const AUPreset *preset = data;
      if (preset->presetNumber >= 0 || !preset->presetName) return kAudioUnitErr_InvalidPropertyValue;
      set_preset(unit, preset->presetNumber, preset->presetName);
      return noErr;
    }
    default: return kAudioUnitErr_PropertyNotWritable;
  }
  notify(unit, property, scope, element);
  return noErr;
}

// MARK: Rendering

static ark_transport get_transport(const aau_unit *unit) {
  ark_transport transport = {.is_offline = atomic_load_explicit(&unit->is_offline, memory_order_relaxed)};
  const host_callbacks *callbacks = atomic_load(&unit->host);
  if (!callbacks) return transport;
  const HostCallbackInfo *host = &callbacks->info;
  Boolean is_playing = false, is_recording, has_changed, is_cycling;
  Float64 sample, start, end, beat = 0, tempo = 0;
  if (host->transportStateProc2) {
    if (host->transportStateProc2(host->hostUserData, &is_playing, &is_recording, &has_changed, &sample, &is_cycling, &start, &end)) {
      return transport;
    }
  } else if (host->transportStateProc) {
    if (host->transportStateProc(host->hostUserData, &is_playing, &has_changed, &sample, &is_cycling, &start, &end)) return transport;
  }
  if (!host->beatAndTempoProc || host->beatAndTempoProc(host->hostUserData, &beat, &tempo)) return transport;
  transport.is_playing = is_playing;
  transport.beat = beat;
  transport.tempo = tempo;
  return transport;
}

static OSStatus render_audio(aau_unit *unit, UInt32 bus, UInt32 frames, AudioBufferList *data) {
  if (!atomic_load_explicit(&unit->is_initialized, memory_order_acquire)) return kAudioUnitErr_Uninitialized;
  if (bus != 0) return kAudioUnitErr_InvalidElement;
  if (frames > unit->max_frames) return kAudioUnitErr_TooManyFramesToProcess;
  if (data->mNumberBuffers != unit->format.mChannelsPerFrame) return kAudio_ParamError;
  const UInt32 size = frames * sizeof(float);
  for (UInt32 i = 0; i < data->mNumberBuffers; i++) {
    if (data->mBuffers[i].mData && data->mBuffers[i].mDataByteSize < size) return kAudio_ParamError;
  }
  for (UInt32 i = 0; i < data->mNumberBuffers; i++) {
    AudioBuffer *buffer = &data->mBuffers[i];
    // Hosts may leave it to the unit where the audio goes.
    if (!buffer->mData) buffer->mData = unit->buffers[i];
    buffer->mDataByteSize = size;
  }
  const ark_transport transport = get_transport(unit);
  if (transport.is_offline) unit->functions->wait_until_finished(unit->core);
  float *output = data->mBuffers[0].mData;
  ark_process(unit->kernel, &transport, output, (int32_t)frames);
  for (UInt32 i = 1; i < data->mNumberBuffers; i++) {
    if (data->mBuffers[i].mData != output) memcpy(data->mBuffers[i].mData, output, size);
  }
  return noErr;
}

static OSStatus render(aau_unit *unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                       AudioBufferList *data) {
  if (!time || !data) return kAudio_ParamError;
  const AudioUnitRenderActionFlags own_flags = flags ? *flags : 0;
  atomic_fetch_add(&unit->readers, 1);
  const notification_list *list = atomic_load(&unit->notifications);
  for (UInt32 i = 0; list && i < list->count; i++) {
    AudioUnitRenderActionFlags notified = own_flags | kAudioUnitRenderAction_PreRender;
    list->items[i].callback(list->items[i].context, &notified, time, bus, frames, data);
  }
  const OSStatus error = render_audio(unit, bus, frames, data);
  if (error) atomic_store_explicit(&unit->last_error, error, memory_order_relaxed);
  for (UInt32 i = 0; list && i < list->count; i++) {
    AudioUnitRenderActionFlags notified =
        own_flags | kAudioUnitRenderAction_PostRender | (error ? kAudioUnitRenderAction_PostRenderError : 0);
    list->items[i].callback(list->items[i].context, &notified, time, bus, frames, data);
  }
  atomic_fetch_sub(&unit->readers, 1);
  return error;
}

/// Adds a notification, or removes it.
static OSStatus change_notifications(aau_unit *unit, AURenderCallback callback, void *context, bool adds) {
  notification_list *old = atomic_load(&unit->notifications);
  const UInt32 old_count = old ? old->count : 0;
  notification_list *list = malloc(sizeof *list + (old_count + 1) * sizeof *list->items);
  if (!list) return kAudio_MemFullError;
  list->shared.next_retired = NULL;
  list->count = 0;
  for (UInt32 i = 0; i < old_count; i++) {
    const render_notification item = old->items[i];
    if (adds || item.callback != callback || item.context != context) list->items[list->count++] = item;
  }
  if (adds) list->items[list->count++] = (render_notification){callback, context};
  atomic_store(&unit->notifications, list);
  retire(unit, old ? &old->shared : NULL);
  return noErr;
}

// MARK: Life

static void free_buffers(aau_unit *unit) {
  for (int i = 0; i < kMaxChannels; i++) {
    free(unit->buffers[i]);
    unit->buffers[i] = NULL;
  }
}

static OSStatus initialize(aau_unit *unit) {
  if (atomic_load(&unit->is_initialized)) return noErr;
  for (UInt32 i = 0; i < unit->format.mChannelsPerFrame; i++) {
    unit->buffers[i] = calloc(unit->max_frames + 1, sizeof(float));
    if (!unit->buffers[i]) {
      free_buffers(unit);
      return kAudio_MemFullError;
    }
  }
  atomic_store_explicit(&unit->is_initialized, true, memory_order_release);
  return noErr;
}

static OSStatus uninitialize(aau_unit *unit) {
  atomic_store(&unit->is_initialized, false);
  free_buffers(unit);
  return noErr;
}

static OSStatus open_unit(void *self, AudioComponentInstance instance) {
  aau_unit *unit = self;
  unit->instance = instance;
  unit->core = unit->functions->create(unit);
  if (!unit->core) return kAudio_MemFullError;
  unit->kernel = unit->functions->kernel(unit->core);
  unit->functions->set_sample_rate(unit->core, unit->format.mSampleRate);
  return noErr;
}

static OSStatus close_unit(void *self) {
  aau_unit *unit = self;
  pthread_mutex_lock(&unit->mutex);
  unit->listener_count = 0;
  pthread_mutex_unlock(&unit->mutex);
  if (unit->core) unit->functions->destroy(unit->core);
  uninitialize(unit);
  free_retired(unit);
  free(atomic_load(&unit->notifications));
  free(atomic_load(&unit->host));
  CFRelease(unit->preset.presetName);
  aau_release(unit);
  return noErr;
}

void aau_retain(aau_unit *unit) { atomic_fetch_add(&unit->references, 1); }

void aau_release(aau_unit *unit) {
  if (atomic_fetch_sub(&unit->references, 1) != 1) return;
  free(unit->listeners);
  pthread_mutex_destroy(&unit->mutex);
  free(unit);
}

void aau_state_changed(aau_unit *unit) {
  // Without the lock, as the host may hold one of its own that it needs for its answer.
  notify(unit, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0);
  notify(unit, kAudioUnitProperty_PresentPreset, kAudioUnitScope_Global, 0);
}

// MARK: What the host calls

#define LOCKED(unit, expression)          \
  pthread_mutex_lock(&(unit)->mutex);     \
  const OSStatus status = (expression);   \
  pthread_mutex_unlock(&(unit)->mutex);   \
  return status

static OSStatus call_initialize(void *self) {
  aau_unit *unit = self;
  LOCKED(unit, initialize(unit));
}

static OSStatus call_uninitialize(void *self) {
  aau_unit *unit = self;
  LOCKED(unit, uninitialize(unit));
}

static OSStatus call_get_property_info(void *self, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                       UInt32 *size, Boolean *is_writable) {
  aau_unit *unit = self;
  LOCKED(unit, get_property_info(unit, property, scope, element, size, is_writable));
}

static OSStatus get_property_of_size(aau_unit *unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                     void *data, UInt32 *size) {
  UInt32 needed;
  OSStatus error = get_property_info(unit, property, scope, element, &needed, NULL);
  if (error) return error;
  if (data) {
    if (*size < needed) return kAudioUnitErr_InvalidPropertyValue;
    error = get_property(unit, property, scope, data, needed);
  }
  if (!error) *size = needed;
  return error;
}

static OSStatus call_get_property(void *self, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, void *data,
                                  UInt32 *size) {
  if (!size) return kAudio_ParamError;
  aau_unit *unit = self;
  LOCKED(unit, get_property_of_size(unit, property, scope, element, data, size));
}

static OSStatus call_set_property(void *self, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                  const void *data, UInt32 size) {
  aau_unit *unit = self;
  LOCKED(unit, set_property(unit, property, scope, element, data, size));
}

static OSStatus add_listener(aau_unit *unit, AudioUnitPropertyID property, AudioUnitPropertyListenerProc callback, void *context) {
  property_listener *listeners = realloc(unit->listeners, (unit->listener_count + 1) * sizeof *listeners);
  if (!listeners) return kAudio_MemFullError;
  unit->listeners = listeners;
  listeners[unit->listener_count++] = (property_listener){property, callback, context};
  return noErr;
}

static OSStatus remove_listeners(aau_unit *unit, AudioUnitPropertyID property, AudioUnitPropertyListenerProc callback,
                                 void *const *context) {
  UInt32 count = 0;
  for (UInt32 i = 0; i < unit->listener_count; i++) {
    const property_listener listener = unit->listeners[i];
    if (listener.property != property || listener.callback != callback || (context && listener.context != *context)) {
      unit->listeners[count++] = listener;
    }
  }
  unit->listener_count = count;
  return noErr;
}

static OSStatus call_add_listener(void *self, AudioUnitPropertyID property, AudioUnitPropertyListenerProc callback, void *context) {
  if (!callback) return kAudio_ParamError;
  aau_unit *unit = self;
  LOCKED(unit, add_listener(unit, property, callback, context));
}

static OSStatus call_remove_listener(void *self, AudioUnitPropertyID property, AudioUnitPropertyListenerProc callback) {
  aau_unit *unit = self;
  LOCKED(unit, remove_listeners(unit, property, callback, NULL));
}

static OSStatus call_remove_listener_with_context(void *self, AudioUnitPropertyID property, AudioUnitPropertyListenerProc callback,
                                                  void *context) {
  aau_unit *unit = self;
  LOCKED(unit, remove_listeners(unit, property, callback, &context));
}

static OSStatus call_add_render_notify(void *self, AURenderCallback callback, void *context) {
  if (!callback) return kAudio_ParamError;
  aau_unit *unit = self;
  LOCKED(unit, change_notifications(unit, callback, context, true));
}

static OSStatus call_remove_render_notify(void *self, AURenderCallback callback, void *context) {
  aau_unit *unit = self;
  LOCKED(unit, change_notifications(unit, callback, context, false));
}

static OSStatus call_render(void *self, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                            AudioBufferList *data) {
  return render(self, flags, time, bus, frames, data);
}

/// Playing goes on wherever the host is, so there is nothing to reset.
static OSStatus call_reset(void *self, AudioUnitScope scope, AudioUnitElement element) {
  (void)self, (void)scope, (void)element;
  return noErr;
}

// There are no parameters.

static OSStatus call_get_parameter(void *self, AudioUnitParameterID parameter, AudioUnitScope scope, AudioUnitElement element,
                                   AudioUnitParameterValue *value) {
  (void)self, (void)parameter, (void)scope, (void)element, (void)value;
  return kAudioUnitErr_InvalidParameter;
}

static OSStatus call_set_parameter(void *self, AudioUnitParameterID parameter, AudioUnitScope scope, AudioUnitElement element,
                                   AudioUnitParameterValue value, UInt32 offset) {
  (void)self, (void)parameter, (void)scope, (void)element, (void)value, (void)offset;
  return kAudioUnitErr_InvalidParameter;
}

static OSStatus call_schedule_parameters(void *self, const AudioUnitParameterEvent *events, UInt32 count) {
  (void)self, (void)events;
  return count ? kAudioUnitErr_InvalidParameter : noErr;
}

// The song is in the plugin, so notes from the host are accepted but make no sound.

static OSStatus call_midi_event(void *self, UInt32 status, UInt32 data1, UInt32 data2, UInt32 offset) {
  (void)self, (void)status, (void)data1, (void)data2, (void)offset;
  return noErr;
}

static OSStatus call_sys_ex(void *self, const UInt8 *data, UInt32 length) {
  (void)self, (void)data, (void)length;
  return noErr;
}

static OSStatus call_start_note(void *self, MusicDeviceInstrumentID instrument, MusicDeviceGroupID group, NoteInstanceID *note,
                                UInt32 offset, const MusicDeviceNoteParams *parameters) {
  (void)self, (void)instrument, (void)group, (void)offset, (void)parameters;
  if (note) *note = 0;
  return noErr;
}

static OSStatus call_stop_note(void *self, MusicDeviceGroupID group, NoteInstanceID note, UInt32 offset) {
  (void)self, (void)group, (void)note, (void)offset;
  return noErr;
}

static AudioComponentMethod lookup(SInt16 selector) {
  switch (selector) {
    case kAudioUnitInitializeSelect: return (AudioComponentMethod)call_initialize;
    case kAudioUnitUninitializeSelect: return (AudioComponentMethod)call_uninitialize;
    case kAudioUnitGetPropertyInfoSelect: return (AudioComponentMethod)call_get_property_info;
    case kAudioUnitGetPropertySelect: return (AudioComponentMethod)call_get_property;
    case kAudioUnitSetPropertySelect: return (AudioComponentMethod)call_set_property;
    case kAudioUnitAddPropertyListenerSelect: return (AudioComponentMethod)call_add_listener;
    case kAudioUnitRemovePropertyListenerSelect: return (AudioComponentMethod)call_remove_listener;
    case kAudioUnitRemovePropertyListenerWithUserDataSelect: return (AudioComponentMethod)call_remove_listener_with_context;
    case kAudioUnitAddRenderNotifySelect: return (AudioComponentMethod)call_add_render_notify;
    case kAudioUnitRemoveRenderNotifySelect: return (AudioComponentMethod)call_remove_render_notify;
    case kAudioUnitGetParameterSelect: return (AudioComponentMethod)call_get_parameter;
    case kAudioUnitSetParameterSelect: return (AudioComponentMethod)call_set_parameter;
    case kAudioUnitScheduleParametersSelect: return (AudioComponentMethod)call_schedule_parameters;
    case kAudioUnitRenderSelect: return (AudioComponentMethod)call_render;
    case kAudioUnitResetSelect: return (AudioComponentMethod)call_reset;
    case kMusicDeviceMIDIEventSelect: return (AudioComponentMethod)call_midi_event;
    case kMusicDeviceSysExSelect: return (AudioComponentMethod)call_sys_ex;
    case kMusicDeviceStartNoteSelect: return (AudioComponentMethod)call_start_note;
    case kMusicDeviceStopNoteSelect: return (AudioComponentMethod)call_stop_note;
    default: return NULL;
  }
}

void *aau_create(const void *description, const aau_core_functions *functions) {
  aau_unit *unit = description ? calloc(1, sizeof *unit) : NULL;
  if (!unit) return NULL;
  unit->interface.Open = open_unit;
  unit->interface.Close = close_unit;
  unit->interface.Lookup = lookup;
  atomic_init(&unit->references, 1);
  unit->description = *(const AudioComponentDescription *)description;
  unit->functions = functions;
  unit->format = make_format(44100, 2);
  unit->max_frames = 1156;  // What hosts expect when they set none.
  unit->preset.presetNumber = -1;
  unit->preset.presetName = create_string("Untitled");
  pthread_mutexattr_t attributes;
  pthread_mutexattr_init(&attributes);
  pthread_mutexattr_settype(&attributes, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&unit->mutex, &attributes);
  pthread_mutexattr_destroy(&attributes);
  return &unit->interface;
}
