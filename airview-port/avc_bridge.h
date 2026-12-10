#ifndef LAB_AVC_BRIDGE_H
#define LAB_AVC_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#define LAB_AVC_MAX_PACKET (2u*1024u*1024u)
#define LAB_AVC_MAX_CONFIG 1024u
typedef struct {
    uint8_t sps[LAB_AVC_MAX_CONFIG], pps[LAB_AVC_MAX_CONFIG];
    size_t sps_len, pps_len;
} lab_avc_config;
typedef struct {
    size_t sample_len;
    unsigned nal_count;
    int has_vcl, keyframe, config_changed;
} lab_avc_packet;
enum { LAB_AVC_OK=0, LAB_AVC_INVALID=-1, LAB_AVC_LIMIT=-2, LAB_AVC_NO_CONFIG=-3 };
/* One complete H264 Annex-B access unit per call; SPS/PPS are cached.
 * Caller owns all buffers and serializes calls. No allocation or networking.
 * Output is length-prefixed AVCC; error leaves config unchanged. */
int lab_avc_convert(lab_avc_config *config,const uint8_t *input,size_t len,
                    uint8_t *output,size_t capacity,lab_avc_packet *packet);
int lab_avc_make_config(const lab_avc_config *config,uint8_t *output,size_t capacity,size_t *length);
int lab_avc_dimensions(const lab_avc_config *config,unsigned *width,unsigned *height);
#endif
