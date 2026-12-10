#include "avc_bridge.h"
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
    puts("AVC_BRIDGE_TESTS_OK");
}
