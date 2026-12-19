#ifdef __APPLE__
#define _DARWIN_C_SOURCE
#endif
#define _POSIX_C_SOURCE 200809L
#include "AVXServer.h"
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <pthread.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef __APPLE__
#include <mach/mach_time.h>
#endif
struct AVXServer {
    int listener,client,stopping,state; pthread_t thread;pthread_mutex_t lock;
    uint32_t address,mask; char pin[6];AVXCallbacks cb;void *ctx;
};
static uint64_t millis(void){
#ifdef __APPLE__
    mach_timebase_info_data_t t;mach_timebase_info(&t);
    return (uint64_t)((double)mach_absolute_time()*t.numer/t.denom/1000000.0);
#else
    struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (uint64_t)t.tv_sec*1000+t.tv_nsec/1000000;
#endif
}
static int stopped(AVXServer *s){pthread_mutex_lock(&s->lock);int ret=s->stopping;pthread_mutex_unlock(&s->lock);return ret;}
static void state(AVXServer *s,int v){pthread_mutex_lock(&s->lock);s->state=v;pthread_mutex_unlock(&s->lock);}
int avx_server_state(AVXServer *s){if(!s)return AVX_ERROR;pthread_mutex_lock(&s->lock);int v=s->state;pthread_mutex_unlock(&s->lock);return v;}
static int wait_read(AVXServer *s,int fd){
    if(fd<0||fd>=FD_SETSIZE||stopped(s))return -1;
    fd_set f;FD_ZERO(&f);FD_SET(fd,&f);struct timeval tv={0,200000};
    int r=select(fd+1,&f,NULL,NULL,&tv);return r<0&&errno==EINTR?0:r;
}
static int nonblock(int fd){int fl=fcntl(fd,F_GETFL,0);return fl>=0&&fcntl(fd,F_SETFL,fl|O_NONBLOCK)==0;}
static int read_exact(AVXServer *s,int fd,uint8_t *dst,size_t n,unsigned timeout){
    uint64_t deadline=millis()+timeout;
    while(n&&!stopped(s)&&millis()<deadline){
        int r=wait_read(s,fd);if(r<0)return 0;if(!r)continue;
        ssize_t got=recv(fd,dst,n,0);
        if(got<0&&(errno==EINTR||errno==EAGAIN||errno==EWOULDBLOCK))continue;
        if(got<=0)return 0;
        dst+=got;n-=(size_t)got;
    }
    return n==0;
}
static int reply(int fd,uint8_t byte){
#ifdef MSG_NOSIGNAL
    return send(fd,&byte,1,MSG_NOSIGNAL)==1;
#else
    return send(fd,&byte,1,0)==1;
#endif
}
static void close_client(AVXServer *s){pthread_mutex_lock(&s->lock);if(s->client>=0){close(s->client);s->client=-1;}pthread_mutex_unlock(&s->lock);}
static void *worker(void *arg){
    AVXServer *s=arg;unsigned failures=0;uint64_t expires=millis()+120000;
    while(!stopped(s)&&millis()<expires){
        int r=wait_read(s,s->listener);if(r<0)break;if(!r)continue;
        struct sockaddr_in peer;socklen_t size=sizeof(peer);
        int fd=accept(s->listener,(struct sockaddr*)&peer,&size);
        if(fd<0){if(errno==EINTR||errno==EAGAIN||errno==EWOULDBLOCK)continue;break;}
        pthread_mutex_lock(&s->lock);s->client=fd;pthread_mutex_unlock(&s->lock);
#ifdef SO_NOSIGPIPE
        int one=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
#endif
        uint32_t ip=ntohl(peer.sin_addr.s_addr);
        if(!nonblock(fd)||!avx_private_ipv4(ip)||(ip&s->mask)!=(s->address&s->mask)){
            close_client(s);if(++failures>=5){state(s,AVX_REJECTED);return NULL;}continue;
        }
        uint8_t hello[AVX_HELLO_SIZE];AVXHello h;
        if(!read_exact(s,fd,hello,sizeof(hello),5000)||!avx_hello(hello,sizeof(hello),s->pin,&h)){
            if(!stopped(s))reply(fd,0);
            close_client(s);if(++failures>=5){state(s,AVX_REJECTED);return NULL;}continue;
        }
        uint8_t *payload=malloc(AVX_MAX_VIDEO);
        if(!payload){reply(fd,0);close_client(s);state(s,AVX_ERROR);return NULL;}
        if(!s->cb.begin(s->ctx,&h)){free(payload);reply(fd,0);close_client(s);state(s,AVX_ERROR);return NULL;}
        if(reply(fd,1)){
            state(s,AVX_CONNECTED);
            while(!stopped(s)){
                uint8_t header[AVX_HEADER_SIZE];AVXPacket p;
                if(!read_exact(s,fd,header,sizeof(header),15000)||!avx_header(header,sizeof(header),&p))break;
                if(!read_exact(s,fd,payload,p.length,5000)||!s->cb.packet(s->ctx,&p,payload))break;
            }
        }
        free(payload);s->cb.end(s->ctx);close_client(s);state(s,AVX_ENDED);return NULL;
    }
    state(s,AVX_ENDED);return NULL;
}
AVXServer *avx_server_start(uint32_t ip,uint32_t mask,uint16_t port,const char pin[6],AVXCallbacks cb,void *ctx){
    if(!avx_private_ipv4(ip)||!mask||!port||!pin||!cb.begin||!cb.packet||!cb.end)return NULL;
    for(int i=0;i<6;i++)if(pin[i]<'0'||pin[i]>'9')return NULL;
    AVXServer *s=calloc(1,sizeof(*s));if(!s)return NULL;
    s->listener=s->client=-1;s->address=ip;s->mask=mask;s->cb=cb;s->ctx=ctx;memcpy(s->pin,pin,6);
    if(pthread_mutex_init(&s->lock,NULL)){free(s);return NULL;}
    s->listener=socket(AF_INET,SOCK_STREAM,0);
    if(s->listener<0||!nonblock(s->listener))goto error;
    int one=1;setsockopt(s->listener,SOL_SOCKET,SO_REUSEADDR,&one,sizeof(one));
    struct sockaddr_in a;memset(&a,0,sizeof(a));a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=htonl(ip);
#ifdef __APPLE__
    a.sin_len=sizeof(a);
#endif
    if(bind(s->listener,(struct sockaddr*)&a,sizeof(a))||listen(s->listener,2)||pthread_create(&s->thread,NULL,worker,s))goto error;
    return s;
error:
    if(s->listener>=0)close(s->listener);
    pthread_mutex_destroy(&s->lock);free(s);return NULL;
}
void avx_server_stop(AVXServer *s){
    if(!s)return;
    pthread_mutex_lock(&s->lock);s->stopping=1;
    if(s->client>=0)shutdown(s->client,SHUT_RDWR);
    pthread_mutex_unlock(&s->lock);
    pthread_join(s->thread,NULL);close(s->listener);
    memset(s->pin,0,sizeof(s->pin));pthread_mutex_destroy(&s->lock);free(s);
}
