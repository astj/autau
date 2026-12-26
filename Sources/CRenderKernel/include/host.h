// Stands in for a host's transport: the position in a song, its end and loop, and a metronome. It calls `ark_process`,
// so everything here is for the audio thread unless said otherwise, and neither allocates nor locks.
#ifndef AUTAU_HOST_H
#define AUTAU_HOST_H

#include "render_kernel.h"
#include "tones.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  double sample_rate;
  double start_beat;
  /// The next sample, from the start of the song.
  int64_t position;
  /// Far beyond any song when there is none.
  int64_t end;
  /// Negative when playing stops at the end.
  int64_t loop_start;
  const ark_tempo *tempos;
  int32_t tempo_count;
  ark_click click;
} ark_host;

/// Sets where playing goes from; not while `ark_host_process` runs. Playing starts `seconds` after the start of the
/// song, which is at `start_beat`. It stops at `end` seconds, INFINITY for never, or goes on from `loop_start` there
/// unless that is negative or less than 50 ms before the end. `tempos`, at least one, in order of `tick`, are not
/// copied. Returns false, leaving `host` as it was, if these cannot be played.
bool ark_host_play(ark_host *host, double sample_rate, double seconds, double end, double loop_start, double start_beat,
                   const ark_tempo *tempos, int32_t tempo_count);

/// Writes `frames` samples of `kernel` to `output`, with a click on each quarter note if `has_clicks`. Returns whether
/// it still plays, which is false once it has come to the end.
bool ark_host_process(ark_host *host, ark_kernel *kernel, bool is_playing, bool has_clicks, float *output, int32_t frames);

#ifdef __cplusplus
}
#endif

#endif
