#include "host.h"

#include <math.h>

static const double kTicksPerBeat = 480;
static const int64_t kBeatsPerBar = 4;
/// Shorter than this, a loop is taken for a mistake.
static const double kShortestLoopSeconds = 0.05;
/// Positions stay below this, so that their sums and differences do not overflow.
static const double kLargestPosition = 1e15;
static const int64_t kNoEnd = INT64_C(1) << 62;

bool ark_host_play(ark_host *host, double sample_rate, double seconds, double end, double loop_start, double start_beat,
                   const ark_tempo *tempos, int32_t tempo_count) {
  if (tempo_count < 1 || !(sample_rate > 0) || !(fabs(seconds * sample_rate) < kLargestPosition)) return false;
  for (int32_t i = 0; i < tempo_count; ++i) {
    // A beat shorter than a sample would keep the audio thread counting.
    if (!(tempos[i].seconds_per_tick * kTicksPerBeat * sample_rate >= 1)) return false;
  }
  ark_host next = {.sample_rate = sample_rate, .start_beat = start_beat, .tempos = tempos, .tempo_count = tempo_count};
  next.position = llround(seconds * sample_rate);
  next.end = fabs(end * sample_rate) < kLargestPosition ? llround(end * sample_rate) : kNoEnd;
  next.loop_start = -1;
  if (next.end != kNoEnd && loop_start >= 0 && end - loop_start >= kShortestLoopSeconds) {
    next.loop_start = llround(loop_start * sample_rate);
  }
  *host = next;
  return true;
}

static ark_transport transport_at(const ark_host *host, bool is_playing) {
  const double seconds = (double)host->position / host->sample_rate;
  int32_t i = 0;
  while (i + 1 < host->tempo_count && host->tempos[i + 1].seconds <= seconds) i++;
  const ark_tempo *tempo = &host->tempos[i];
  const double tick = tempo->tick + (seconds - tempo->seconds) / tempo->seconds_per_tick;
  const ark_transport transport = {
      .is_playing = is_playing,
      .beat = host->start_beat + tick / kTicksPerBeat,
      .tempo = 60 / (tempo->seconds_per_tick * kTicksPerBeat),
  };
  return transport;
}

/// The sample at which a quarter note begins, counted from the start of the song.
static int64_t beat_position(const ark_host *host, int64_t beat) {
  const double tick = (double)beat * kTicksPerBeat;
  int32_t i = 0;
  while (i + 1 < host->tempo_count && host->tempos[i + 1].tick <= tick) i++;
  const ark_tempo *tempo = &host->tempos[i];
  return llround((tempo->seconds + (tick - tempo->tick) * tempo->seconds_per_tick) * host->sample_rate);
}

/// Adds the clicks of the block at the position: what still rings, and, if `starts`, those of the beats in it.
static void add_clicks(ark_host *host, bool starts, float *output, int32_t frames) {
  int32_t done = 0;
  if (starts) {
    const double tick = (transport_at(host, true).beat - host->start_beat) * kTicksPerBeat;
    // One early, as rounding may have put the position just past a beat that is still to sound.
    int64_t beat = (int64_t)floor(tick / kTicksPerBeat) - 1;
    if (beat < 0) beat = 0;
    while (beat_position(host, beat) < host->position) beat++;
    for (int64_t at; (at = beat_position(host, beat) - host->position) < frames; beat++) {
      ark_click_add(&host->click, host->sample_rate, output + done, (int32_t)at - done);
      ark_click_start(&host->click, beat % kBeatsPerBar == 0);
      done = (int32_t)at;
    }
  }
  ark_click_add(&host->click, host->sample_rate, output + done, frames - done);
}

bool ark_host_process(ark_host *host, ark_kernel *kernel, bool is_playing, bool has_clicks, float *output, int32_t frames) {
  // In parts, so that the end and the start of a loop are exact; the kernel fades over the jump itself.
  for (int32_t done = 0; done < frames;) {
    if (is_playing && host->position >= host->end) {
      if (host->loop_start >= 0) {
        host->position = host->loop_start;
      } else {
        is_playing = false;
      }
    }
    int32_t count = frames - done;
    if (is_playing && host->end - host->position < count) count = (int32_t)(host->end - host->position);
    const ark_transport transport = transport_at(host, is_playing);
    ark_process(kernel, &transport, output + done, count);
    add_clicks(host, is_playing && has_clicks, output + done, count);
    if (is_playing) host->position += count;
    done += count;
  }
  return is_playing && (host->loop_start >= 0 || host->position < host->end);
}
