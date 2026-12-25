#include "audio_unit_host.h"

#include <apple_audio.h>
#include <math.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct auh_host {
  AudioComponentPlugInInterface *plugin;
  double sample_rate;
  UInt32 max_frames;
  float *channels[2];
  double sample_time;
  bool is_playing;
  double beat;
  double tempo;
  atomic_int change_count;
};

static const AudioComponentDescription kDescription = {
    .componentType = kAudioUnitType_MusicDevice,
    .componentSubType = 0x75746175,       // utau
    .componentManufacturer = 0x4173746A,  // Astj
};

// MARK: Calls

#define METHOD(plugin, selector, ...) ((OSStatus(*)(void *, ##__VA_ARGS__))(plugin)->Lookup(selector))

static OSStatus initialize(AudioComponentPlugInInterface *p) { return METHOD(p, kAudioUnitInitializeSelect)(p); }
static OSStatus uninitialize(AudioComponentPlugInInterface *p) { return METHOD(p, kAudioUnitUninitializeSelect)(p); }

static OSStatus get_info(AudioComponentPlugInInterface *p, UInt32 property, UInt32 scope, UInt32 element, UInt32 *size, Boolean *writable) {
  return METHOD(p, kAudioUnitGetPropertyInfoSelect, UInt32, UInt32, UInt32, UInt32 *, Boolean *)(p, property, scope, element, size, writable);
}

static OSStatus get(AudioComponentPlugInInterface *p, UInt32 property, UInt32 scope, UInt32 element, void *data, UInt32 *size) {
  return METHOD(p, kAudioUnitGetPropertySelect, UInt32, UInt32, UInt32, void *, UInt32 *)(p, property, scope, element, data, size);
}

static OSStatus set(AudioComponentPlugInInterface *p, UInt32 property, UInt32 scope, UInt32 element, const void *data, UInt32 size) {
  return METHOD(p, kAudioUnitSetPropertySelect, UInt32, UInt32, UInt32, const void *, UInt32)(p, property, scope, element, data, size);
}

static OSStatus listen(AudioComponentPlugInInterface *p, UInt32 property, AudioUnitPropertyListenerProc callback, void *context) {
  return METHOD(p, kAudioUnitAddPropertyListenerSelect, UInt32, AudioUnitPropertyListenerProc, void *)(p, property, callback, context);
}

static OSStatus render(AudioComponentPlugInInterface *p, double sample_time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
  AudioUnitRenderActionFlags flags = 0;
  AudioTimeStamp time = {0};
  time.mSampleTime = sample_time;
  time.mFlags = kAudioTimeStampSampleTimeValid;
  return METHOD(p, kAudioUnitRenderSelect, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *)(
      p, &flags, &time, bus, frames, data);
}

typedef struct {
  AudioBufferList list;
  AudioBuffer more[1];
} stereo_buffers;

static stereo_buffers make_buffers(float *left, float *right, UInt32 frames) {
  stereo_buffers buffers = {0};
  AudioBuffer *all = buffers.list.mBuffers;
  buffers.list.mNumberBuffers = 2;
  all[0] = (AudioBuffer){1, frames * 4, left};
  buffers.more[0] = (AudioBuffer){1, frames * 4, right};
  return buffers;
}

static AudioStreamBasicDescription make_format(double sample_rate, UInt32 channels) {
  AudioStreamBasicDescription format = {0};
  format.mSampleRate = sample_rate;
  format.mFormatID = kAudioFormatLinearPCM;
  format.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
  format.mBytesPerPacket = format.mBytesPerFrame = 4;
  format.mFramesPerPacket = 1;
  format.mChannelsPerFrame = channels;
  format.mBitsPerChannel = 32;
  return format;
}

// MARK: Host

static OSStatus beat_and_tempo(void *context, Float64 *beat, Float64 *tempo) {
  const auh_host *host = context;
  if (beat) *beat = host->beat;
  if (tempo) *tempo = host->tempo;
  return noErr;
}

