#include "onnx_network.h"
#include "onnxruntime/onnxruntime_c_api.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

struct aon_network {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

aon_get_api_base aon_load_runtime(const char *library_path, char *message, size_t message_size) {
    void *library = dlopen(library_path, RTLD_NOW | RTLD_LOCAL);
    void *function = library ? dlsym(library, "OrtGetApiBase") : NULL;
    if (!function) {
        const char *error = dlerror();
        snprintf(message, message_size, "%s", error ? error : "not ONNX Runtime");
    }
    return (aon_get_api_base)function;
}

/// Whether the call went well.
static bool ok(const OrtApi *api, OrtStatus *status, char *message, size_t message_size) {
    if (!status) return true;
    snprintf(message, message_size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return false;
}

aon_network *aon_create(aon_get_api_base get_api_base, const char *model_path, int threads, char *message, size_t message_size) {
    const OrtApiBase *base = get_api_base();
    // Later runtimes still have the functions of this version.
    const OrtApi *api = base->GetApi(ORT_API_VERSION);
    if (!api) {
        snprintf(message, message_size, "ONNX Runtime %s is older than the API version %d", base->GetVersionString(), ORT_API_VERSION);
        return NULL;
    }
    aon_network *network = calloc(1, sizeof *network);
    if (!network) return NULL;
    network->api = api;
    OrtSessionOptions *options = NULL;
    bool done = ok(api, api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "autau", &network->env), message, message_size)
        // Official builds of later versions report to Microsoft unless told not to.
        && ok(api, api->DisableTelemetryEvents(network->env), message, message_size)
        && ok(api, api->CreateSessionOptions(&options), message, message_size)
        && ok(api, api->SetIntraOpNumThreads(options, threads), message, message_size)
        // It would keep what the longest input needed.
        && ok(api, api->DisableCpuMemArena(options), message, message_size)
        && ok(api, api->CreateSession(network->env, model_path, options, &network->session), message, message_size)
        && ok(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &network->memory), message, message_size);
    if (options) api->ReleaseSessionOptions(options);
    if (!done) {
        aon_destroy(network);
        return NULL;
    }
    return network;
}

void aon_destroy(aon_network *network) {
    if (!network) return;
    if (network->memory) network->api->ReleaseMemoryInfo(network->memory);
    if (network->session) network->api->ReleaseSession(network->session);
    if (network->env) network->api->ReleaseEnv(network->env);
    free(network);
}

bool aon_run(aon_network *network, const aon_tensor *inputs, size_t input_count, const aon_tensor *output,
             char *message, size_t message_size) {
    enum { most_inputs = 4 };
    if (input_count > most_inputs) {
        snprintf(message, message_size, "%zu inputs are too many", input_count);
        return false;
    }
    const OrtApi *api = network->api;
    // The output comes last.
    OrtValue *values[most_inputs + 1] = {NULL};
    const char *names[most_inputs];
    bool done = true;
    for (size_t i = 0; done && i <= input_count; i++) {
        const aon_tensor *tensor = i < input_count ? &inputs[i] : output;
        size_t bytes = sizeof(float);
        for (size_t k = 0; k < tensor->dimensions; k++) bytes *= (size_t)tensor->shape[k];
        if (i < input_count) names[i] = tensor->name;
        done = ok(api, api->CreateTensorWithDataAsOrtValue(network->memory, tensor->values, bytes, tensor->shape, tensor->dimensions,
                                                           ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &values[i]), message, message_size);
    }
    // An output that is given has to have the right shape.
    done = done && ok(api, api->Run(network->session, NULL, names, (const OrtValue *const *)values, input_count,
                                    &output->name, 1, &values[input_count]), message, message_size);
    for (size_t i = 0; i <= input_count; i++) {
        if (values[i]) api->ReleaseValue(values[i]);
    }
    return done;
}
