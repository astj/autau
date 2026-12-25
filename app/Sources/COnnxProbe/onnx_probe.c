#include "onnx_probe.h"
#ifdef __APPLE__
#include <mach/mach.h>
#include <onnxruntime/onnxruntime_c_api.h>
#else
#include <onnxruntime_c_api.h>
#endif
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static const OrtApi *api;

static int failed(OrtStatus *status, const char *what) {
    if (!status) return 0;
    printf("PROBE failed: %s: %s\n", what, api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return 1;
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}

/// What the system holds against an app's limit.
static void print_memory(const char *when) {
#ifdef __APPLE__
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        printf("PROBE memory %s: now %.0f MB, peak %.0f MB\n", when, info.phys_footprint / 1048576.0,
               info.ledger_phys_footprint_peak / 1048576.0);
    }
#else
    (void)when;
#endif
}

static int run(OrtEnv *env, const char *path, int threads, int frames) {
    OrtSessionOptions *options = NULL;
    OrtSession *session = NULL;
    OrtMemoryInfo *memory = NULL;
    OrtValue *input = NULL, *output = NULL;
    int result = 1;
    size_t count = (size_t)2 * 1025 * frames;
    float *x = malloc(count * sizeof(float));
    for (size_t i = 0; i < count; i++) x[i] = (float)sin(i * 0.37) * 0.5f;
    double start = now();
    if (failed(api->CreateSessionOptions(&options), "options")) goto end;
    if (failed(api->SetIntraOpNumThreads(options, threads), "threads")) goto end;
    if (failed(api->DisableCpuMemArena(options), "arena")) goto end;
    if (failed(api->CreateSession(env, path, options, &session), "session")) goto end;
    double loaded = now();
    if (failed(api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory), "memory info")) goto end;
    int64_t shape[] = {1, 2, 1025, frames};
    if (failed(api->CreateTensorWithDataAsOrtValue(memory, x, count * sizeof(float), shape, 4,
                                                   ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input), "input")) goto end;
    const char *inputs[] = {"spec"}, *outputs[] = {"mask"};
    if (failed(api->Run(session, NULL, inputs, (const OrtValue *const *)&input, 1, outputs, 1, &output), "run")) goto end;
    double done = now();
    float *y = NULL;
    if (failed(api->GetTensorMutableData(output, (void **)&y), "output")) goto end;
    double sum = 0;
    for (size_t i = 0; i < count; i++) sum += (double)y[i] * y[i];
    printf("PROBE threads %d, %.1f s of audio: load %.2f s, run %.2f s, output rms %.6f\n", threads, frames * 512 / 44100.0,
           loaded - start, done - loaded, sqrt(sum / count));
    print_memory("after it");
    result = 0;
end:
    if (output) api->ReleaseValue(output);
    if (input) api->ReleaseValue(input);
    if (memory) api->ReleaseMemoryInfo(memory);
    if (session) api->ReleaseSession(session);
    if (options) api->ReleaseSessionOptions(options);
    free(x);
    fflush(stdout);
    return result;
}

int onnx_probe(const char *model_path) {
    api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    printf("PROBE onnxruntime %s\n", OrtGetApiBase()->GetVersionString());
    if (!api) return 1;
    print_memory("before");
    OrtEnv *env = NULL;
    if (failed(api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "probe", &env), "environment")) return 1;
    // 288 frames: 2 s and half a second on both sides. Shortest first, as the peak only goes up.
    static const int runs[][2] = {{1, 288}, {2, 288}, {4, 288}, {2, 480}, {2, 928}};
    int result = 0;
    for (int i = 0; i < 5; i++) result |= run(env, model_path, runs[i][0], runs[i][1]);
    api->ReleaseEnv(env);
    print_memory("at the end");
    printf("PROBE %s\n", result ? "FAILED" : "OK");
    fflush(stdout);
    return result;
}
