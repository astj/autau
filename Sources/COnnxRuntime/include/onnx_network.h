// Runs networks on arrays of floats with ONNX Runtime. The runtime itself is not linked: whoever uses this says where it
// is.
#ifndef AUTAU_ONNX_NETWORK_H
#define AUTAU_ONNX_NETWORK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct aon_network aon_network;

/// Loads the library of the runtime, which stays until the process ends, and returns what its `OrtGetApiBase` does.
/// NULL when that fails; `message` then says why.
const void *aon_load_runtime(const char *library_path, char *message, size_t message_size);

/// `api_base`: what `OrtGetApiBase` of the runtime returns. NULL when the network cannot be loaded.
aon_network *aon_create(const void *api_base, const char *model_path, int threads, char *message, size_t message_size);
void aon_destroy(aon_network *network);

/// An input or output of a network. `values` has the size that `shape` has.
typedef struct {
    const char *name;
    float *values;
    const int64_t *shape;
    size_t dimensions;
} aon_tensor;

/// Fills the values of the output, whose shape has to be what the network returns, and only reads those of the inputs.
/// False when it fails.
bool aon_run(aon_network *network, const aon_tensor *inputs, size_t input_count, const aon_tensor *output,
             char *message, size_t message_size);

#ifdef __cplusplus
}
#endif

#endif
