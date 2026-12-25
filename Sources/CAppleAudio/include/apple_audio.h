// Apple's Audio Unit API. Elsewhere, for building and testing the plugin without a Mac, this declares the few parts of
// it that the plugin uses, with the names, layouts and values Apple documents.
#ifndef AUTAU_APPLE_AUDIO_H
#define AUTAU_APPLE_AUDIO_H

#ifdef __APPLE__

#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#ifdef __OBJC__
// For Swift, which does not get it with the frameworks.
#include <AudioUnit/AUCocoaUIView.h>
#endif

#else

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint8_t UInt8;
typedef int16_t SInt16;
typedef uint16_t UInt16;
typedef int32_t SInt32;
typedef uint32_t UInt32;
typedef int64_t SInt64;
typedef uint64_t UInt64;
typedef float Float32;
typedef double Float64;
typedef unsigned char Boolean;
typedef SInt32 OSStatus;
typedef UInt32 OSType;
enum { noErr = 0 };

// CoreFoundation, which comes with Swift's Foundation.

typedef long CFIndex;
typedef unsigned long CFTypeID;
typedef const void *CFTypeRef;
typedef const void *CFPropertyListRef;
typedef const struct __CFAllocator *CFAllocatorRef;
typedef const struct __CFString *CFStringRef;
typedef const struct __CFNumber *CFNumberRef;
typedef const struct __CFData *CFDataRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef struct __CFDictionary *CFMutableDictionaryRef;
typedef const struct __CFURL *CFURLRef;
typedef const struct __CFError *CFErrorRef;
typedef struct { CFIndex opaque[6]; } CFDictionaryKeyCallBacks;
typedef struct { CFIndex opaque[5]; } CFDictionaryValueCallBacks;
extern const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks;
extern const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks;
enum { kCFNumberSInt32Type = 3 };
enum { kCFStringEncodingUTF8 = 0x08000100 };
enum { kCFPropertyListBinaryFormat_v1_0 = 200 };

CFTypeRef CFRetain(CFTypeRef object);
void CFRelease(CFTypeRef object);
CFTypeID CFGetTypeID(CFTypeRef object);
CFTypeID CFNumberGetTypeID(void);
CFTypeID CFDataGetTypeID(void);
CFTypeID CFStringGetTypeID(void);
CFTypeID CFDictionaryGetTypeID(void);
CFStringRef CFStringCreateWithCString(CFAllocatorRef allocator, const char *string, UInt32 encoding);
Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex size, UInt32 encoding);
CFNumberRef CFNumberCreate(CFAllocatorRef allocator, CFIndex type, const void *value);
Boolean CFNumberGetValue(CFNumberRef number, CFIndex type, void *value);
CFDataRef CFDataCreate(CFAllocatorRef allocator, const UInt8 *bytes, CFIndex length);
const UInt8 *CFDataGetBytePtr(CFDataRef data);
CFIndex CFDataGetLength(CFDataRef data);
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef allocator, CFIndex capacity, const CFDictionaryKeyCallBacks *keys,
                                                 const CFDictionaryValueCallBacks *values);
void CFDictionarySetValue(CFMutableDictionaryRef dictionary, const void *key, const void *value);
void CFDictionaryRemoveValue(CFMutableDictionaryRef dictionary, const void *key);
const void *CFDictionaryGetValue(CFDictionaryRef dictionary, const void *key);
CFMutableDictionaryRef CFDictionaryCreateMutableCopy(CFAllocatorRef allocator, CFIndex capacity, CFDictionaryRef dictionary);
CFDataRef CFPropertyListCreateData(CFAllocatorRef allocator, CFPropertyListRef list, CFIndex format, unsigned long options,
                                   CFErrorRef *error);
CFPropertyListRef CFPropertyListCreateWithData(CFAllocatorRef allocator, CFDataRef data, unsigned long options, CFIndex *format,
                                               CFErrorRef *error);
CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef allocator, const UInt8 *path, CFIndex length, Boolean is_directory);

// CoreAudioTypes

