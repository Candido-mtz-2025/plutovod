#include "AVXWire.h"
#include "PCMRing.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static void be32(uint8_t *p,uint32_t x){p[0]=x>>24;p[1]=x>>16;p[2]=x>>8;p[3]=x;}
int main(void){
    assert(avx_private_ipv4(0xc0a80101));assert(avx_private_ipv4(0xac100001));assert(avx_private_ipv4(0xac1fffff));assert(avx_private_ipv4(0x0a000001));
    assert(!avx_private_ipv4(0xac200001)&&!avx_private_ipv4(0x7f000001)&&!avx_private_ipv4(0x08080808));
    uint8_t h[18]="AVX1123456";AVXHello out;be32(h+10,1280);be32(h+14,576);
    assert(avx_hello(h,sizeof(h),"123456",&out)&&out.width==1280&&out.height==576);
    assert(!avx_hello(h,17,"123456",&out)&&!avx_hello(h,18,"123457",&out));
    h[0]='X';assert(!avx_hello(h,18,"123456",&out));h[0]='A';
    be32(h+10,720);be32(h+14,1280);assert(avx_hello(h,18,"123456",&out));
    be32(h+10,1920);assert(!avx_hello(h,18,"123456",&out));
    be32(h+10,721);assert(!avx_hello(h,18,"123456",&out));
    be32(h+10,1280);assert(!avx_hello(h,18,"123456",&out));
    uint8_t b[16]={0};AVXPacket p;be32(b,1);be32(b+4,15);be32(b+12,1);
    assert(avx_header(b,16,&p)&&p.type==1&&p.length==15&&p.pts_us==1);
    be32(b+4,AVX_MAX_VIDEO+1);assert(!avx_header(b,16,&p));
    be32(b+4,0);assert(!avx_header(b,16,&p));
    be32(b,3);be32(b+4,AVX_PCM_BYTES);assert(!avx_header(b,16,&p));
    be32(b,2);assert(avx_header(b,16,&p)&&p.length==3840);
    be32(b+4,3839);assert(!avx_header(b,16,&p));
    be32(b+4,3840);be32(b+8,0xffffffff);assert(!avx_header(b,16,&p));
    AVXClock c={0};assert(!avx_video_pts(&c,1));assert(avx_video_pts(&c,812345)==1000);
    assert(avx_video_pts(&c,845678)==33334000);
    assert(avx_video_pts(&c,100)==1000);assert(!avx_video_pts(&c,1));
    PCMRing ring;assert(pcm_ring_init(&ring));uint8_t x[3840],y[3840];
    for(unsigned i=0;i<12;i++){memset(x,i,sizeof(x));pcm_ring_push(&ring,x);}
    assert(pcm_ring_count(&ring)==8);
    for(unsigned i=4;i<12;i++){assert(pcm_ring_pop(&ring,y));for(unsigned j=0;j<sizeof(y);j++)assert(y[j]==i);}
    assert(!pcm_ring_pop(&ring,y));for(unsigned j=0;j<sizeof(y);j++)assert(!y[j]);
    unsigned d,u;pcm_ring_stats(&ring,&d,&u);assert(d==4&&u==1);
    pcm_ring_push(&ring,x);pcm_ring_clear(&ring);assert(!pcm_ring_count(&ring));
    pcm_ring_destroy(&ring);
    puts("AVX framing, dimensions, PIN, timestamp and PCM queue: PASS");return 0;
}
