#include "PCMAudio.h"
#include <string.h>
#include <stdbool.h>
static void fill(void *ctx,AudioQueueRef q,AudioQueueBufferRef b){
    PCMAudio *a=ctx;pcm_ring_pop(&a->ring,b->mAudioData);b->mAudioDataByteSize=AVX_PCM_BYTES;
    /* Do not requeue a buffer after disposal: AudioQueueDispose synchronizes callbacks. */
    AudioQueueEnqueueBuffer(q,b,0,NULL);
}
static void dispose(PCMAudio *a){
    if(a->queue){AudioQueueStop(a->queue,true);AudioQueueDispose(a->queue,true);a->queue=NULL;}
}
int pcm_audio_init(PCMAudio *a){memset(a,0,sizeof(*a));return pcm_ring_init(&a->ring);}
void pcm_audio_pump(PCMAudio *a){
    if(a->queue)return;
    if(a->retryTicks){a->retryTicks--;return;}
    if(pcm_ring_count(&a->ring)<3)return;
    AudioStreamBasicDescription fmt;memset(&fmt,0,sizeof(fmt));fmt.mSampleRate=48000;
    fmt.mFormatID=kAudioFormatLinearPCM;fmt.mFormatFlags=kLinearPCMFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked;
    fmt.mBytesPerPacket=4;fmt.mFramesPerPacket=1;fmt.mBytesPerFrame=4;fmt.mChannelsPerFrame=2;fmt.mBitsPerChannel=16;
    if(AudioQueueNewOutput(&fmt,fill,a,NULL,NULL,0,&a->queue)!=noErr)goto fail;
    for(int i=0;i<3;i++){
        AudioQueueBufferRef b=NULL;
        if(AudioQueueAllocateBuffer(a->queue,AVX_PCM_BYTES,&b)!=noErr)goto fail;
        pcm_ring_pop(&a->ring,b->mAudioData);b->mAudioDataByteSize=AVX_PCM_BYTES;
        if(AudioQueueEnqueueBuffer(a->queue,b,0,NULL)!=noErr)goto fail;
    }
    if(AudioQueueStart(a->queue,NULL)!=noErr)goto fail;
    a->failed=0;return;
fail:
    dispose(a);a->failed=1;a->retryTicks=100; /* 2s at 20ms pump */
}
void pcm_audio_restart(PCMAudio *a){dispose(a);pcm_ring_clear(&a->ring);a->retryTicks=0;a->failed=0;}
void pcm_audio_end(PCMAudio *a){dispose(a);pcm_ring_destroy(&a->ring);}
