// Plays a kernel through the speaker, standing in for a host's transport.
#ifndef AUTAU_PLAYER_H
#define AUTAU_PLAYER_H

#include "render_kernel.h"

typedef struct aap_player aap_player;

/// `kernel` must stay until the player is destroyed. NULL when there is no output.
aap_player *aap_create(ark_kernel *kernel, double sample_rate);
void aap_destroy(aap_player *player);

/// Plays from `seconds` after the start of the song, which is at `start_beat`. `tempos` are those of the song, at
/// least one, in order; they are copied. Returns whether it could.
bool aap_play(aap_player *player, double seconds, double start_beat, const ark_tempo *tempos, int32_t tempo_count);
void aap_stop(aap_player *player);

#endif
