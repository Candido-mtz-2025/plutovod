#ifndef PCM_AUDIO_H
#define PCM_AUDIO_H
#include "PCMRing.h"
#include <AudioToolbox/AudioToolbox.h>
typedef struct {PCMRing ring;AudioQueueRef queue;int failed;unsigned retryTicks;} PCMAudio;
/* init/stop/pump called only main thread. Network only calls ring_push.
 * AudioQueue callback only reads the ring. Stop server before dispose. */
int pcm_audio_init(PCMAudio *a);
void pcm_audio_pump(PCMAudio *a);
void pcm_audio_restart(PCMAudio *a);
void pcm_audio_end(PCMAudio *a);
#endif