static OSStatus transport_state(void *context, Boolean *is_playing, Boolean *is_recording, Boolean *has_changed, Float64 *sample,
                                Boolean *is_cycling, Float64 *cycle_start, Float64 *cycle_end) {
  const auh_host *host = context;
  if (is_playing) *is_playing = host->is_playing;
  if (is_recording) *is_recording = false;
  if (has_changed) *has_changed = false;
  if (sample) *sample = host->sample_time;
  if (is_cycling) *is_cycling = false;
  if (cycle_start) *cycle_start = 0;
  if (cycle_end) *cycle_end = 0;
  return noErr;
}

static void count_change(void *context, AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element) {
  (void)unit, (void)property, (void)scope, (void)element;
  atomic_fetch_add(&((auh_host *)context)->change_count, 1);
}

auh_host *auh_open(auh_factory factory, double sample_rate, uint32_t max_frames) {
  auh_host *host = calloc(1, sizeof *host);
  host->plugin = factory(&kDescription);
  host->sample_rate = sample_rate;
  host->max_frames = max_frames;
  host->tempo = 120;
  for (int i = 0; i < 2; i++) host->channels[i] = calloc(max_frames, sizeof(float));
  const AudioStreamBasicDescription format = make_format(sample_rate, 2);
  HostCallbackInfo callbacks = {0};
  callbacks.hostUserData = host;
  callbacks.beatAndTempoProc = beat_and_tempo;
  callbacks.transportStateProc2 = transport_state;
  AudioComponentPlugInInterface *p = host->plugin;
  if (p->Open(p, (AudioComponentInstance)p) || set(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, sizeof format) ||
      set(p, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &max_frames, sizeof max_frames) ||
      set(p, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &callbacks, sizeof callbacks) ||
      listen(p, kAudioUnitProperty_ClassInfo, count_change, host) || initialize(p)) {
    auh_close(host);
    return NULL;
  }
  return host;
}

void auh_close(auh_host *host) {
  uninitialize(host->plugin);
  host->plugin->Close(host->plugin);
  free(host->channels[0]);
  free(host->channels[1]);
  free(host);
}

void auh_set_transport(auh_host *host, bool is_playing, double beat, double tempo) {
  host->is_playing = is_playing;
  host->beat = beat;
  host->tempo = tempo;
}

bool auh_reset_callbacks(auh_host *host) {
  HostCallbackInfo callbacks = {0};
  if (set(host->plugin, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &callbacks, sizeof callbacks)) return false;
  callbacks.hostUserData = host;
  callbacks.beatAndTempoProc = beat_and_tempo;
  callbacks.transportStateProc2 = transport_state;
  return set(host->plugin, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &callbacks, sizeof callbacks) == noErr;
}

bool auh_set_offline(auh_host *host, bool is_offline) {
  const UInt32 value = is_offline;
  return set(host->plugin, kAudioUnitProperty_OfflineRender, kAudioUnitScope_Global, 0, &value, sizeof value) == noErr;
}

bool auh_render(auh_host *host, float *output, int32_t frames) {
  while (frames > 0) {
    const UInt32 count = (UInt32)frames < host->max_frames ? (UInt32)frames : host->max_frames;
    stereo_buffers buffers = make_buffers(host->channels[0], host->channels[1], count);
    if (render(host->plugin, host->sample_time, 0, count, &buffers.list)) return false;
    if (memcmp(host->channels[0], host->channels[1], count * sizeof(float)) != 0) return false;
    memcpy(output, host->channels[0], count * sizeof(float));
    output += count;
    frames -= (int32_t)count;
    host->sample_time += count;
    if (host->is_playing) host->beat += count / host->sample_rate * host->tempo / 60;
  }
  return true;
}

void *auh_copy_state(auh_host *host, size_t *size) {
  CFPropertyListRef list = NULL;
  UInt32 list_size = sizeof list;
  if (get(host->plugin, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &list, &list_size)) return NULL;
  CFDataRef data = CFPropertyListCreateData(NULL, list, kCFPropertyListBinaryFormat_v1_0, 0, NULL);
  CFRelease(list);
  if (!data) return NULL;
  *size = (size_t)CFDataGetLength(data);
  void *result = malloc(*size);
  memcpy(result, CFDataGetBytePtr(data), *size);
  CFRelease(data);
  return result;
}

