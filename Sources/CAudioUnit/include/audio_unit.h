// An Audio Unit (version 2) instrument around a render kernel: the part that talks to the host. What the instrument
// plays, saves and shows is up to a core, given as a set of functions.
#ifndef AUTAU_AUDIO_UNIT_H
#define AUTAU_AUDIO_UNIT_H

#include <render_kernel.h>
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct aau_unit aau_unit;

/// None of these are called on the audio thread, but for `wait_until_finished` while the host renders offline.
typedef struct {
  /// The unit is for `aau_state_changed`; retain it to use it after this.
  void *(*create)(aau_unit *unit);
  void (*destroy)(void *core);
  /// Valid as long as the core.
  ark_kernel *(*kernel)(void *core);
  void (*set_sample_rate)(void *core, double sample_rate);
  /// Returns when the kernel has everything there is to play.
  void (*wait_until_finished)(void *core);
  /// Returns memory for `free`, or NULL.
  void *(*copy_state)(void *core, size_t *size);
  /// Returns whether `state` could be read. If not, nothing changes.
  bool (*restore_state)(void *core, const void *state, size_t size);
  /// The path of the bundle and the name of the class that makes the view, in UTF-8. Returns false when there is none.
  bool (*get_view)(char *bundle, size_t bundle_size, char *name, size_t name_size);
} aau_core_functions;

/// Gives a view in the same process the core, as a pointer. In global scope.
enum { kAutauProperty_Core = 64000 };

/// For the factory function a component names: takes an `AudioComponentDescription *` and returns an
/// `AudioComponentPlugInInterface *`, or NULL. `functions` must stay valid.
void *aau_create(const void *description, const aau_core_functions *functions);

/// Tells the host that there is something new to save. Not on the audio thread. Does nothing when the unit is closed.
void aau_state_changed(aau_unit *unit);
/// Keep the memory of a unit, though not its workings, after the host closed it.
void aau_retain(aau_unit *unit);
void aau_release(aau_unit *unit);

#ifdef __cplusplus
}
#endif

#endif
