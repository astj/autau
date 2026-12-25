#include "render_kernel.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct ark_snapshot {
  ark_snapshot *next_retired;
  void *context;
  double sample_rate;
  double start_beat;
  int32_t clip_count;
  int32_t tempo_count;
  ark_clip *clips;
  ark_tempo *tempos;
};

/// Something that sounds: a song at a position, or silence when there is no snapshot.
typedef struct {
  ark_snapshot *snapshot;
  int64_t position;
} voice;

struct ark_kernel {
  // Shared.
  _Atomic(ark_snapshot *) pending;
  _Atomic(ark_snapshot *) retired;
  _Atomic(double) seconds;
  atomic_bool is_playing;
  atomic_bool is_tempo_wrong;

  // The audio thread's own.
  ark_snapshot *current;
  int64_t position;
  bool was_playing;
  /// What the output fades away from.
  voice fading;
  int32_t fade_length;
  int32_t fade_done;
};

static const double kTicksPerBeat = 480;
static const double kFadeSeconds = 0.005;
/// Hosts round their positions; less than this is not a jump.
static const double kJumpSeconds = 0.002;

ark_snapshot *ark_snapshot_create(const ark_clip *clips, int32_t clip_count, const ark_tempo *tempos, int32_t tempo_count,
                                  double sample_rate, double start_beat, void *context) {
  ark_snapshot *snapshot = calloc(1, sizeof(ark_snapshot));
  snapshot->context = context;
  snapshot->sample_rate = sample_rate;
  snapshot->start_beat = start_beat;
  snapshot->clip_count = clip_count;
  snapshot->tempo_count = tempo_count;
  snapshot->clips = malloc(sizeof(ark_clip) * (size_t)(clip_count + 1));
  snapshot->tempos = malloc(sizeof(ark_tempo) * (size_t)(tempo_count + 1));
  if (clip_count > 0) memcpy(snapshot->clips, clips, sizeof(ark_clip) * (size_t)clip_count);
  if (tempo_count > 0) memcpy(snapshot->tempos, tempos, sizeof(ark_tempo) * (size_t)tempo_count);
  return snapshot;
}

void *ark_snapshot_destroy(ark_snapshot *snapshot) {
  void *context = snapshot->context;
  free(snapshot->clips);
  free(snapshot->tempos);
  free(snapshot);
  return context;
}

ark_kernel *ark_create(void) { return calloc(1, sizeof(ark_kernel)); }

void ark_destroy(ark_kernel *kernel) { free(kernel); }

ark_snapshot *ark_take_last(ark_kernel *kernel) {
  ark_snapshot *snapshot = ark_collect(kernel);
  if (snapshot) return snapshot;
  snapshot = atomic_exchange(&kernel->pending, NULL);
  if (snapshot) return snapshot;
  if (kernel->fading.snapshot && kernel->fading.snapshot != kernel->current) {
    snapshot = kernel->fading.snapshot;
  } else {
    snapshot = kernel->current;
    kernel->current = NULL;
  }
  kernel->fading.snapshot = NULL;
  return snapshot;
}

ark_snapshot *ark_publish(ark_kernel *kernel, ark_snapshot *snapshot) {
  return atomic_exchange_explicit(&kernel->pending, snapshot, memory_order_acq_rel);
}

// `retired` is a stack that only the audio thread pushes to. The one other operation on it is popping, so a push has
// to try again at most as often as something is popped meanwhile.

ark_snapshot *ark_collect(ark_kernel *kernel) {
  ark_snapshot *head = atomic_load_explicit(&kernel->retired, memory_order_acquire);
  // Nobody else pops, and a popped snapshot is never pushed again, so `next_retired` stays valid.
  while (head && !atomic_compare_exchange_weak_explicit(&kernel->retired, &head, head->next_retired, memory_order_acq_rel,
                                                        memory_order_acquire)) {
  }
  return head;
}

static void retire(ark_kernel *kernel, ark_snapshot *snapshot) {
  if (!snapshot) return;
  ark_snapshot *head = atomic_load_explicit(&kernel->retired, memory_order_relaxed);
  do {
    snapshot->next_retired = head;
  } while (!atomic_compare_exchange_weak_explicit(&kernel->retired, &head, snapshot, memory_order_release, memory_order_relaxed));
}

ark_status ark_get_status(const ark_kernel *kernel) {
  ark_status status;
  status.is_playing = atomic_load_explicit(&kernel->is_playing, memory_order_relaxed);
  status.is_tempo_wrong = atomic_load_explicit(&kernel->is_tempo_wrong, memory_order_relaxed);
  status.seconds = atomic_load_explicit(&kernel->seconds, memory_order_relaxed);
  return status;
}

static const ark_tempo *tempo_at(const ark_snapshot *snapshot, double tick) {
  const ark_tempo *tempo = snapshot->tempos;
  for (int32_t i = 1; i < snapshot->tempo_count && snapshot->tempos[i].tick <= tick; ++i) tempo = &snapshot->tempos[i];
  return tempo;
}

