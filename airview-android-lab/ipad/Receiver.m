#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <sys/select.h>
#include <pthread.h>
#include <string.h>
#include "LabLiveVideo.h"

enum { PORT=48970, MAX_PACKET=2*1024*1024, AUDIO_PACKET=3840, RING=12, SLOTS=4 };
typedef struct { pthread_mutex_t lock; unsigned head,count,used[SLOTS],drops; unsigned char data[RING][AUDIO_PACKET]; AudioQueueRef queue; AudioQueueBufferRef buf[SLOTS]; } PCM;
static PCM pcm={.lock=PTHREAD_MUTEX_INITIALIZER};
static void audioDone(void *ctx,AudioQueueRef q,AudioQueueBufferRef b){
    (void)ctx;pthread_mutex_lock(&pcm.lock);if(q==pcm.queue)for(unsigned i=0;i<SLOTS;i++)if(pcm.buf[i]==b)pcm.used[i]=0;pthread_mutex_unlock(&pcm.lock);
}
static void audioStop(void){
    pthread_mutex_lock(&pcm.lock);AudioQueueRef q=pcm.queue;pcm.queue=NULL;pcm.head=pcm.count=0;memset(pcm.used,0,sizeof(pcm.used));memset(pcm.buf,0,sizeof(pcm.buf));pthread_mutex_unlock(&pcm.lock);
    if(q){AudioQueueStop(q,true);AudioQueueDispose(q,true);}
}
static int audioStart(void){
    audioStop();UInt32 category=kAudioSessionCategory_MediaPlayback;AudioSessionInitialize(NULL,NULL,NULL,NULL);AudioSessionSetProperty(kAudioSessionProperty_AudioCategory,sizeof(category),&category);AudioSessionSetActive(true);AudioStreamBasicDescription f={0};f.mSampleRate=48000;f.mFormatID=kAudioFormatLinearPCM;f.mFormatFlags=kLinearPCMFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked;f.mBytesPerPacket=4;f.mFramesPerPacket=1;f.mBytesPerFrame=4;f.mChannelsPerFrame=2;f.mBitsPerChannel=16;
    AudioQueueRef q=NULL;if(AudioQueueNewOutput(&f,audioDone,NULL,NULL,NULL,0,&q))return 0;
    pthread_mutex_lock(&pcm.lock);pcm.queue=q;pthread_mutex_unlock(&pcm.lock);
    for(unsigned i=0;i<SLOTS;i++)if(AudioQueueAllocateBuffer(q,AUDIO_PACKET,&pcm.buf[i])){audioStop();return 0;}
    return 1;
}
static void audioPush(const unsigned char *data){
    pthread_mutex_lock(&pcm.lock);if(pcm.count==RING){pcm.head=(pcm.head+1)%RING;pcm.count--;pcm.drops++;}
    memcpy(pcm.data[(pcm.head+pcm.count)%RING],data,AUDIO_PACKET);pcm.count++;pthread_mutex_unlock(&pcm.lock);
}
static unsigned audioPump(unsigned started){
    if(!pcm.queue)return 0;
    if(!started){pthread_mutex_lock(&pcm.lock);unsigned total=pcm.count;for(unsigned i=0;i<SLOTS;i++)total+=pcm.used[i];pthread_mutex_unlock(&pcm.lock);if(total<3)return 0;}
    for(unsigned i=0;i<SLOTS;i++){
        pthread_mutex_lock(&pcm.lock);
        if(!pcm.used[i]&&pcm.count){
            AudioQueueBufferRef b=pcm.buf[i];memcpy(b->mAudioData,pcm.data[pcm.head],AUDIO_PACKET);b->mAudioDataByteSize=AUDIO_PACKET;
            pcm.head=(pcm.head+1)%RING;pcm.count--;pcm.used[i]=1;pthread_mutex_unlock(&pcm.lock);
            if(AudioQueueEnqueueBuffer(pcm.queue,b,0,NULL)){pthread_mutex_lock(&pcm.lock);pcm.used[i]=0;pthread_mutex_unlock(&pcm.lock);}
        }else pthread_mutex_unlock(&pcm.lock);
    }
    if(!started){pthread_mutex_lock(&pcm.lock);unsigned n=0;for(unsigned i=0;i<SLOTS;i++)n+=pcm.used[i];pthread_mutex_unlock(&pcm.lock);if(n>=3&&!AudioQueueStart(pcm.queue,NULL))started=1;}
    return started;
}
static uint32_t get32(const unsigned char *p){return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static uint64_t get64(const unsigned char *p){return (uint64_t)get32(p)<<32|get32(p+4);}
static int readAll(int fd,void *buf,size_t n){unsigned char *p=buf;while(n){ssize_t k=recv(fd,p,n,0);if(k<0&&errno==EINTR)continue;if(k<=0)return 0;p+=k;n-=k;}return 1;}
static NSString *wifiIP(void){struct ifaddrs *list=NULL;NSString *address=@"Sem Wi-Fi";if(!getifaddrs(&list)){for(struct ifaddrs *it=list;it;it=it->ifa_next)if(it->ifa_addr&&it->ifa_addr->sa_family==AF_INET&&!strcmp(it->ifa_name,"en0")){address=[NSString stringWithUTF8String:inet_ntoa(((struct sockaddr_in*)it->ifa_addr)->sin_addr)];break;}freeifaddrs(list);}return address;}
@interface Controller:UIViewController @end
@implementation Controller
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o{(void)o;return YES;}
@end
@interface Receiver:NSObject<UIApplicationDelegate>{
    UIWindow *window;Controller *controller;UILabel *title,*status,*address,*pair;UIButton *button;
    NSTimer *timer;LabLiveVideo *video;NSObject *videoLock;NSString *code;
    int server,client;BOOL busy,stopping;unsigned started;unsigned rxCount,pcmCount;
}
-(void)toggle:(id)sender;
-(void)stop;
-(void)receive;
-(void)done:(NSString*)message;
-(void)tick:(NSTimer*)timer;
@end
@implementation Receiver
-(UILabel*)label:(NSString*)s size:(CGFloat)size frame:(CGRect)frame{
    UILabel *l=[[[UILabel alloc]initWithFrame:frame]autorelease];l.text=s;l.textColor=[UIColor whiteColor];l.backgroundColor=[UIColor clearColor];l.font=[UIFont systemFontOfSize:size];l.textAlignment=UITextAlignmentCenter;l.numberOfLines=2;l.autoresizingMask=UIViewAutoresizingFlexibleWidth;[controller.view addSubview:l];return l;
}
-(BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)opts{
    (void)opts;app.idleTimerDisabled=YES;server=client=-1;videoLock=[NSObject new];
    window=[[UIWindow alloc]initWithFrame:[UIScreen mainScreen].bounds];controller=[Controller new];controller.view.backgroundColor=[UIColor blackColor];window.rootViewController=controller;
    CGFloat w=controller.view.bounds.size.width;
    title=[self label:@"AirView Android" size:40 frame:CGRectMake(0,55,w,60)];
    status=[self label:@"Receptor parado • TX 01" size:20 frame:CGRectMake(0,126,w,70)];
    address=[self label:@"" size:26 frame:CGRectMake(0,204,w,55)];
    pair=[self label:@"" size:32 frame:CGRectMake(0,265,w,65)];
    button=[UIButton buttonWithType:UIButtonTypeRoundedRect];button.frame=CGRectMake((w-300)/2,345,300,56);button.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;
    [button setTitle:@"Preparar conexão" forState:UIControlStateNormal];[button addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];[controller.view addSubview:button];
    [self label:@"Use apenas na sua rede Wi-Fi privada.\nAbra o AirView TX no Xiaomi." size:16 frame:CGRectMake(10,415,w-20,65)];
    [[NSNotificationCenter defaultCenter]addObserver:self selector:@selector(restartAudio:) name:@"LabRestartAudio" object:nil];
    [[NSNotificationCenter defaultCenter]addObserver:self selector:@selector(sync:) name:@"LabLiveSync" object:nil];
    [window makeKeyAndVisible];return YES;
}
-(void)sync:(NSNotification*)n{@synchronized(videoLock){if(video)lab_live_set_video_delay(video,[[n object]unsignedIntValue]);}}
-(void)restartAudio:(NSNotification*)n{(void)n;if(busy){started=0;audioStart();}}
-(void)toggle:(id)sender{
    (void)sender;if(busy){[self stop];return;}
    NSString *ip=wifiIP();if([ip isEqualToString:@"Sem Wi-Fi"]){status.text=@"Conecte o iPad ao Wi-Fi";return;}
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0){status.text=@"Falha no socket";return;}
    int yes=1;setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof(yes));setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes));
    struct sockaddr_in a={0};a.sin_len=sizeof(a);a.sin_family=AF_INET;a.sin_port=htons(PORT);a.sin_addr.s_addr=inet_addr([ip UTF8String]);
    if(bind(fd,(struct sockaddr*)&a,sizeof(a))||listen(fd,1)){close(fd);status.text=@"Porta indisponível";return;}
    video=lab_live_create();if(!video){close(fd);status.text=@"Decodificador indisponível";return;}
    lab_diag_reset();lab_live_set_presentation_limit(video,30);
    if(!audioStart()){lab_live_destroy(video);video=NULL;close(fd);status.text=@"Falha ao iniciar áudio";return;}
    [code release];code=[[NSString stringWithFormat:@"%06u",arc4random_uniform(1000000)]retain];
    @synchronized(self){server=fd;busy=YES;stopping=NO;rxCount=pcmCount=0;}
    started=0;address.text=[NSString stringWithFormat:@"IP: %@",ip];pair.text=[NSString stringWithFormat:@"Código: %@",code];status.text=@"Aguardando Xiaomi";
    [button setTitle:@"Parar conexão" forState:UIControlStateNormal];
    timer=[[NSTimer scheduledTimerWithTimeInterval:.02 target:self selector:@selector(tick:) userInfo:nil repeats:YES]retain];
    [NSThread detachNewThreadSelector:@selector(receive) toTarget:self withObject:nil];
}
-(void)tick:(NSTimer*)t{(void)t;started=audioPump(started);}
-(void)stop{
    @synchronized(self){if(!busy||stopping)return;stopping=YES;if(client>=0)shutdown(client,SHUT_RDWR);if(server>=0)shutdown(server,SHUT_RDWR);}
    status.text=@"Encerrando...";
}
-(void)receive{
    NSAutoreleasePool *pool=[NSAutoreleasePool new];NSString *result=@"Conexão encerrada";
    int fd=-1,listener=-1;@synchronized(self){listener=server;}
    unsigned attempts=0;
    while(attempts<5){
        @synchronized(self){if(stopping)break;}
        fd_set set;FD_ZERO(&set);FD_SET(listener,&set);struct timeval wait={1,0};int ready=select(listener+1,&set,NULL,NULL,&wait);
        if(ready==0)continue;if(ready<0)break;
        fd=accept(listener,NULL,NULL);if(fd<0)break;
        @synchronized(self){if(stopping){close(fd);fd=-1;break;}client=fd;}
        struct timeval timeout={5,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));int yes=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes));
        unsigned char hello[18]={0};unsigned w=0,h=0;
        int ok=readAll(fd,hello,sizeof(hello))&&!memcmp(hello,"AVX1",4)&&!memcmp(hello+4,[code UTF8String],6);
        if(ok){w=get32(hello+10);h=get32(hello+14);ok=lab_live_size_allowed(w,h);}
        unsigned char response=ok?1:0;send(fd,&response,1,0);
        if(!ok){@synchronized(self){client=-1;close(fd);}fd=-1;attempts++;result=@"Código inválido ou resolução incompatível";continue;}
        @synchronized(self){server=-1;close(listener);}listener=-1;
        @synchronized(videoLock){lab_live_reset(video,w,h);}
        [self performSelectorOnMainThread:@selector(connected:) withObject:nil waitUntilDone:NO];
        unsigned char *packet=malloc(MAX_PACKET);if(!packet){result=@"Memória insuficiente";break;}
        unsigned char hdr[16];while(readAll(fd,hdr,sizeof(hdr))){
            unsigned type=get32(hdr),n=get32(hdr+4);uint64_t pts=get64(hdr+8);
            if(!n||n>MAX_PACKET||(type!=1&&type!=2)||(type==2&&n!=AUDIO_PACKET)||!readAll(fd,packet,n)){result=@"Fluxo inválido ou interrompido";break;}
            if(type==1){@synchronized(videoLock){lab_live_set_pts(video,pts*1000ULL);lab_live_set_input_lag(video,0,0);lab_live_push(video,packet,n);}rxCount++;}
            else{audioPush(packet);pcmCount++;}
        }
        free(packet);break;
    }
    @synchronized(self){if(fd>=0)close(fd);if(listener>=0)close(listener);client=server=-1;}
    [self performSelectorOnMainThread:@selector(done:) withObject:result waitUntilDone:NO];[pool drain];
}
-(void)connected:(id)obj{(void)obj;status.text=@"Xiaomi conectado";pair.text=@"";}
-(void)done:(NSString*)message{
    [timer invalidate];[timer release];timer=nil;audioStop();started=0;
    @synchronized(videoLock){if(video){lab_live_destroy(video);video=NULL;}}
    @synchronized(self){busy=NO;stopping=NO;}status.text=message;pair.text=@"";[button setTitle:@"Preparar conexão" forState:UIControlStateNormal];
}
-(void)applicationWillResignActive:(UIApplication*)a{(void)a;[self stop];}
-(void)applicationWillTerminate:(UIApplication*)a{(void)a;[self stop];}
-(void)applicationDidReceiveMemoryWarning:(UIApplication*)a{(void)a;[self stop];}
@end
int main(int argc,char **argv){NSAutoreleasePool *pool=[NSAutoreleasePool new];int r=UIApplicationMain(argc,argv,nil,@"Receiver");[pool drain];return r;}
