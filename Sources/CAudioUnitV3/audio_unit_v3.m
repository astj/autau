#include "audio_unit_v3.h"

#ifdef __APPLE__
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { kMaximumChannels = 2 };

/// What the audio thread uses: no objects, so that nothing is retained there.
typedef struct {
  ark_kernel *kernel;
  void (^__unsafe_unretained wait_until_finished)(void);
  __unsafe_unretained AUHostMusicalContextBlock musical_context;
  __unsafe_unretained AUHostTransportStateBlock transport_state;
  /// For hosts that bring no memory: `maximum_frames` for each channel.
  float *buffer;
  AUAudioFrameCount maximum_frames;
  atomic_bool is_offline;
} render_state;

static ark_transport get_transport(render_state *state) {
  ark_transport transport = {.is_offline = atomic_load_explicit(&state->is_offline, memory_order_relaxed)};
  if (!state->musical_context || !state->transport_state) return transport;
  AUHostTransportStateFlags flags = 0;
  double sample = 0, start = 0, end = 0, tempo = 0, numerator = 0, beat = 0, downbeat = 0;
  NSInteger denominator = 0, offset = 0;
  if (!state->transport_state(&flags, &sample, &start, &end)) return transport;
  if (!state->musical_context(&tempo, &numerator, &denominator, &beat, &offset, &downbeat)) return transport;
  transport.is_playing = (flags & AUHostTransportStateMoving) != 0;
  transport.beat = beat;
  transport.tempo = tempo;
  return transport;
}

static AUAudioUnitStatus render(render_state *state, AudioUnitRenderActionFlags *flags, AUAudioFrameCount frames, AudioBufferList *output) {
  if (frames > state->maximum_frames) return kAudioUnitErr_TooManyFramesToProcess;
  if (output->mNumberBuffers == 0 || output->mNumberBuffers > kMaximumChannels) return kAudio_ParamError;
  const ark_transport transport = get_transport(state);
  if (transport.is_offline) state->wait_until_finished();
  for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
    AudioBuffer *buffer = &output->mBuffers[i];
    if (!buffer->mData) buffer->mData = state->buffer + i * state->maximum_frames;
    buffer->mDataByteSize = frames * sizeof(float);
  }
  float *first = output->mBuffers[0].mData;
  ark_process(state->kernel, &transport, first, (int32_t)frames);
  for (UInt32 i = 1; i < output->mNumberBuffers; i++) {
    if (output->mBuffers[i].mData != first) memcpy(output->mBuffers[i].mData, first, frames * sizeof(float));
  }
  return noErr;
}

@implementation AAVRenderer {
  render_state *_state;
  // These keep what the state points to.
  id _owner;
  void (^_waitUntilFinished)(void);
  AUHostMusicalContextBlock _musicalContext;
  AUHostTransportStateBlock _transportState;
}

- (instancetype)initWithKernel:(ark_kernel *)kernel owner:(id)owner waitUntilFinished:(void (^)(void))waitUntilFinished {
  if ((self = [super init])) {
    _owner = owner;
    _waitUntilFinished = [waitUntilFinished copy];
    _state = calloc(1, sizeof *_state);
    _state->kernel = kernel;
    _state->wait_until_finished = _waitUntilFinished;
  }
  return self;
}

- (void)dealloc {
  free(_state->buffer);
  free(_state);
}

- (void)prepareForFrames:(AUAudioFrameCount)maximumFrames
          musicalContext:(AUHostMusicalContextBlock)musicalContext
          transportState:(AUHostTransportStateBlock)transportState {
  _state->musical_context = nil;
  _state->transport_state = nil;
  _musicalContext = [musicalContext copy];
  _transportState = [transportState copy];
  _state->musical_context = _musicalContext;
  _state->transport_state = _transportState;
  free(_state->buffer);
  _state->buffer = calloc(maximumFrames > 0 ? maximumFrames : 1, kMaximumChannels * sizeof(float));
  _state->maximum_frames = maximumFrames;
}

- (BOOL)isOffline {
  return atomic_load(&_state->is_offline);
}

- (void)setIsOffline:(BOOL)isOffline {
  atomic_store(&_state->is_offline, isOffline);
}

- (AUInternalRenderBlock)renderBlock {
  render_state *state = _state;
  // Capturing it is enough to keep the state.
  __attribute__((objc_precise_lifetime)) AAVRenderer *renderer = self;
  return ^AUAudioUnitStatus(AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, AUAudioFrameCount frames, NSInteger bus,
                            AudioBufferList *output, const AURenderEvent *events, AURenderPullInputBlock pullInput) {
    (void)renderer;
    return render(state, flags, frames, output);
  };
}

@end
#endif