/// Adds the song from `position` on to `output`, each sample times a gain that starts at `gain` and grows by `step`.
static void mix(const ark_snapshot *snapshot, int64_t position, float *output, int32_t frames, float gain, float step) {
  if (!snapshot) return;
  const int64_t end = position + frames;
  for (int32_t i = 0; i < snapshot->clip_count; ++i) {
    const ark_clip *clip = &snapshot->clips[i];
    if (clip->start >= end) break;
    const int64_t from = clip->start > position ? clip->start : position;
    const int64_t clip_end = clip->start + clip->count;
    const int64_t to = clip_end < end ? clip_end : end;
    for (int64_t t = from; t < to; ++t) {
      const int32_t k = (int32_t)(t - position);
      output[k] += clip->samples[t - clip->start] * (gain + step * (float)k);
    }
  }
}

static void end_fade(ark_kernel *kernel) {
  if (kernel->fading.snapshot != kernel->current) retire(kernel, kernel->fading.snapshot);
  kernel->fading.snapshot = NULL;
  kernel->fade_length = 0;
}

/// Fades from what sounds now to what will be set after this call.
static void begin_fade(ark_kernel *kernel, double sample_rate) {
  end_fade(kernel);
  if (kernel->was_playing) {
    kernel->fading.snapshot = kernel->current;
    kernel->fading.position = kernel->position;
  }
  kernel->fade_length = (int32_t)(kFadeSeconds * sample_rate) + 1;
  kernel->fade_done = 0;
}

void ark_process(ark_kernel *kernel, const ark_transport *transport, float *output, int32_t frames) {
  memset(output, 0, sizeof(float) * (size_t)frames);

  // During a fade a new snapshot waits, so that two songs at most sound at a time.
  if (transport->is_offline) end_fade(kernel);
  ark_snapshot *replaced = NULL;
  bool is_new = false;
  if (kernel->fade_length == 0) {
    ark_snapshot *pending = atomic_exchange_explicit(&kernel->pending, NULL, memory_order_acq_rel);
    if (pending) {
      replaced = kernel->current;
      is_new = true;
      if (kernel->was_playing && !transport->is_offline) begin_fade(kernel, pending->sample_rate);
      if (kernel->fading.snapshot != replaced) retire(kernel, replaced);
      if (replaced && replaced->sample_rate != pending->sample_rate) {
        // The position counts other samples now.
        kernel->position = llround((double)kernel->position * pending->sample_rate / replaced->sample_rate);
      }
      kernel->current = pending;
    }
  }
  const ark_snapshot *song = kernel->current;
  if (!song) {
    kernel->was_playing = false;
    atomic_store_explicit(&kernel->is_playing, false, memory_order_relaxed);
    return;
  }

  const double tick = (transport->beat - song->start_beat) * kTicksPerBeat;
  const ark_tempo *tempo = tempo_at(song, tick);
  const double target = (tempo->seconds + (tick - tempo->tick) * tempo->seconds_per_tick) * song->sample_rate;
  const bool is_playing = transport->is_playing && isfinite(target) && fabs(target) < 1e15;
  if (is_playing) {
    if (!kernel->was_playing || fabs(target - (double)kernel->position) > kJumpSeconds * song->sample_rate) {
      if (!(is_new && kernel->fade_length > 0) && !transport->is_offline) begin_fade(kernel, song->sample_rate);
      kernel->position = llround(target);
    }
  } else if (kernel->was_playing && !transport->is_offline && !(is_new && kernel->fade_length > 0)) {
    begin_fade(kernel, song->sample_rate);
  }

  const ark_snapshot *sounding = is_playing ? song : NULL;
  int32_t faded = 0;
  if (kernel->fade_length > 0) {
    const int32_t left = kernel->fade_length - kernel->fade_done;
    faded = left < frames ? left : frames;
    const float step = 1.0f / (float)kernel->fade_length;
    const float gain = step * (float)kernel->fade_done;
    mix(sounding, kernel->position, output, faded, gain, step);
    mix(kernel->fading.snapshot, kernel->fading.position, output, faded, 1 - gain, -step);
    kernel->fading.position += faded;
    kernel->fade_done += faded;
    if (kernel->fade_done >= kernel->fade_length) end_fade(kernel);
  }
  mix(sounding, kernel->position + faded, output + faded, frames - faded, 1, 0);

  if (is_playing) {
    kernel->position += frames;
    const double song_tempo = 60 / (tempo->seconds_per_tick * kTicksPerBeat);
    atomic_store_explicit(&kernel->seconds, (double)kernel->position / song->sample_rate, memory_order_relaxed);
    atomic_store_explicit(&kernel->is_tempo_wrong, transport->tempo > 0 && fabs(transport->tempo - song_tempo) > 0.005 * song_tempo,
                          memory_order_relaxed);
  } else if (isfinite(target)) {
    // Where playing would start, for what to render first.
    atomic_store_explicit(&kernel->seconds, target / song->sample_rate, memory_order_relaxed);
  }
  kernel->was_playing = is_playing;
  atomic_store_explicit(&kernel->is_playing, is_playing, memory_order_relaxed);
}