bool auh_restore_state(auh_host *host, const void *state, size_t size) {
  CFDataRef data = CFDataCreate(NULL, state, (CFIndex)size);
  CFPropertyListRef list = CFPropertyListCreateWithData(NULL, data, 0, NULL, NULL);
  CFRelease(data);
  if (!list) return false;
  const OSStatus error = set(host->plugin, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &list, sizeof list);
  CFRelease(list);
  return error == noErr;
}

int32_t auh_change_count(const auh_host *host) { return atomic_load(&host->change_count); }

void *auh_get_pointer(auh_host *host, uint32_t property) {
  void *result = NULL;
  UInt32 size = sizeof result;
  return get(host->plugin, property, kAudioUnitScope_Global, 0, &result, &size) ? NULL : result;
}

// MARK: Checks

typedef struct {
  char *text;
  size_t length;
} failures;

static void fail(failures *report, int line, const char *format, ...) {
  char text[512];
  va_list arguments;
  va_start(arguments, format);
  vsnprintf(text, sizeof text, format, arguments);
  va_end(arguments);
  const size_t size = strlen(text) + 32;
  report->text = realloc(report->text, report->length + size);
  report->length += (size_t)snprintf(report->text + report->length, size, "line %d: %s\n", line, text);
}

#define CHECK(condition) \
  if (!(condition)) fail(report, __LINE__, "%s", #condition)
#define CHECK_STATUS(expression, expected)                                                                          \
  do {                                                                                                              \
    const OSStatus status_ = (expression);                                                                          \
    if (status_ != (expected)) fail(report, __LINE__, "%s is %d, not %s", #expression, (int)status_, #expected);    \
  } while (0)

static void count_calls(void *context, AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element) {
  (void)unit, (void)property, (void)scope, (void)element;
  ++*(int *)context;
}

typedef struct {
  int before, after, errors;
} notify_counts;

static OSStatus count_renders(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                              AudioBufferList *data) {
  (void)time, (void)bus, (void)frames, (void)data;
  notify_counts *counts = context;
  if (*flags & kAudioUnitRenderAction_PreRender) counts->before++;
  if (*flags & kAudioUnitRenderAction_PostRender) counts->after++;
  if (*flags & kAudioUnitRenderAction_PostRenderError) counts->errors++;
  return noErr;
}

static void check_properties(AudioComponentPlugInInterface *p, failures *report) {
  UInt32 size;
  Boolean writable;
  // Whatever is announced can be read, at the size announced; and no number makes trouble.
  for (UInt32 property = 0; property < 70000; property++) {
    if (property == 4000) property = 63990;
    for (UInt32 scope = 0; scope < 7; scope++) {
      for (UInt32 element = 0; element < 2; element++) {
        size = 12345;
        if (get_info(p, property, scope, element, &size, &writable)) continue;
        void *data = calloc(1, size + 16);
        UInt32 read = size + 16;
        const OSStatus error = get(p, property, scope, element, data, &read);
        if (error || read != size) fail(report, __LINE__, "property %u, scope %u: status %d, %u bytes, not %u", property, scope, (int)error, read, size);
        if (size > 0) {
          read = size - 1;
          CHECK(get(p, property, scope, element, data, &read) != noErr);
        }
        if (property == kAudioUnitProperty_ClassInfo) CFRelease(*(CFTypeRef *)data);
        if (property == kAudioUnitProperty_PresentPreset) CFRelease(((AUPreset *)data)->presetName);
        if (property == kAudioUnitProperty_CocoaUI) {
          CFRelease(((AudioUnitCocoaViewInfo *)data)->mCocoaAUViewBundleLocation);
          CFRelease(((AudioUnitCocoaViewInfo *)data)->mCocoaAUViewClass[0]);
        }
        free(data);
        if (!writable) CHECK(set(p, property, scope, element, &size, 4) != noErr);
      }
    }
  }
  CHECK_STATUS(get_info(p, 9999, 0, 0, &size, NULL), kAudioUnitErr_InvalidProperty);
  CHECK_STATUS(get_info(p, kAudioUnitProperty_Latency, kAudioUnitScope_Output, 0, &size, NULL), kAudioUnitErr_InvalidScope);
  CHECK_STATUS(get_info(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &size, NULL), kAudioUnitErr_InvalidElement);
  CHECK_STATUS(get_info(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &size, NULL), kAudioUnitErr_InvalidElement);
  CHECK_STATUS(get_info(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, NULL, NULL), noErr);
  CHECK_STATUS(get(p, kAudioUnitProperty_Latency, 0, 0, NULL, NULL), kAudio_ParamError);
  size = 0;
  CHECK_STATUS(get(p, kAudioUnitProperty_Latency, 0, 0, NULL, &size), noErr);
  CHECK(size == sizeof(Float64));

  const UInt32 counts[] = {1, 0, 1, 0, 0};
  for (UInt32 scope = 0; scope < 5; scope++) {
    UInt32 count = 99;
    size = sizeof count;
    CHECK_STATUS(get(p, kAudioUnitProperty_ElementCount, scope, 0, &count, &size), noErr);
    CHECK(count == counts[scope]);
  }
  CHECK(p->Lookup(12345) == NULL);
  Float32 value;
  CHECK_STATUS(METHOD(p, kAudioUnitGetParameterSelect, UInt32, UInt32, UInt32, Float32 *)(p, 0, 0, 0, &value), kAudioUnitErr_InvalidParameter);
  CHECK_STATUS(METHOD(p, kMusicDeviceMIDIEventSelect, UInt32, UInt32, UInt32, UInt32)(p, 0x90, 60, 100, 0), noErr);
}

static void check_formats(AudioComponentPlugInInterface *p, failures *report) {
  int changes = 0;
  CHECK_STATUS(listen(p, kAudioUnitProperty_StreamFormat, count_calls, &changes), noErr);
  CHECK_STATUS(listen(p, kAudioUnitProperty_SampleRate, count_calls, &changes), noErr);
  const double rates[] = {11025, 22050, 44100, 48000, 96000, 192000};
  for (int i = 0; i < 6; i++) {
    for (UInt32 channels = 1; channels <= 2; channels++) {
      const AudioStreamBasicDescription format = make_format(rates[i], channels);
      AudioStreamBasicDescription actual;
      UInt32 size = sizeof actual;
      CHECK_STATUS(set(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, sizeof format), noErr);
      CHECK_STATUS(get(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &actual, &size), noErr);
      CHECK(memcmp(&format, &actual, sizeof format) == 0);
    }
  }
  // Six rates, and the channels each time.
  CHECK(changes == 6 * 2 + 6);

  AudioStreamBasicDescription bad[7];
  for (int i = 0; i < 7; i++) bad[i] = make_format(48000, 2);
  bad[0].mChannelsPerFrame = 3;
  bad[1].mChannelsPerFrame = 0;
  bad[2].mSampleRate = 0;
  bad[3].mSampleRate = NAN;
  bad[4].mFormatFlags = kAudioFormatFlagsNativeFloatPacked;
  bad[5].mBitsPerChannel = 16;
  bad[6].mFormatID = 0x61616320;
  for (int i = 0; i < 7; i++) {
    CHECK_STATUS(set(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &bad[i], sizeof bad[i]), kAudioUnitErr_FormatNotSupported);
  }
  Float64 rate = 44100;
  CHECK_STATUS(set(p, kAudioUnitProperty_SampleRate, kAudioUnitScope_Output, 0, &rate, sizeof rate), noErr);
  changes = 0;
  CHECK_STATUS(set(p, kAudioUnitProperty_SampleRate, kAudioUnitScope_Output, 0, &rate, sizeof rate), noErr);
  CHECK(changes == 0);
  CHECK_STATUS(METHOD(p, kAudioUnitRemovePropertyListenerWithUserDataSelect, UInt32, AudioUnitPropertyListenerProc, void *)(
                   p, kAudioUnitProperty_StreamFormat, count_calls, &changes), noErr);
  CHECK_STATUS(METHOD(p, kAudioUnitRemovePropertyListenerSelect, UInt32, AudioUnitPropertyListenerProc)(
                   p, kAudioUnitProperty_SampleRate, count_calls), noErr);
  rate = 48000;
  CHECK_STATUS(set(p, kAudioUnitProperty_SampleRate, kAudioUnitScope_Output, 0, &rate, sizeof rate), noErr);
  CHECK(changes == 0);
}

static void check_rendering(AudioComponentPlugInInterface *p, failures *report) {
  enum { kFrames = 512 };
  float left[kFrames + 1], right[kFrames + 1];
  notify_counts counts = {0};
  CHECK_STATUS(METHOD(p, kAudioUnitAddRenderNotifySelect, AURenderCallback, void *)(p, count_renders, &counts), noErr);
  stereo_buffers buffers = make_buffers(left, right, kFrames);
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), kAudioUnitErr_Uninitialized);
  OSStatus last_error = 0;
  UInt32 size = sizeof last_error;
  CHECK_STATUS(get(p, kAudioUnitProperty_LastRenderError, 0, 0, &last_error, &size), noErr);
  CHECK(last_error == kAudioUnitErr_Uninitialized);
  CHECK_STATUS(get(p, kAudioUnitProperty_LastRenderError, 0, 0, &last_error, &size), noErr);
  CHECK(last_error == noErr);

  UInt32 max_frames = kFrames;
  CHECK_STATUS(set(p, kAudioUnitProperty_MaximumFramesPerSlice, 0, 0, &max_frames, sizeof max_frames), noErr);
  const AudioStreamBasicDescription format = make_format(48000, 2), other = make_format(44100, 2);
  CHECK_STATUS(set(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, sizeof format), noErr);
  CHECK_STATUS(initialize(p), noErr);
  CHECK_STATUS(initialize(p), noErr);
  max_frames = 1024;
  CHECK_STATUS(set(p, kAudioUnitProperty_MaximumFramesPerSlice, 0, 0, &max_frames, sizeof max_frames), kAudioUnitErr_Initialized);
  CHECK_STATUS(set(p, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &other, sizeof other), kAudioUnitErr_Initialized);

  for (int i = 0; i <= kFrames; i++) left[i] = right[i] = 7;
  CHECK_STATUS(render(p, 0, 0, kFrames - 1, &buffers.list), noErr);
  CHECK(left[0] == 0 && right[0] == 0 && left[kFrames - 2] == 0 && right[kFrames - 2] == 0);
  CHECK(left[kFrames - 1] == 7 && right[kFrames - 1] == 7);
  CHECK(buffers.list.mBuffers[0].mDataByteSize == (kFrames - 1) * 4);
  CHECK_STATUS(render(p, 0, 0, 0, &buffers.list), noErr);

  // The unit finds memory itself.
  buffers = make_buffers(NULL, NULL, kFrames);
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), noErr);
  const float *own_left = buffers.list.mBuffers[0].mData, *own_right = buffers.more[0].mData;
  CHECK(own_left && own_right && own_left != own_right);

  buffers = make_buffers(left, right, kFrames);
  CHECK_STATUS(render(p, 0, 0, kFrames + 1, &buffers.list), kAudioUnitErr_TooManyFramesToProcess);
  CHECK_STATUS(render(p, 0, 1, kFrames, &buffers.list), kAudioUnitErr_InvalidElement);
  buffers.list.mBuffers[0].mDataByteSize = 4;
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), kAudio_ParamError);
  buffers = make_buffers(left, right, kFrames);
  buffers.list.mNumberBuffers = 1;
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), kAudio_ParamError);
  CHECK(counts.before == 8 && counts.after == 8 && counts.errors == 5);
  CHECK_STATUS(METHOD(p, kAudioUnitRemoveRenderNotifySelect, AURenderCallback, void *)(p, count_renders, &counts), noErr);
  buffers = make_buffers(left, right, kFrames);
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), noErr);
  CHECK(counts.before == 8);

  CHECK_STATUS(METHOD(p, kAudioUnitResetSelect, UInt32, UInt32)(p, 0, 0), noErr);
  CHECK_STATUS(uninitialize(p), noErr);
  CHECK_STATUS(render(p, 0, 0, kFrames, &buffers.list), kAudioUnitErr_Uninitialized);
  CHECK_STATUS(initialize(p), noErr);
  CHECK_STATUS(uninitialize(p), noErr);
}