typedef struct {
  Float64 mSampleRate;
  UInt32 mFormatID;
  UInt32 mFormatFlags;
  UInt32 mBytesPerPacket;
  UInt32 mFramesPerPacket;
  UInt32 mBytesPerFrame;
  UInt32 mChannelsPerFrame;
  UInt32 mBitsPerChannel;
  UInt32 mReserved;
} AudioStreamBasicDescription;
enum {
  kAudioFormatLinearPCM = 0x6C70636D,
  kAudioFormatFlagIsFloat = 1,
  kAudioFormatFlagIsPacked = 8,
  kAudioFormatFlagIsNonInterleaved = 32,
  kAudioFormatFlagsNativeFloatPacked = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
};

typedef struct {
  UInt32 mNumberChannels;
  UInt32 mDataByteSize;
  void *mData;
} AudioBuffer;
typedef struct {
  UInt32 mNumberBuffers;
  AudioBuffer mBuffers[1];
} AudioBufferList;

typedef struct {
  Float64 mSampleTime;
  UInt64 mHostTime;
  Float64 mRateScalar;
  UInt64 mWordClockTime;
  struct {
    SInt16 mSubframes, mSubframeDivisor;
    UInt32 mCounter, mType, mFlags;
    SInt16 mHours, mMinutes, mSeconds, mFrames;
  } mSMPTETime;
  UInt32 mFlags;
  UInt32 mReserved;
} AudioTimeStamp;
enum { kAudioTimeStampSampleTimeValid = 1 };
enum { kAudio_ParamError = -50, kAudio_MemFullError = -108 };

// AudioComponent

typedef struct {
  OSType componentType;
  OSType componentSubType;
  OSType componentManufacturer;
  UInt32 componentFlags;
  UInt32 componentFlagsMask;
} AudioComponentDescription;
typedef struct ComponentInstanceRecord *AudioComponentInstance;
typedef AudioComponentInstance AudioUnit;
typedef OSStatus (*AudioComponentMethod)(void *self, ...);
typedef struct AudioComponentPlugInInterface {
  OSStatus (*Open)(void *self, AudioComponentInstance instance);
  OSStatus (*Close)(void *self);
  AudioComponentMethod (*Lookup)(SInt16 selector);
  void *reserved;
} AudioComponentPlugInInterface;

// AudioUnit

typedef UInt32 AudioUnitPropertyID;
typedef UInt32 AudioUnitScope;
typedef UInt32 AudioUnitElement;
typedef UInt32 AudioUnitParameterID;
typedef Float32 AudioUnitParameterValue;
typedef UInt32 AudioUnitRenderActionFlags;
typedef struct AudioUnitParameterEvent AudioUnitParameterEvent;
typedef void (*AudioUnitPropertyListenerProc)(void *context, AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope,
                                              AudioUnitElement element);
typedef OSStatus (*AURenderCallback)(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus,
                                     UInt32 frames, AudioBufferList *data);

enum {
  kAudioUnitType_MusicDevice = 0x61756D75,

  kAudioUnitInitializeSelect = 1,
  kAudioUnitUninitializeSelect = 2,
  kAudioUnitGetPropertyInfoSelect = 3,
  kAudioUnitGetPropertySelect = 4,
  kAudioUnitSetPropertySelect = 5,
  kAudioUnitGetParameterSelect = 6,
  kAudioUnitSetParameterSelect = 7,
  kAudioUnitResetSelect = 9,
  kAudioUnitAddPropertyListenerSelect = 10,
  kAudioUnitRemovePropertyListenerSelect = 11,
  kAudioUnitRenderSelect = 14,
  kAudioUnitAddRenderNotifySelect = 15,
  kAudioUnitRemoveRenderNotifySelect = 16,
  kAudioUnitScheduleParametersSelect = 17,
  kAudioUnitRemovePropertyListenerWithUserDataSelect = 18,
  kMusicDeviceMIDIEventSelect = 0x0101,
  kMusicDeviceSysExSelect = 0x0102,
  kMusicDeviceStartNoteSelect = 0x0105,
  kMusicDeviceStopNoteSelect = 0x0106,

