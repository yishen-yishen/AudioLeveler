#ifndef AL_LEVELER_H
#define AL_LEVELER_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct ALDSP ALDSP;
typedef struct { double targetLUFS; uint32_t mode, compression, boostLimit; uint64_t revision; } ALParams;
typedef struct {
    double inputRMS, outputRMS, inputLUFS, outputLUFS;
    double gainDB, reductionDB, inputPeak, outputPeak, compressorDB;
    uint64_t frames, invalid, revision;
} ALMetrics;

ALDSP *al_dsp_create(uint32_t rate, uint32_t capacity);
int al_dsp_publish(ALDSP *, ALParams);
int al_dsp_process(ALDSP *, float *stereo, uint32_t frames);
int al_dsp_read(ALDSP *, ALMetrics *);
void al_dsp_destroy(ALDSP *);

#ifdef __cplusplus
}
#endif
#endif
