#include "AVXWire.h"
#include <string.h>
static uint32_t be32(const uint8_t *p){return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];}
int avx_private_ipv4(uint32_t x){return (x>>24)==10||(x>>20)==0xac1||(x>>16)==0xc0a8;}
int avx_hello(const uint8_t *p,size_t n,const char pin[6],AVXHello *out){
    if(!p||!pin||!out||n!=AVX_HELLO_SIZE||memcmp(p,"AVX1",4))return 0;
    unsigned diff=0;
    for(unsigned i=0;i<6;i++){if(p[4+i]<'0'||p[4+i]>'9')return 0;diff|=(unsigned char)pin[i]^p[4+i];}
    if(diff)return 0;
    uint32_t w=be32(p+10),h=be32(p+14);
    if(w<16||h<16||w>1280||h>1280||w%16||h%16||(uint64_t)w*h>1280u*720u)return 0;
    out->width=w;out->height=h;return 1;
}
int avx_header(const uint8_t *p,size_t n,AVXPacket *out){
    if(!p||!out||n!=AVX_HEADER_SIZE)return 0;
    uint32_t type=be32(p),len=be32(p+4);
    if(type==AVX_VIDEO){if(!len||len>AVX_MAX_VIDEO)return 0;}
    else if(type==AVX_AUDIO){if(len!=AVX_PCM_BYTES)return 0;}
    else return 0;
    uint64_t pts=((uint64_t)be32(p+8)<<32)|be32(p+12);
    if(!pts||pts>INT64_MAX)return 0;
    out->type=type;out->length=len;out->pts_us=pts;return 1;
}
uint64_t avx_video_pts(AVXClock *c,uint64_t us){
    if(!c||us<=1)return 0; /* TX02 SPS/PPS config sentinel */
    if(!c->first||us<c->last||us-c->last>10000000ULL)c->first=us;
    c->last=us;
    if(us-c->first>(UINT64_MAX-1000)/1000)return 0;
    return (us-c->first)*1000+1000;
}
