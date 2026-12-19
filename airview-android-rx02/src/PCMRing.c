#include "PCMRing.h"
#include <string.h>
int pcm_ring_init(PCMRing *r){memset(r,0,sizeof(*r));return pthread_mutex_init(&r->lock,NULL)==0;}
void pcm_ring_destroy(PCMRing *r){pthread_mutex_destroy(&r->lock);}
void pcm_ring_clear(PCMRing *r){pthread_mutex_lock(&r->lock);r->head=r->count=0;pthread_mutex_unlock(&r->lock);}
void pcm_ring_push(PCMRing *r,const uint8_t *b){
    pthread_mutex_lock(&r->lock);
    if(r->count==PCM_RING_BLOCKS){r->head=(r->head+1)%PCM_RING_BLOCKS;r->count--;r->drops++;}
    memcpy(r->data[(r->head+r->count)%PCM_RING_BLOCKS],b,AVX_PCM_BYTES);r->count++;
    pthread_mutex_unlock(&r->lock);
}
int pcm_ring_pop(PCMRing *r,uint8_t *b){
    pthread_mutex_lock(&r->lock);int ok=r->count>0;
    if(ok){memcpy(b,r->data[r->head],AVX_PCM_BYTES);r->head=(r->head+1)%PCM_RING_BLOCKS;r->count--;}
    else{memset(b,0,AVX_PCM_BYTES);r->underruns++;}
    pthread_mutex_unlock(&r->lock);return ok;
}
unsigned pcm_ring_count(PCMRing *r){pthread_mutex_lock(&r->lock);unsigned v=r->count;pthread_mutex_unlock(&r->lock);return v;}
void pcm_ring_stats(PCMRing *r,unsigned *d,unsigned *u){pthread_mutex_lock(&r->lock);*d=r->drops;*u=r->underruns;pthread_mutex_unlock(&r->lock);}
