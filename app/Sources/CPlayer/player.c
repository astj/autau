#include "player.h"

#include "host.h"

#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct aap_player {
  ark_kernel *kernel;
  AudioUnit unit;
  atomic_bool is_playing;
  atomic_bool has_metronome;
  // The audio thread's while the unit runs; otherwise that of the caller.
  ark_host host;
  ark_tempo *tempos;
};

/// The audio thread.
static OSStatus render(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                       AudioBufferList *output) {
  aap_player *player = context;
  const bool was_playing = atomic_load_explicit(&player->is_playing, memory_order_relaxed);
  const bool has_clicks = atomic_load_explicit(&player->has_metronome, memory_order_relaxed);
  const bool is_playing = ark_host_process(&player->host, player->kernel, was_playing, has_clicks, output->mBuffers[0].mData,
                                           (int32_t)frames);
  // It came to the end.
  if (was_playing && !is_playing) atomic_store_explicit(&player->is_playing, false, memory_order_relaxed);
  return noErr;
}

/// Takes `tempos` over, only while the unit does not run.
static bool set_host(aap_player *player, double sample_rate, double seconds, double end, double loop_start, double start_beat,
                     const ark_tempo *tempos, int32_t tempo_count) {
  if (tempo_count < 1) return false;
  ark_tempo *copy = malloc(sizeof *tempos * (size_t)tempo_count);
  memcpy(copy, tempos, sizeof *tempos * (size_t)tempo_count);
  ark_host host;
  if (!ark_host_play(&host, sample_rate, seconds, end, loop_start, start_beat, copy, tempo_count)) {
    free(copy);
    return false;
  }
  free(player->tempos);
  player->tempos = copy;
  player->host = host;
  return true;
}

aap_player *aap_create(ark_kernel *kernel, double sample_rate) {
  AudioComponentDescription description = {
      .componentType = kAudioUnitType_Output,
      .componentSubType = kAudioUnitSubType_RemoteIO,
      .componentManufacturer = kAudioUnitManufacturer_Apple,
  };
  AudioComponent component = AudioComponentFindNext(NULL, &description);
  AudioUnit unit = NULL;
  if (!component || AudioComponentInstanceNew(component, &unit) != noErr) return NULL;

  aap_player *player = calloc(1, sizeof *player);
  player->kernel = kernel;
  player->unit = unit;
  // For the unit to run before anything was played.
  const ark_tempo tempo = {.seconds_per_tick = 60.0 / 120 / 480};
  if (!set_host(player, sample_rate, 0, INFINITY, -1, 0, &tempo, 1)) {
    aap_destroy(player);
    return NULL;
  }
  AudioStreamBasicDescription format = {
      .mSampleRate = sample_rate,
      .mFormatID = kAudioFormatLinearPCM,
      .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
      .mBytesPerPacket = sizeof(float),
      .mFramesPerPacket = 1,
      .mBytesPerFrame = sizeof(float),
      .mChannelsPerFrame = 1,
      .mBitsPerChannel = 32,
  };
  AURenderCallbackStruct callback = {.inputProc = render, .inputProcRefCon = player};
  if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof format) != noErr ||
      AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback, sizeof callback) != noErr ||
      AudioUnitInitialize(unit) != noErr) {
    aap_destroy(player);
    return NULL;
  }
  return player;
}

void aap_destroy(aap_player *player) {
  AudioOutputUnitStop(player->unit);
  AudioUnitUninitialize(player->unit);
  AudioComponentInstanceDispose(player->unit);
  free(player->tempos);
  free(player);
}

static bool is_running(const aap_player *player) {
  // Asked, as the system stops units by itself, for a phone call say.
  UInt32 is_running = 0;
  UInt32 size = sizeof is_running;
  return AudioUnitGetProperty(player->unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &is_running, &size) ==
             noErr &&
         is_running;
}

bool aap_wake(aap_player *player) { return is_running(player) || AudioOutputUnitStart(player->unit) == noErr; }

bool aap_play(aap_player *player, double seconds, double end, double loop_start, double start_beat, const ark_tempo *tempos,
              int32_t tempo_count) {
  // Returns when the audio thread is done.
  AudioOutputUnitStop(player->unit);
  if (!set_host(player, player->host.sample_rate, seconds, end, loop_start, start_beat, tempos, tempo_count)) {
    atomic_store(&player->is_playing, false);
    return false;
  }
  atomic_store(&player->is_playing, true);
  if (AudioOutputUnitStart(player->unit) == noErr) return true;
  atomic_store(&player->is_playing, false);
  return false;
}

// The unit goes on, for the kernel to fade out and to notice.
void aap_stop(aap_player *player) { atomic_store(&player->is_playing, false); }

void aap_set_metronome(aap_player *player, bool is_on) { atomic_store(&player->has_metronome, is_on); }
