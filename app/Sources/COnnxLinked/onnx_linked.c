#include "onnx_linked.h"

// As its own header has it, but for the type.
extern const void *OrtGetApiBase(void);

const void *onnx_linked_api_base(void) { return OrtGetApiBase(); }
