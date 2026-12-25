#pragma once
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
int F0FrameCount(int length, int fs, double frame_period, int method);
int F0(const float* samples, int length, int fs, double frame_period, int method, double* f0_out);
struct AnalysisConfig { int fs; int hop_size; int fft_size; float f0_floor; double frame_ms; };
void InitAnalysisConfig(struct AnalysisConfig* config, int fs, int hop_size, int fft_size);
void WorldAnalysisF0In(const struct AnalysisConfig* config, float* samples, int num_samples, double* f0_in, int num_frames, double* sp_env_out, double* ap_out);
int WorldSynthesisSampleCount(int f0_length, double frame_period, int fs);
int WorldSynthesis(double* f0, int f0_length, double* mgc_or_sp, bool is_mgc, int mgc_size, double* bap_or_ap, bool is_bap, int fft_size, double frame_period, int fs, double* y, double* gender, double* tension, double* breathiness, double* voicing);
#ifdef __cplusplus
}
#endif
