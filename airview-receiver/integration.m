/* Compile/link integration only. No socket, advertisement or device install. */
#import <Foundation/Foundation.h>
#include "raop.h"
#include "LabLiveVideo.h"
#include <string.h>
static void audio(void *ctx,raop_ntp_t *ntp,audio_decode_struct *data){
    (void)ctx;(void)ntp;(void)data;
}
static void video(void *ctx,raop_ntp_t *ntp,video_decode_struct *data){
    (void)ntp;
    if(data && !data->is_h265 && data->data_len>0)
        lab_live_push(ctx,data->data,(size_t)data->data_len);
}
static int dimensions(void *ctx,video_codec_t codec,unsigned short ws,unsigned short hs,unsigned short xo,unsigned short yo,unsigned short w,unsigned short h){
    (void)ws;(void)hs;(void)xo;(void)yo;
    if(codec!=VIDEO_CODEC_H264||!w||!h||w>1280||h>1280||(unsigned)w*h>1280*720)return -1;
    lab_live_reset(ctx,w,h);return 0;
}
int main(void){
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    LabLiveVideo *v=lab_live_create();
    if(!v){[pool drain];return 1;}
    raop_callbacks_t cb;memset(&cb,0,sizeof(cb));
    cb.cls=v;cb.video_process=video;cb.audio_process=audio;
    cb.video_set_codec_and_size=dimensions;
    raop_t *r=raop_init(&cb);
    int result=r?0:2;
    /* Link proof only: no server init, no listener, no advertisement. */
    lab_live_destroy(v);[pool drain];return result;
}
