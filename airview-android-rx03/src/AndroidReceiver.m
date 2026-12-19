#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include "AVXServer.h"
#include "LabLiveVideo.h"
#include "LabTheme.h"
#include "PCMAudio.h"
#include "avc_bridge.h"

@interface AndroidController : UIViewController
@end
@implementation AndroidController
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {(void)o;return YES;}
@end
@interface AndroidReceiver : NSObject <UIApplicationDelegate> {
    UIWindow *window; AndroidController *controller;
    UILabel *status,*stats;UIButton *toggle,*resetCode;NSTimer *timer,*audioTimer;
    AVXServer *server;LabLiveVideo *video;PCMAudio audio;BOOL audioReady;
    NSObject *lock; LabVideoStats snapshot;AVXClock videoClock;
    unsigned delay,pendingDelay,consecutiveErrors,videoPackets,audioPackets,lastPresented;
    double lastStats; char pin[7],ipText[INET_ADDRSTRLEN];
}
-(void)toggle:(id)sender;
-(void)resetPairing:(id)sender;
-(void)stop;
-(void)tick:(NSTimer *)timer;
-(void)pump:(NSTimer *)timer;
-(void)restartAudio:(NSNotification *)n;
-(void)changeDelay:(NSNotification *)n;
-(int)begin:(const AVXHello *)h;
-(int)packet:(const AVXPacket *)p data:(const uint8_t *)data;
-(void)end;
@end
static int begin_cb(void *ctx,const AVXHello *h){
    NSAutoreleasePool *p=[[NSAutoreleasePool alloc] init];int r=[(AndroidReceiver *)ctx begin:h];[p drain];return r;
}
static int packet_cb(void *ctx,const AVXPacket *h,const uint8_t *bytes){
    NSAutoreleasePool *p=[[NSAutoreleasePool alloc] init];int r=[(AndroidReceiver *)ctx packet:h data:bytes];[p drain];return r;
}
static void end_cb(void *ctx){
    NSAutoreleasePool *p=[[NSAutoreleasePool alloc] init];[(AndroidReceiver *)ctx end];[p drain];
}
/* en0 is Wi-Fi on the intended iPad. Never bind to 0.0.0.0. */
static int wifi_address(uint32_t *address,uint32_t *mask,char text[INET_ADDRSTRLEN]){
    struct ifaddrs *all=NULL;if(getifaddrs(&all))return 0;
    int ok=0;
    for(struct ifaddrs *a=all;a;a=a->ifa_next){
        if(!a->ifa_addr||!a->ifa_netmask||strcmp(a->ifa_name,"en0")||a->ifa_addr->sa_family!=AF_INET||!(a->ifa_flags&IFF_UP))continue;
        struct sockaddr_in *ip=(struct sockaddr_in *)a->ifa_addr;
        struct sockaddr_in *m=(struct sockaddr_in *)a->ifa_netmask;
        uint32_t host=ntohl(ip->sin_addr.s_addr),netmask=ntohl(m->sin_addr.s_addr);
        if(avx_private_ipv4(host)&&netmask&&inet_ntop(AF_INET,&ip->sin_addr,text,INET_ADDRSTRLEN)){
            *address=host;*mask=netmask;ok=1;break;
        }
    }
    freeifaddrs(all);return ok;
}
static UILabel *label(CGRect frame,CGFloat size,CGFloat shade){
    UILabel *v=[[[UILabel alloc] initWithFrame:frame] autorelease];v.backgroundColor=[UIColor clearColor];
    v.font=[UIFont systemFontOfSize:size];v.textColor=LabGray(shade);v.autoresizingMask=UIViewAutoresizingFlexibleWidth;return v;
}
@implementation AndroidReceiver
-(BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts{
    (void)opts;
    lock=[[NSObject alloc] init];
    window=[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    controller=[[AndroidController alloc] init];
    controller.view.backgroundColor=[UIColor blackColor];window.backgroundColor=[UIColor blackColor];
    [app setStatusBarStyle:UIStatusBarStyleBlackOpaque];
    CGFloat w=MIN(660.0,controller.view.bounds.size.width-48.0);
    UIView *panel=[[[UIView alloc] initWithFrame:CGRectMake((controller.view.bounds.size.width-w)/2,0,w,180)] autorelease];
    panel.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;
    [controller.view addSubview:panel];
    UILabel *title=label(CGRectMake(0,8,w-75,37),29,0.96);title.text=@"AirView Android";title.font=[UIFont boldSystemFontOfSize:29];[panel addSubview:title];
    UILabel *version=label(CGRectMake(w-74,14,74,27),15,0.58);version.textAlignment=UITextAlignmentRight;version.text=@"RX03";[panel addSubview:version];
    status=label(CGRectMake(0,48,w,54),18,0.90);status.numberOfLines=2;
    status.text=@"Conecte ambos à mesma rede Wi-Fi privada.";[panel addSubview:status];
    toggle=[UIButton buttonWithType:UIButtonTypeCustom];toggle.frame=CGRectMake(0,110,w-132,40);
    LabButtonTheme(toggle,YES,18);[toggle setTitle:@"Preparar receptor" forState:UIControlStateNormal];
    [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];[panel addSubview:toggle];
    stats=label(CGRectMake(0,152,w,25),14,0.68);stats.text=@"Abra o AirView TX03 no Xiaomi";[panel addSubview:stats];
    resetCode=[UIButton buttonWithType:UIButtonTypeCustom];resetCode.frame=CGRectMake(w-122,110,122,40);
    LabButtonTheme(resetCode,NO,13);[resetCode setTitle:@"Novo código" forState:UIControlStateNormal];
    [resetCode addTarget:self action:@selector(resetPairing:) forControlEvents:UIControlEventTouchUpInside];[panel addSubview:resetCode];
    window.rootViewController=controller;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(restartAudio:) name:@"LabRestartAudio" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changeDelay:) name:@"LabLiveSync" object:nil];
    [window makeKeyAndVisible];return YES;
}
-(void)resetPairing:(id)sender{
    (void)sender;if(server)[self stop];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"AVXPairingPin"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self toggle:nil];
}
-(void)toggle:(id)sender{
    (void)sender;if(server){[self stop];status.text=@"Receptor parado.";return;}
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    uint32_t address,mask;
    if(!wifi_address(&address,&mask,ipText)){status.text=@"Conecte o iPad a uma rede Wi-Fi privada.";return;}
    lab_diag_reset();video=lab_live_create();
    if(!video){status.text=@"VideoToolbox indisponível neste iPad.";return;}
    lab_live_set_presentation_limit(video,30);lab_live_set_video_delay(video,0);
    audioReady=pcm_audio_init(&audio);
    if(!audioReady){lab_live_destroy(video);video=NULL;status.text=@"Não foi possível preparar a fila de áudio.";return;}
    AudioSessionInitialize(NULL,NULL,NULL,NULL);
    UInt32 category=kAudioSessionCategory_MediaPlayback;AudioSessionSetProperty(kAudioSessionProperty_AudioCategory,sizeof(category),&category);
    AudioSessionSetActive(true);
    NSUserDefaults *prefs=[NSUserDefaults standardUserDefaults];
    NSString *saved=[prefs stringForKey:@"AVXPairingPin"];
    const char *candidate=[saved UTF8String];
    if(candidate&&strlen(candidate)==6&&strspn(candidate,"0123456789")==6)memcpy(pin,candidate,7);
    else{
        snprintf(pin,sizeof(pin),"%06u",(unsigned)arc4random_uniform(1000000));
        [prefs setObject:[NSString stringWithUTF8String:pin] forKey:@"AVXPairingPin"];
        [prefs synchronize];
    }
    @synchronized(lock){memset(&snapshot,0,sizeof(snapshot));delay=pendingDelay=consecutiveErrors=videoPackets=audioPackets=lastPresented=0;memset(&videoClock,0,sizeof(videoClock));}
    AVXCallbacks cb={begin_cb,packet_cb,end_cb};
    server=avx_server_start(address,mask,AVX_PORT,pin,cb,self);
    if(!server){[self stop];status.text=@"Falha ao abrir a porta 48970.";return;}
    status.text=[NSString stringWithFormat:@"IP: %s    Código: %s\nDigite apenas no primeiro pareamento.",ipText,pin];
    stats.text=@"Aguardando conexão por até 2 minutos";
    [toggle setTitle:@"Parar espelhamento" forState:UIControlStateNormal];
    lastStats=CACurrentMediaTime();
    timer=[[NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(tick:) userInfo:nil repeats:YES] retain];
    audioTimer=[[NSTimer timerWithTimeInterval:0.02 target:self selector:@selector(pump:) userInfo:nil repeats:YES] retain];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    [[NSRunLoop mainRunLoop] addTimer:audioTimer forMode:NSRunLoopCommonModes];
    [UIApplication sharedApplication].idleTimerDisabled=YES;
}
-(int)begin:(const AVXHello *)h{
    if(!video||!lab_live_accepts_size(video,h->width,h->height))return 0;
    lab_live_reset(video,h->width,h->height);return 1;
}
-(int)packet:(const AVXPacket *)p data:(const uint8_t *)data{
    if(p->type==AVX_AUDIO){
        pcm_ring_push(&audio.ring,data);
        @synchronized(lock){audioPackets++;}
        return 1;
    }
    unsigned wanted;@synchronized(lock){wanted=pendingDelay;}
    if(wanted!=delay){lab_live_set_video_delay(video,wanted);delay=wanted;}
    uint64_t pts=avx_video_pts(&videoClock,p->pts_us);
    lab_live_set_pts(video,pts);
    /* Different device clocks: do not provide a fake absolute lag estimate. */
    lab_live_set_input_lag(video,0,0);
    lab_diag_event(LAB_RX,0);
    int r=lab_live_push(video,data,p->length);
    lab_diag_event(LAB_RETURN,r);
    LabVideoStats st;lab_live_stats(video,&st);
    @synchronized(lock){snapshot=st;videoPackets++;}
    /* Separate codec config buffers can be incomplete (SPS then PPS).
       Do not disconnect just because no frame was produced yet. */
    if(r&&r!=LAB_AVC_NO_CONFIG){if(++consecutiveErrors>=30)return 0;}
    else consecutiveErrors=0;
    return 1;
}
-(void)end { /* The main-thread tick owns final teardown. */ }
-(void)pump:(NSTimer *)t{(void)t;if(server&&audioReady)pcm_audio_pump(&audio);}
-(void)restartAudio:(NSNotification *)n{(void)n;if(server&&audioReady)pcm_audio_restart(&audio);}
-(void)changeDelay:(NSNotification *)n{
    unsigned v=[(NSNumber *)[n object] unsignedIntValue];if(v==0||v==30||v==60){@synchronized(lock){pendingDelay=v;}}
}
-(void)tick:(NSTimer *)t{
    (void)t;if(!server)return;
    int state=avx_server_state(server);
    if(state>=AVX_ENDED){
        [self stop];
        status.text=state==AVX_REJECTED?@"Muitas tentativas. Prepare o receptor novamente.":state==AVX_ERROR?@"Falha no receptor. Tente novamente.":@"Sessão encerrada. Prepare o receptor novamente.";
        return;
    }
    if(state!=AVX_CONNECTED)return;
    LabVideoStats s;unsigned vp,ap;
    @synchronized(lock){s=snapshot;vp=videoPackets;ap=audioPackets;}
    if(s.width&&s.height)status.text=[NSString stringWithFormat:@"Xiaomi conectado · %u × %u\nToque na imagem para tela cheia.",s.width,s.height];
    else status.text=@"Xiaomi conectado. Aguardando imagem...";
    double now=CACurrentMediaTime();
    if(now-lastStats>=1.0){
        /* Presented frames tracked by the renderer on main thread. */
        LabDiag d;lab_diag_snapshot(&d);
        double fps=(d.presented-lastPresented)/(now-lastStats);lastPresented=d.presented;lastStats=now;
        unsigned drops=0,underruns=0;pcm_ring_stats(&audio.ring,&drops,&underruns);
        stats.text=[NSString stringWithFormat:@"%.1f FPS  |  Vídeo %u  |  Áudio %@  |  PCM descartes %u",fps,vp,audio.failed?@"falha":ap?@"ativo":@"aguardando",drops];
    }
}
-(void)stop{
    [timer invalidate];[timer release];timer=nil;[audioTimer invalidate];[audioTimer release];audioTimer=nil;
    if(server){avx_server_stop(server);server=NULL;} /* joins before decoder/audio destruction */
    if(video){lab_live_destroy(video);video=NULL;}
    if(audioReady){pcm_audio_end(&audio);audioReady=NO;AudioSessionSetActive(false);}
    memset(pin,0,sizeof(pin));[UIApplication sharedApplication].idleTimerDisabled=NO;
    [toggle setTitle:@"Preparar receptor" forState:UIControlStateNormal];stats.text=@"Abra o AirView TX03 no Xiaomi";
}
-(void)applicationWillResignActive:(UIApplication *)app{(void)app;[self stop];status.text=@"Receptor parado. Prepare novamente.";}
-(void)applicationWillTerminate:(UIApplication *)app{(void)app;[self stop];}
-(void)applicationDidReceiveMemoryWarning:(UIApplication *)app{(void)app;[self stop];status.text=@"Memória baixa. Tente o perfil Leve do TX03.";}
@end
int main(int argc,char **argv){
    NSAutoreleasePool *p=[[NSAutoreleasePool alloc] init];int r=UIApplicationMain(argc,argv,nil,NSStringFromClass([AndroidReceiver class]));[p drain];return r;
}
