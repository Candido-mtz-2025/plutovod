#define _POSIX_C_SOURCE 200809L
#include "AVXServer.h"
#include <assert.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
#include <time.h>
/* GNU linker wrapping is used ONLY for this test to allow isolated loopback.
 * Production still rejects loopback/public addresses and binds the Wi-Fi interface. */
int __real_avx_private_ipv4(uint32_t);
int __wrap_avx_private_ipv4(uint32_t ip){return ip==0x7f000001||__real_avx_private_ipv4(ip);}
typedef struct {int begun,ended,video,audio;} Stats;
static int begin(void *c,const AVXHello *h){Stats *s=c;assert(h->width==832&&h->height==384);s->begun++;return 1;}
static int packet(void *c,const AVXPacket *p,const uint8_t *b){
    Stats *s=c;
    if(p->type==AVX_VIDEO){assert(p->length==6&&p->pts_us==123456&&b[3]==1&&b[4]==0x65);s->video++;}
    else {assert(p->length==3840&&p->pts_us==123400&&b[0]==0x45&&b[3839]==0x45);s->audio++;}
    return 1;
}
static void end(void *c){((Stats*)c)->ended++;}
static void be32(uint8_t *b,uint32_t x){b[0]=x>>24;b[1]=x>>16;b[2]=x>>8;b[3]=x;}
static int connect_port(uint16_t port){
    int fd=socket(AF_INET,SOCK_STREAM,0);assert(fd>=0);
    struct sockaddr_in a={0};a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=htonl(0x7f000001);
    assert(connect(fd,(struct sockaddr*)&a,sizeof(a))==0);
    return fd;
}
static uint16_t choose_port(void){
    int fd=socket(AF_INET,SOCK_STREAM,0);assert(fd>=0);struct sockaddr_in a={0};a.sin_family=AF_INET;a.sin_addr.s_addr=htonl(0x7f000001);
    assert(bind(fd,(struct sockaddr*)&a,sizeof(a))==0);socklen_t n=sizeof(a);assert(getsockname(fd,(struct sockaddr*)&a,&n)==0);close(fd);return ntohs(a.sin_port);
}
static void sendall(int fd,const uint8_t *p,size_t n){while(n){ssize_t sent=send(fd,p,n,0);assert(sent>0);p+=sent;n-=sent;}}
static void hello(int fd,const char *pin,uint8_t expected){
    uint8_t h[18]="AVX1";memcpy(h+4,pin,6);be32(h+10,832);be32(h+14,384);
    for(unsigned i=0;i<sizeof(h);i++){sendall(fd,h+i,1);}
    uint8_t r=255;assert(recv(fd,&r,1,0)==1&&r==expected);
}
static void send_packet(int fd,uint32_t type,uint32_t len,uint32_t ts,const uint8_t *data){
    uint8_t h[16]={0};be32(h,type);be32(h+4,len);be32(h+12,ts);
    sendall(fd,h,5);sendall(fd,h+5,11);
    if(data)sendall(fd,data,len);
}
static void wait_state(AVXServer *s,int expected){
    struct timespec t={0,10000000};
    for(int i=0;i<200&&avx_server_state(s)!=expected;i++)nanosleep(&t,NULL);
    assert(avx_server_state(s)==expected);
}
int main(void){
    Stats s={0};AVXCallbacks cb={begin,packet,end};
    uint16_t port=choose_port();AVXServer *server=avx_server_start(0x7f000001,0xff000000,port,"123456",cb,&s);assert(server);
    int fd=connect_port(port);hello(fd,"234567",0);close(fd);
    fd=connect_port(port);hello(fd,"123456",1);
    uint8_t avc[6]={0,0,0,1,0x65,0x80},pcm[3840];memset(pcm,0x45,sizeof(pcm));
    send_packet(fd,1,6,123456,avc);send_packet(fd,2,3840,123400,pcm);
    send_packet(fd,1,AVX_MAX_VIDEO+1,123457,NULL); /* reject before allocation/read */
    wait_state(server,AVX_ENDED);close(fd);avx_server_stop(server);
    assert(s.begun==1&&s.ended==1&&s.video==1&&s.audio==1);
    port=choose_port();server=avx_server_start(0x7f000001,0xff000000,port,"123456",cb,&s);assert(server);
    fd=connect_port(port);sendall(fd,(const uint8_t*)"AV",2);avx_server_stop(server);close(fd); /* stop incomplete handshake */
    port=choose_port();server=avx_server_start(0x7f000001,0xff000000,port,"123456",cb,&s);assert(server);
    for(int i=0;i<5;i++){fd=connect_port(port);hello(fd,"000000",0);close(fd);}
    wait_state(server,AVX_REJECTED);avx_server_stop(server);assert(s.begun==1);
    puts("AVX TCP integration: fragmented handshake/header, PIN rejection, media, limit, cancel: PASS");
}
