#include "tones.h"

#include <math.h>

enum { kSilent, kAttack, kHeld, kRelease };

static const double kTwoPi = 6.283185307179586;

// The harmonics make a low note audible on small speakers. Together with them the peak is about 0.15.
static const double kGuideAmplitude = 0.144;
static const double kGuideSecond = 0.2;
static const double kGuideThird = 0.1;
static const double kAttackSeconds = 0.005;
/// A tone whose note off got lost dies away by itself.
static const double kDecaySeconds = 0.8;
static const double kReleaseSeconds = 0.06;
static const double kInaudible = 1e-4;

static const double kClickAmplitude = 0.3;
static const double kClickFrequency = 1000;
static const double kAccentFrequency = 1500;
static const double kClickSeconds = 0.03;
static const double kClickAttackSeconds = 0.001;

void ark_guide_tone_start(ark_guide_tone *tone, double frequency) {
  if (tone->stage == kSilent) {
    tone->phase = 0;
    tone->level = 0;
  }
  tone->frequency = frequency;
  tone->stage = kAttack;
}

void ark_guide_tone_stop(ark_guide_tone *tone) {
  if (tone->stage == kSilent || tone->stage == kRelease) return;
  tone->stage = kRelease;
  tone->release_step = 0;
}

void ark_guide_tone_reset(ark_guide_tone *tone) {
  tone->stage = kSilent;
  tone->level = 0;
}

void ark_guide_tone_add(ark_guide_tone *tone, double sample_rate, float *output, int32_t frames) {
  if (tone->stage == kSilent) return;
  const double increment = tone->frequency / sample_rate;
  // What would alias is left out.
  const double second = increment * 2 < 0.5 ? kGuideSecond : 0;
  const double third = increment * 3 < 0.5 ? kGuideThird : 0;
  const double rise = 1 / (kAttackSeconds * sample_rate);
  const double decay = exp(-1 / (kDecaySeconds * sample_rate));
  for (int32_t i = 0; i < frames; ++i) {
    if (tone->stage == kAttack) {
      tone->level += rise;
      if (tone->level >= 1) {
        tone->level = 1;
        tone->stage = kHeld;
      }
    } else if (tone->stage == kHeld) {
      tone->level *= decay;
    } else {
      if (tone->release_step == 0) tone->release_step = tone->level / (kReleaseSeconds * sample_rate);
      tone->level -= tone->release_step;
    }
    if (tone->level < kInaudible && tone->stage != kAttack) {
      ark_guide_tone_reset(tone);
      return;
    }
    const double angle = kTwoPi * tone->phase;
    const double wave = sin(angle) + second * sin(2 * angle) + third * sin(3 * angle);
    output[i] += (float)(kGuideAmplitude * tone->level * wave);
    tone->phase += increment;
    tone->phase -= floor(tone->phase);
  }
}

void ark_click_start(ark_click *click, bool is_accented) {
  click->position = 0;
  click->is_sounding = true;
  click->is_accented = is_accented;
}

void ark_click_add(ark_click *click, double sample_rate, float *output, int32_t frames) {
  if (!click->is_sounding) return;
  const double increment = kTwoPi * (click->is_accented ? kAccentFrequency : kClickFrequency) / sample_rate;
  const double length = kClickSeconds * sample_rate;
  const double attack = kClickAttackSeconds * sample_rate;
  for (int32_t i = 0; i < frames; ++i) {
    if (click->position >= length) {
      click->is_sounding = false;
      return;
    }
    // Falls to nothing by the end.
    const double left = 1 - click->position / length;
    const double rise = click->position < attack ? click->position / attack : 1;
    output[i] += (float)(kClickAmplitude * rise * left * left * sin(increment * click->position));
    click->position++;
  }
}
