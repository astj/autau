#include "player.h"

#include <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static const double kTicksPerBeat = 480;

struct aap_player {
  ark_kernel *kernel;
  AudioUnit unit;
  double sample_rate;
  atomic_bool is_playing;
  // The audio thread's while the unit runs; otherwise that of the caller.
  double seconds;
  double start_beat;
  ark_tempo *tempos;
  int32_t tempo_count;
};

/// The audio thread.
static OSStatus render(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                       AudioBufferList *output) {
  aap_player *player = context;
  ark_transport transport = {0};
  transport.is_playing = atomic_load_explicit(&player->is_playing, memory_order_relaxed);
  int32_t i = 0;
  while (i + 1 < player->tempo_count && player->tempos[i + 1].seconds <= player->seconds) i++;
  const ark_tempo tempo = player->tempos[i];
  const double tick = tempo.tick + (player->seconds - tempo.seconds) / tempo.seconds_per_tick;
  transport.beat = player->start_beat + tick / kTicksPerBeat;
  transport.tempo = 60 / (tempo.seconds_per_tick * kTicksPerBeat);
  ark_process(player->kernel, &transport, output->mBuffers[0].mData, (int32_t)frames);
  if (transport.is_playing) player->seconds += frames / player->sample_rate;
  return noErr;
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
  player->sample_rate = sample_rate;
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

bool aap_play(aap_player *player, double seconds, double start_beat, const ark_tempo *tempos, int32_t tempo_count) {
  if (tempo_count < 1) return false;
  // Returns when the audio thread is done.
  AudioOutputUnitStop(player->unit);
  free(player->tempos);
  player->tempos = malloc(sizeof *tempos * (size_t)tempo_count);
  memcpy(player->tempos, tempos, sizeof *tempos * (size_t)tempo_count);
  player->tempo_count = tempo_count;
  player->seconds = seconds;
  player->start_beat = start_beat;
  atomic_store(&player->is_playing, true);
  if (AudioOutputUnitStart(player->unit) == noErr) return true;
  atomic_store(&player->is_playing, false);
  return false;
}

// The unit goes on, for the kernel to fade out and to notice.
void aap_stop(aap_player *player) { atomic_store(&player->is_playing, false); }
