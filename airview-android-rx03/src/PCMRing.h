#ifndef PCM_RING_H
#define PCM_RING_H
#include <pthread.h>
#include "AVXWire.h"
#define PCM_RING_BLOCKS 8u
typedef struct {pthread_mutex_t lock;unsigned head,count,drops,underruns;uint8_t data[PCM_RING_BLOCKS][AVX_PCM_BYTES];} PCMRing;
int pcm_ring_init(PCMRing *r);
void pcm_ring_destroy(PCMRing *r);
void pcm_ring_clear(PCMRing *r);
void pcm_ring_push(PCMRing *r,const uint8_t *block);
int pcm_ring_pop(PCMRing *r,uint8_t *block);
unsigned pcm_ring_count(PCMRing *r);
void pcm_ring_stats(PCMRing *r,unsigned *drops,unsigned *underruns);
#endif
