#include "onnx_network.h"
#include "onnxruntime/onnxruntime_c_api.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

struct aon_network {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
    char *input_name;
    char *output_name;
};

const void *aon_load_runtime(const char *library_path, char *message, size_t message_size) {
    void *library = dlopen(library_path, RTLD_NOW | RTLD_LOCAL);
    const OrtApiBase *(ORT_API_CALL *function)(void) = library ? (const OrtApiBase *(ORT_API_CALL *)(void))dlsym(library, "OrtGetApiBase") : NULL;
    if (!function) {
        const char *error = dlerror();
        snprintf(message, message_size, "%s", error ? error : "not ONNX Runtime");
        return NULL;
    }
    return function();
}

/// Whether the call went well.
static bool ok(const OrtApi *api, OrtStatus *status, char *message, size_t message_size) {
    if (!status) return true;
    snprintf(message, message_size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return false;
}

// What a run needs comes in large blocks of ever other sizes. malloc of macOS and iOS keeps those for later, which makes
// for twice the memory; these go back to the system at once.

enum { header_size = 64, smallest_mapping = 1 << 16 };

static void *ORT_API_CALL allocate(OrtAllocator *allocator, size_t size) {
    (void)allocator;
    if (size == 0 || size > SIZE_MAX - header_size) return NULL;
    size += header_size;
    void *block = NULL;
    if (size >= smallest_mapping) {
        block = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (block == MAP_FAILED) return NULL;
    } else if (posix_memalign(&block, header_size, size) != 0) {
        return NULL;
    }
    *(size_t *)block = size;
    return (char *)block + header_size;
}

static void ORT_API_CALL deallocate(OrtAllocator *allocator, void *memory) {
    (void)allocator;
    if (!memory) return;
    void *block = (char *)memory - header_size;
    size_t size = *(size_t *)block;
    if (size >= smallest_mapping) {
        munmap(block, size);
    } else {
        free(block);
    }
}

static OrtMemoryInfo *allocator_info;

static const OrtMemoryInfo *ORT_API_CALL get_allocator_info(const OrtAllocator *allocator) {
    (void)allocator;
    return allocator_info;
}

/// Has the sessions of the environment, of which a process has one, use the functions above.
static bool share_allocator(const OrtApi *api, OrtEnv *env, char *message, size_t message_size) {
    // The runtime may ask for them as long as it is there.
    static OrtAllocator allocator = {.version = ORT_API_VERSION, .Alloc = allocate, .Free = deallocate, .Info = get_allocator_info, .Reserve = allocate};
    static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&mutex);
    bool done = allocator_info
        || ok(api, api->CreateCpuMemoryInfo(OrtDeviceAllocator, OrtMemTypeDefault, &allocator_info), message, message_size);
    if (done) {
        // Fails when another network has done it before.
        OrtStatus *status = api->RegisterAllocator(env, &allocator);
        if (status) api->ReleaseStatus(status);
    }
    pthread_mutex_unlock(&mutex);
    return done;
}

typedef OrtStatus *(ORT_API_CALL *get_name)(const OrtSession *, size_t, OrtAllocator *, char **);

static bool copy_name(aon_network *network, get_name get, OrtAllocator *allocator, char **copy, char *message, size_t message_size) {
    const OrtApi *api = network->api;
    char *name = NULL;
    if (!ok(api, get(network->session, 0, allocator, &name), message, message_size)) return false;
    *copy = strdup(name);
    return ok(api, api->AllocatorFree(allocator, name), message, message_size) && *copy;
}

aon_network *aon_create(const void *api_base, const char *model_path, int threads, char *message, size_t message_size) {
    const OrtApiBase *base = api_base;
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
    OrtAllocator *allocator = NULL;
    bool done = ok(api, api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "autau", &network->env), message, message_size)
        // Official builds of later versions report to Microsoft unless told not to.
        && ok(api, api->DisableTelemetryEvents(network->env), message, message_size)
        && share_allocator(api, network->env, message, message_size)
        && ok(api, api->CreateSessionOptions(&options), message, message_size)
        && ok(api, api->AddSessionConfigEntry(options, "session.use_env_allocators", "1"), message, message_size)
        && ok(api, api->SetIntraOpNumThreads(options, threads), message, message_size)
        // It would keep what the longest input needed.
        && ok(api, api->DisableCpuMemArena(options), message, message_size)
        // From the second input of a length on it would take one block for everything, larger by a third than what is in use.
        && ok(api, api->DisableMemPattern(options), message, message_size)
        && ok(api, api->CreateSession(network->env, model_path, options, &network->session), message, message_size)
        && ok(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &network->memory), message, message_size)
        && ok(api, api->GetAllocatorWithDefaultOptions(&allocator), message, message_size)
        && copy_name(network, api->SessionGetInputName, allocator, &network->input_name, message, message_size)
        && copy_name(network, api->SessionGetOutputName, allocator, &network->output_name, message, message_size);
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
    free(network->input_name);
    free(network->output_name);
    free(network);
}

bool aon_run(aon_network *network, const float *input, const int64_t *shape, size_t dimensions, float *output,
             char *message, size_t message_size) {
    const OrtApi *api = network->api;
    size_t bytes = sizeof(float);
    for (size_t i = 0; i < dimensions; i++) bytes *= (size_t)shape[i];
    OrtValue *values[2] = {NULL, NULL};
    // It does not write to the input. An output that is given has to have the right shape.
    bool done = ok(api, api->CreateTensorWithDataAsOrtValue(network->memory, (void *)input, bytes, shape, dimensions,
                                                            ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &values[0]), message, message_size)
        && ok(api, api->CreateTensorWithDataAsOrtValue(network->memory, output, bytes, shape, dimensions,
                                                       ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &values[1]), message, message_size)
        && ok(api, api->Run(network->session, NULL, (const char *const *)&network->input_name, (const OrtValue *const *)&values[0], 1,
                            (const char *const *)&network->output_name, 1, &values[1]), message, message_size);
    for (int i = 0; i < 2; i++) {
        if (values[i]) api->ReleaseValue(values[i]);
    }
    return done;
}
