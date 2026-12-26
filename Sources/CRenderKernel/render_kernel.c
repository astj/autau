#include "render_kernel.h"

#include "tones.h"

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
  /// The guide tone: its frequency, and how many notes there have been, as one word so that they agree.
  _Atomic(uint64_t) guide;

  // The audio thread's own.
  ark_snapshot *current;
  int64_t position;
  bool was_playing;
  /// What the output fades away from.
  voice fading;
  int32_t fade_length;
  int32_t fade_done;
  ark_guide_tone tone;
  /// The last `guide` that was acted on.
  uint64_t guide_heard;
};

static const double kTicksPerBeat = 480;
static const double kFadeSeconds = 0.005;
/// Hosts round their positions; less than this is not a jump.
static const double kJumpSeconds = 0.002;
/// For the guide tone while no song says.
static const double kDefaultSampleRate = 44100;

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

static float guide_frequency(uint64_t guide) {
  const uint32_t bits = (uint32_t)guide;
  float frequency;
  memcpy(&frequency, &bits, sizeof frequency);
  return frequency;
}

void ark_set_guide(ark_kernel *kernel, double frequency) {
  const float next = frequency > 0 && frequency < 1e5 ? (float)frequency : 0;
  uint32_t bits;
  memcpy(&bits, &next, sizeof bits);
  uint64_t old = atomic_load_explicit(&kernel->guide, memory_order_relaxed);
  uint64_t guide;
  do {
    if (guide_frequency(old) == next) return;
    // Counted, for the audio thread to hear a note that ended and began again between two blocks.
    const uint32_t count = (uint32_t)(old >> 32) + (next > 0);
    guide = (uint64_t)count << 32 | bits;
  } while (!atomic_compare_exchange_weak_explicit(&kernel->guide, &old, guide, memory_order_relaxed, memory_order_relaxed));
}

static void add_guide(ark_kernel *kernel, bool is_offline, float *output, int32_t frames) {
  const uint64_t guide = atomic_load_explicit(&kernel->guide, memory_order_relaxed);
  if (is_offline) {
    // A bounce has only the song, and the note does not come back after it.
    ark_guide_tone_reset(&kernel->tone);
    kernel->guide_heard = guide;
    return;
  }
  if (guide != kernel->guide_heard) {
    const float frequency = guide_frequency(guide);
    if (frequency > 0) {
      ark_guide_tone_start(&kernel->tone, frequency);
    } else {
      ark_guide_tone_stop(&kernel->tone);
    }
    kernel->guide_heard = guide;
  }
  const double sample_rate = kernel->current ? kernel->current->sample_rate : kDefaultSampleRate;
  ark_guide_tone_add(&kernel->tone, sample_rate, output, frames);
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
  if (kernel->was_playing) {
    kernel->fading.snapshot = kernel->current;
    kernel->fading.position = kernel->position;
  }
  kernel->fade_length = (int32_t)(kFadeSeconds * sample_rate) + 1;
  kernel->fade_done = 0;
}

/// Where the host is in a song, in samples.
static double target_position(const ark_snapshot *song, const ark_transport *transport, const ark_tempo **tempo) {
  const double tick = (transport->beat - song->start_beat) * kTicksPerBeat;
  *tempo = tempo_at(song, tick);
  return ((*tempo)->seconds + (tick - (*tempo)->tick) * (*tempo)->seconds_per_tick) * song->sample_rate;
}

/// Follows the host, `offset` samples into the block. Only between fades, so that each one ends before the next begins,
/// and two songs at most sound at a time. What happens during a fade waits for its end, 5 ms at most.
static void follow(ark_kernel *kernel, const ark_transport *transport, int32_t offset) {
  bool needs_fade = false;
  const ark_snapshot *old = kernel->current;
  const int64_t old_position = kernel->position;
  ark_snapshot *pending = atomic_exchange_explicit(&kernel->pending, NULL, memory_order_acq_rel);
  const ark_snapshot *song = pending ? pending : old;
  if (!song) return;
  int64_t position = old_position;
  if (pending) {
    needs_fade = kernel->was_playing;
    // The position may count other samples now.
    if (old) position = llround((double)position * song->sample_rate / old->sample_rate);
  }

  const ark_tempo *tempo;
  const double target = target_position(song, transport, &tempo) + offset;
  const bool is_playing = transport->is_playing && isfinite(target) && fabs(target) < 1e15;
  if (is_playing) {
    if (!kernel->was_playing || fabs(target - (double)position) > kJumpSeconds * song->sample_rate) {
      needs_fade = true;
      position = llround(target);
    }
  } else if (kernel->was_playing) {
    needs_fade = true;
  }

  if (needs_fade && !transport->is_offline) begin_fade(kernel, song->sample_rate);
  if (pending) {
    if (kernel->fading.snapshot != old) retire(kernel, kernel->current);
    kernel->current = pending;
  }
  kernel->position = position;
  kernel->was_playing = is_playing;

  if (is_playing) {
    const double song_tempo = 60 / (tempo->seconds_per_tick * kTicksPerBeat);
    // Without a song there is nothing to be wrong.
    const bool is_wrong = song->clip_count > 0 && transport->tempo > 0 && fabs(transport->tempo - song_tempo) > 0.005 * song_tempo;
    atomic_store_explicit(&kernel->is_tempo_wrong, is_wrong, memory_order_relaxed);
  } else if (isfinite(target)) {
    // Where playing would start, for what to render first.
    atomic_store_explicit(&kernel->seconds, target / song->sample_rate, memory_order_relaxed);
  }
}

void ark_process(ark_kernel *kernel, const ark_transport *transport, float *output, int32_t frames) {
  memset(output, 0, sizeof(float) * (size_t)frames);
  if (transport->is_offline) end_fade(kernel);
  for (int32_t done = 0; done < frames;) {
    if (kernel->fade_length == 0) follow(kernel, transport, done);
    const ark_snapshot *sounding = kernel->was_playing ? kernel->current : NULL;
    int32_t count = frames - done;
    if (kernel->fade_length > 0) {
      const int32_t left = kernel->fade_length - kernel->fade_done;
      if (count > left) count = left;
      const float step = 1.0f / (float)kernel->fade_length;
      const float gain = step * (float)kernel->fade_done;
      mix(sounding, kernel->position, output + done, count, gain, step);
      mix(kernel->fading.snapshot, kernel->fading.position, output + done, count, 1 - gain, -step);
      kernel->fading.position += count;
      kernel->fade_done += count;
      if (kernel->fade_done >= kernel->fade_length) end_fade(kernel);
    } else {
      mix(sounding, kernel->position, output + done, count, 1, 0);
    }
    if (kernel->was_playing) kernel->position += count;
    done += count;
  }
  add_guide(kernel, transport->is_offline, output, frames);
  if (kernel->was_playing) {
    atomic_store_explicit(&kernel->seconds, (double)kernel->position / kernel->current->sample_rate, memory_order_relaxed);
  }
  atomic_store_explicit(&kernel->is_playing, kernel->was_playing, memory_order_relaxed);
}
