#ifndef AL_H
#define AL_H
#include "Leveler.h"
#include <CoreAudio/CoreAudio.h>
#ifdef __cplusplus
extern "C" {
#endif
int al_version(void);
typedef struct ALContext ALContext;
ALContext *al_create(UInt32 skip, bool planarIn, bool planarOut, UInt32 capacity, UInt32 ramp);
bool al_prepare_leveler(ALContext *, UInt32 rate, ALParams params);
int al_update(ALContext *, ALParams);
int al_metrics(ALContext *, ALMetrics *);
void al_gain(ALContext *, float);
UInt64 al_ticks(ALContext *);
UInt64 al_errors(ALContext *);
bool al_release(ALContext *);
AudioDeviceIOProc al_callback(void);
OSStatus al_render(AudioDeviceID, const AudioTimeStamp *, const AudioBufferList *,
                   const AudioTimeStamp *, AudioBufferList *, const AudioTimeStamp *, void *);
#ifdef __cplusplus
}
#endif
#endif
