// The sounds autau makes itself: the guide tone of the editor and the click of a metronome. Both only add to a buffer,
// and neither allocates nor keeps anything but its struct, so that they can be used without the kernel.
#ifndef AUTAU_TONES_H
#define AUTAU_TONES_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A tone that sounds while a note is held. All zero is silence.
typedef struct {
  /// In cycles.
  double phase;
  double frequency;
  double level;
  /// What the level falls by each sample of the release; 0 until it is known.
  double release_step;
  int32_t stage;
} ark_guide_tone;

/// A note on, also while one sounds: the pitch changes where the wave is, and the level rises again from where it is.
void ark_guide_tone_start(ark_guide_tone *tone, double frequency);
/// The note off.
void ark_guide_tone_stop(ark_guide_tone *tone);
/// Silent at once.
void ark_guide_tone_reset(ark_guide_tone *tone);
void ark_guide_tone_add(ark_guide_tone *tone, double sample_rate, float *output, int32_t frames);

/// A click of a metronome. All zero is silence.
typedef struct {
  /// Samples since it started.
  int32_t position;
  bool is_sounding;
  bool is_accented;
} ark_click;

void ark_click_start(ark_click *click, bool is_accented);
void ark_click_add(ark_click *click, double sample_rate, float *output, int32_t frames);

#ifdef __cplusplus
}
#endif

#endif
