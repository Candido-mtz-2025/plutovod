#include "avc_bridge.h"
#include "../airview-receiver/LabLiveVideo.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>
int main(void) {
    lab_avc_config c={0}, before;
    lab_avc_packet p;
    uint8_t out[128]; size_t n;
    const uint8_t au[]={0,0,0,1,0x67,0x42,0xc0,0x0a,0x80,0,0,1,0x68,0xce,0x80,0,0,0,1,0x65,0x88,0x80};
    const uint8_t expected[]={0,0,0,3,0x65,0x88,0x80};
    assert(lab_avc_make_config(&c,out,sizeof out,&n)==LAB_AVC_NO_CONFIG);
    assert(!lab_avc_convert(&c,au,sizeof au,out,sizeof out,&p));
    assert(p.config_changed&&p.keyframe&&p.has_vcl&&p.nal_count==1&&p.sample_len==sizeof expected);
    assert(!memcmp(out,expected,sizeof expected));
    assert(!lab_avc_make_config(&c,out,sizeof out,&n)&&n==19&&out[0]==1&&out[1]==0x42&&out[4]==255);
    const uint8_t predicted[]={0,0,1,0x41,0x9a,0x80};
    assert(!lab_avc_convert(&c,predicted,sizeof predicted,out,sizeof out,&p)&&p.has_vcl&&!p.keyframe&&!p.config_changed);
    before=c;
    assert(lab_avc_convert(&c,au,sizeof au,out,2,&p)==LAB_AVC_LIMIT&&!memcmp(&before,&c,sizeof c));
    const uint8_t invalid[]={0,0,1,0x80};
    assert(lab_avc_convert(&c,invalid,sizeof invalid,out,sizeof out,&p)==LAB_AVC_INVALID);
    const uint8_t truncated[]={0,0,1};
    assert(lab_avc_convert(&c,truncated,sizeof truncated,out,sizeof out,&p)==LAB_AVC_INVALID);
    const uint8_t multi[]={0,0,1,0x06,0x80,0,0,0,1,0x41,0x80,0,0,1,0x41,0x81};
    assert(!lab_avc_convert(&c,multi,sizeof multi,out,sizeof out,&p)&&p.nal_count==3&&p.sample_len==18);

    /* Actual libx264 SPS fixtures: cropped portrait, landscape, main and baseline. */
    const uint8_t portrait[]={0x67,0x42,0xc0,0x1e,0xd9,0x01,0x50,0x5b,0xef,0xc0,0x44,0x00,0x00,0x03,0x00,0x04,0x00,0x00,0x03,0x00,0xf0,0x3c,0x58,0xb9,0x20};
    const uint8_t landscape[]={0x67,0x64,0x00,0x1e,0xac,0xd9,0x40,0xb4,0x2b,0xfb,0xc0,0x44,0x00,0x00,0x03,0x00,0x04,0x00,0x00,0x03,0x00,0xf0,0x3c,0x58,0xb6,0x58};
    const uint8_t hd[]={0x67,0x4d,0x40,0x1f,0xec,0xa0,0x28,0x02,0xdd,0x80,0x88,0x00,0x00,0x03,0x00,0x08,0x00,0x00,0x03,0x01,0xe0,0x78,0xc1,0x8c,0xb0};
    const uint8_t sd[]={0x67,0x42,0xc0,0x1e,0xd9,0x00,0xa0,0x3d,0xb0,0x11,0x00,0x00,0x03,0x00,0x01,0x00,0x00,0x03,0x00,0x3c,0x0f,0x16,0x2e,0x48};
    const uint8_t *fixtures[]={portrait,landscape,hd,sd};
    const size_t lengths[]={sizeof portrait,sizeof landscape,sizeof hd,sizeof sd};
    const unsigned widths[]={332,720,1280,640},heights[]={720,332,720,480};
    unsigned w=0,h=0;
    for(unsigned i=0;i<4;i++){
        memset(&c,0,sizeof c);memcpy(c.sps,fixtures[i],lengths[i]);c.sps_len=lengths[i];
        assert(!lab_avc_dimensions(&c,&w,&h)&&w==widths[i]&&h==heights[i]);
        c.sps_len=5;assert(lab_avc_dimensions(&c,&w,&h)!=0);
    }
    memset(&c,0,sizeof c);c.sps_len=LAB_AVC_MAX_CONFIG;memset(c.sps,0xff,sizeof c.sps);c.sps[0]=0x67;
    assert(lab_avc_dimensions(&c,&w,&h)!=0);
    assert(lab_live_size_allowed(332,720));
    assert(lab_live_size_allowed(1280,720));
    assert(lab_live_size_allowed(1282,720));
    assert(lab_live_size_allowed(720,1282));
    assert(lab_live_size_allowed(1296,720));
    assert(lab_live_size_allowed(720,1296));
    assert(lab_live_size_allowed(960,960));
    assert(!lab_live_size_allowed(1297,720));
    assert(!lab_live_size_allowed(1282,721));
    assert(!lab_live_size_allowed(1280,721));
    assert(!lab_live_size_allowed(1920,1080));
    assert(!lab_live_size_allowed(0,720));
    assert(!lab_live_size_allowed((size_t)-1,720));
    puts("VIDEO_SIZE_LIMIT_TESTS_OK");
    puts("SPS_DIMENSIONS_TESTS_OK");
    puts("AVC_BRIDGE_TESTS_OK");
}
