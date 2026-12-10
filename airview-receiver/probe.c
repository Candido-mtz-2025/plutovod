/* Link-only probe. Never bind a socket or advertise a service. */
#include "raop.h"
#include <stdio.h>
#include <string.h>
static void audio(void *ctx,raop_ntp_t *ntp,audio_decode_struct *data) {
    (void)ctx;(void)ntp;(void)data;
}
static void video(void *ctx,raop_ntp_t *ntp,video_decode_struct *data) {
    (void)ctx;(void)ntp;(void)data;
}
int main(void) {
    raop_callbacks_t cb;
    memset(&cb,0,sizeof(cb));
    cb.audio_process=audio;cb.video_process=video;
    raop_t *r=raop_init(&cb);
    if(!r)return 1;
    if(raop_set_plist(r,"width",1280)||raop_set_plist(r,"height",720)||
       raop_set_plist(r,"maxFPS",30)||raop_set_plist(r,"hls",0))return 2;
    /* This executable is only a link proof, not a supported runtime probe.
       Do not run it or install it on a device. */
    puts("RECEIVER_CORE_LINK_PROBE");
    return 0;
}
