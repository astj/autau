// Plays the part of a host, for tests: talks to an instrument the way Logic and auval do.
#ifndef AUTAU_AUDIO_UNIT_HOST_H
#define AUTAU_AUDIO_UNIT_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void *(*auh_factory)(const void *description);
typedef struct auh_host auh_host;

/// Asks for everything a host may ask for, also in wrong ways. Returns what was wrong, a line for each, for `free`.
char *auh_check(auh_factory factory);

/// Opens and initializes an instrument. Stereo.
auh_host *auh_open(auh_factory factory, double sample_rate, uint32_t max_frames);
void auh_close(auh_host *host);

/// What the instrument is told on the next render. Playing moves the position on.
void auh_set_transport(auh_host *host, bool is_playing, double beat, double tempo);
/// Takes the callbacks for the transport away, and gives them again.
bool auh_reset_callbacks(auh_host *host);
bool auh_set_offline(auh_host *host, bool is_offline);
/// Renders blocks of up to `max_frames`, and returns whether both channels were equal and there was no error.
bool auh_render(auh_host *host, float *output, int32_t frames);

/// A property list as a file would have it, for `free`.
void *auh_copy_state(auh_host *host, size_t *size);
bool auh_restore_state(auh_host *host, const void *state, size_t size);
/// How often the instrument said that there is something new to save.
int32_t auh_change_count(const auh_host *host);
/// Reads a property that is a pointer.
void *auh_get_pointer(auh_host *host, uint32_t property);

#ifdef __cplusplus
}
#endif

#endif