  kAudioUnitScope_Global = 0,
  kAudioUnitScope_Input = 1,
  kAudioUnitScope_Output = 2,
  kAudioUnitScope_Group = 3,
  kAudioUnitScope_Part = 4,

  kAudioUnitProperty_ClassInfo = 0,
  kAudioUnitProperty_SampleRate = 2,
  kAudioUnitProperty_ParameterList = 3,
  kAudioUnitProperty_StreamFormat = 8,
  kAudioUnitProperty_ElementCount = 11,
  kAudioUnitProperty_Latency = 12,
  kAudioUnitProperty_SupportedNumChannels = 13,
  kAudioUnitProperty_MaximumFramesPerSlice = 14,
  kAudioUnitProperty_TailTime = 20,
  kAudioUnitProperty_LastRenderError = 22,
  kAudioUnitProperty_HostCallbacks = 27,
  kAudioUnitProperty_CocoaUI = 31,
  kAudioUnitProperty_PresentPreset = 36,
  kAudioUnitProperty_OfflineRender = 37,
  kMusicDeviceProperty_InstrumentCount = 1000,

  kAudioUnitRenderAction_PreRender = 1 << 2,
  kAudioUnitRenderAction_PostRender = 1 << 3,
  kAudioUnitRenderAction_PostRenderError = 1 << 8,

  kAudioUnitErr_InvalidProperty = -10879,
  kAudioUnitErr_InvalidParameter = -10878,
  kAudioUnitErr_InvalidElement = -10877,
  kAudioUnitErr_TooManyFramesToProcess = -10874,
  kAudioUnitErr_FormatNotSupported = -10868,
  kAudioUnitErr_Uninitialized = -10867,
  kAudioUnitErr_InvalidScope = -10866,
  kAudioUnitErr_PropertyNotWritable = -10865,
  kAudioUnitErr_InvalidPropertyValue = -10851,
  kAudioUnitErr_Initialized = -10849,
};

typedef struct {
  SInt16 inChannels;
  SInt16 outChannels;
} AUChannelInfo;
typedef struct {
  SInt32 presetNumber;
  CFStringRef presetName;
} AUPreset;
typedef struct {
  CFURLRef mCocoaAUViewBundleLocation;
  CFStringRef mCocoaAUViewClass[1];
} AudioUnitCocoaViewInfo;

typedef OSStatus (*HostCallback_GetBeatAndTempo)(void *host, Float64 *beat, Float64 *tempo);
typedef OSStatus (*HostCallback_GetMusicalTimeLocation)(void *host, UInt32 *samples_to_next_beat, Float32 *numerator,
                                                        UInt32 *denominator, Float64 *measure_beat);
typedef OSStatus (*HostCallback_GetTransportState)(void *host, Boolean *is_playing, Boolean *has_changed, Float64 *sample,
                                                   Boolean *is_cycling, Float64 *cycle_start, Float64 *cycle_end);
typedef OSStatus (*HostCallback_GetTransportState2)(void *host, Boolean *is_playing, Boolean *is_recording, Boolean *has_changed,
                                                    Float64 *sample, Boolean *is_cycling, Float64 *cycle_start, Float64 *cycle_end);
typedef struct {
  void *hostUserData;
  HostCallback_GetBeatAndTempo beatAndTempoProc;
  HostCallback_GetMusicalTimeLocation musicalTimeLocationProc;
  HostCallback_GetTransportState transportStateProc;
  HostCallback_GetTransportState2 transportStateProc2;
} HostCallbackInfo;

typedef UInt32 MusicDeviceInstrumentID;
typedef UInt32 MusicDeviceGroupID;
typedef UInt32 NoteInstanceID;
typedef struct MusicDeviceNoteParams MusicDeviceNoteParams;

#define kAUPresetVersionKey "version"
#define kAUPresetTypeKey "type"
#define kAUPresetSubtypeKey "subtype"
#define kAUPresetManufacturerKey "manufacturer"
#define kAUPresetDataKey "data"
#define kAUPresetNameKey "name"

#ifdef __cplusplus
}
#endif

#endif
#endif