static CFStringRef copy_preset_name(AudioComponentPlugInInterface *p) {
  AUPreset preset = {0, NULL};
  UInt32 size = sizeof preset;
  return get(p, kAudioUnitProperty_PresentPreset, 0, 0, &preset, &size) || preset.presetNumber >= 0 ? NULL : preset.presetName;
}

static bool has_name(AudioComponentPlugInInterface *p, const char *expected) {
  char text[100] = "";
  CFStringRef name = copy_preset_name(p);
  if (!name) return false;
  CFStringGetCString(name, text, sizeof text, kCFStringEncodingUTF8);
  CFRelease(name);
  return strcmp(text, expected) == 0;
}

static void check_state(AudioComponentPlugInInterface *p, failures *report) {
  int changes = 0;
  CHECK_STATUS(listen(p, kAudioUnitProperty_PresentPreset, count_calls, &changes), noErr);
  AUPreset preset = {-1, CFStringCreateWithCString(NULL, "名前", kCFStringEncodingUTF8)};
  CHECK_STATUS(set(p, kAudioUnitProperty_PresentPreset, 0, 0, &preset, sizeof preset), noErr);
  CHECK(changes == 1);
  CHECK(has_name(p, "名前"));
  CFPropertyListRef state = NULL;
  UInt32 size = sizeof state;
  CHECK_STATUS(get(p, kAudioUnitProperty_ClassInfo, 0, 0, &state, &size), noErr);

  CFRelease(preset.presetName);
  preset.presetName = CFStringCreateWithCString(NULL, "other", kCFStringEncodingUTF8);
  CHECK_STATUS(set(p, kAudioUnitProperty_PresentPreset, 0, 0, &preset, sizeof preset), noErr);
  CHECK(has_name(p, "other"));
  CHECK_STATUS(set(p, kAudioUnitProperty_ClassInfo, 0, 0, &state, sizeof state), noErr);
  CHECK(has_name(p, "名前"));
  CHECK(changes == 3);
  preset.presetNumber = 0;
  CHECK_STATUS(set(p, kAudioUnitProperty_PresentPreset, 0, 0, &preset, sizeof preset), kAudioUnitErr_InvalidPropertyValue);

  // Not a state, one of another plugin, and ones that lack something or have something else in its place.
  CFPropertyListRef wrong = preset.presetName;
  CHECK_STATUS(set(p, kAudioUnitProperty_ClassInfo, 0, 0, &wrong, sizeof wrong), kAudioUnitErr_InvalidPropertyValue);
  wrong = NULL;
  CHECK_STATUS(set(p, kAudioUnitProperty_ClassInfo, 0, 0, &wrong, sizeof wrong), kAudioUnitErr_InvalidPropertyValue);
  const char *const keys[] = {kAUPresetVersionKey, kAUPresetSubtypeKey, kAUPresetManufacturerKey, "autau"};
  for (int i = 0; i < 4; i++) {
    CFMutableDictionaryRef changed = CFDictionaryCreateMutableCopy(NULL, 0, state);
    CFStringRef key = CFStringCreateWithCString(NULL, keys[i], kCFStringEncodingUTF8);
    const SInt32 value = 1234;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &value);
    CFDictionarySetValue(changed, key, number);
    CHECK_STATUS(set(p, kAudioUnitProperty_ClassInfo, 0, 0, &changed, sizeof changed), kAudioUnitErr_InvalidPropertyValue);
    CFDictionaryRemoveValue(changed, key);
    CHECK_STATUS(set(p, kAudioUnitProperty_ClassInfo, 0, 0, &changed, sizeof changed), kAudioUnitErr_InvalidPropertyValue);
    CFRelease(number);
    CFRelease(key);
    CFRelease(changed);
  }
  CFRelease(preset.presetName);
  CFRelease(state);
}

char *auh_check(auh_factory factory) {
  failures storage = {calloc(1, 1), 0}, *report = &storage;
  CHECK(factory(NULL) == NULL);
  AudioComponentPlugInInterface *p = factory(&kDescription);
  CHECK(p != NULL);
  if (!p) return report->text;
  CHECK_STATUS(p->Open(p, (AudioComponentInstance)p), noErr);
  check_properties(p, report);
  check_formats(p, report);
  check_rendering(p, report);
  check_properties(p, report);
  check_state(p, report);
  CHECK_STATUS(p->Close(p), noErr);
  // Hosts also make instances only to look at them.
  p = factory(&kDescription);
  CHECK_STATUS(p->Close(p), noErr);
  return report->text;
}
