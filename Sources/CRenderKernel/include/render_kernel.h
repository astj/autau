// Plays finished audio at the host's transport position. The only code of autau that runs on the audio thread:
// `ark_process` neither allocates, frees, locks nor calls out.
#ifndef AUTAU_RENDER_KERNEL_H
#define AUTAU_RENDER_KERNEL_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ark_kernel ark_kernel;
typedef struct ark_snapshot ark_snapshot;

/// Mono audio at the sample rate of its snapshot.
typedef struct {
  const float *samples;
  int64_t count;
  /// In samples from the start of the song. May be negative.
  int64_t start;
} ark_clip;

/// A tempo and where it begins.
typedef struct {
  double tick;
  double seconds;
  double seconds_per_tick;
} ark_tempo;

/// What the host says about a block.
typedef struct {
  bool is_playing;
  /// The host does not wait for real time, so changes need no fade.
  bool is_offline;
  /// Position of the first sample, in quarter notes.
  double beat;
  /// Quarter notes per minute; 0 when unknown.
  double tempo;
} ark_transport;

typedef struct {
  bool is_playing;
  /// Whether the host's tempo differs from the song's at this position. Never without clips.
  bool is_tempo_wrong;
  /// In seconds from the start of the song.
  double seconds;
} ark_status;

// Any thread but the audio thread.

/// A song as it is at one time. `clips` are in order of `start`, and `tempos`, at least one, in order of `tick`; both
/// arrays are copied, the samples are not. `context` comes back from `ark_snapshot_destroy`, after which the samples
/// are not used any more. `start_beat` is where the host has the start of the song.
ark_snapshot *ark_snapshot_create(const ark_clip *clips, int32_t clip_count, const ark_tempo *tempos, int32_t tempo_count,
                                  double sample_rate, double start_beat, void *context);
void *ark_snapshot_destroy(ark_snapshot *snapshot);

ark_kernel *ark_create(void);
/// Only when the audio thread is done with it. Call `ark_take_last` until it returns NULL first.
void ark_destroy(ark_kernel *kernel);
ark_snapshot *ark_take_last(ark_kernel *kernel);

/// Hands over the next snapshot. Returns the one before if the audio thread never got to it, for destroying.
/// Calls must not overlap, here and in `ark_collect`.
ark_snapshot *ark_publish(ark_kernel *kernel, ark_snapshot *snapshot);
/// A snapshot the audio thread is done with, for destroying, or NULL. Call until it returns NULL.
ark_snapshot *ark_collect(ark_kernel *kernel);
ark_status ark_get_status(const ark_kernel *kernel);
/// Sounds a tone at `frequency` hertz after the song, playing or not, until it is 0 again; never offline. Another
/// frequency is another note. May be called from several threads.
void ark_set_guide(ark_kernel *kernel, double frequency);

// The audio thread.

/// Writes `frames` samples to `output`.
void ark_process(ark_kernel *kernel, const ark_transport *transport, float *output, int32_t frames);

#ifdef __cplusplus
}
#endif

#endif
