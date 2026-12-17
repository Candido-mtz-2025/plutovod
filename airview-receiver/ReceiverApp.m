#import <QuartzCore/QuartzCore.h>
/* Experimental foreground-only receiver; no background service. */
#import <UIKit/UIKit.h>
#include <sys/select.h>
#include <mach/mach.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "raop.h"
#include "LabLiveVideo.h"
#include "LabAudio.h"

@interface LabReceiverController : UIViewController
@end
@implementation LabReceiverController
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { (void)o;return YES; }
@end
@interface Receiver : NSObject <UIApplicationDelegate> {
    UIWindow *window;
    UIViewController *controller;
    UILabel *status;
    UIButton *toggle,*pinToggle,*settingsButton,*autoButton;
    BOOL settingsOpen,autoSync,fullHDTrial;
    unsigned syncBadStreak,syncRepairs,syncGeneration;
    CFTimeInterval lastSyncReset;
    BOOL requirePin,sessionRequirePin;
    UISegmentedControl *videoSync;
    UIButton *profileButtons[3],*advancedSettings,*turboButton;
    unsigned hdFPS;
    NSInteger normalSyncChoice;
    unsigned memoryWarnings;
    NSInteger selectedProfile;
    BOOL advancedOpen;
    unsigned syncWindow,syncSamples;
    NSUInteger lastFrames,lastPresented;
    CFAbsoluteTime lastStats;
    LabDiag lastDiag;
    FILE *diagnosticLog;
    NSTimer *timer;
    NSTimer *audioTimer;
    raop_t *raop;
    dnssd_t *dns;
    LabLiveVideo *video;
    NSObject *videoLock;
    NSObject *statsLock;
    LabVideoStats snapshot;
    unsigned authGeneration;
    BOOL awaitingFrame;
    char keydir[1024];
    BOOL stopping;
}
-(void)stop;
-(void)toggle:(id)sender;
-(void)togglePin:(id)sender;
-(void)toggleSettings:(id)sender;
-(void)toggleAutoSync:(id)sender;
-(void)updateSettings;
-(void)qualityChanged:(id)sender;
-(void)toggleAdvancedSettings:(id)sender;
-(void)toggleTurbo:(id)sender;
-(void)savePreferences;
-(void)restoreSafeProfile;
-(void)loadPreferences;
-(void)changeVideoSync:(id)sender;
-(void)changeLiveFPS:(NSNotification *)n;
-(void)changeLiveSync:(NSNotification *)n;
-(void)tick:(NSTimer *)t;
-(void)audioTick:(NSTimer *)t;
-(void)restartAudio:(NSNotification *)n;
-(void)consume:(video_decode_struct *)data;
-(int)dimensions:(unsigned)w height:(unsigned)h codec:(video_codec_t)codec;
-(void)reset;
-(void)flushVideo;
-(const char *)password:(int *)len;
-(void)displayCode:(const char *)pin;
@end
static void audio_cb(void *ctx,raop_ntp_t *ntp,audio_decode_struct *data) {
    (void)ctx;(void)ntp;
    if(data&&data->data&&data->data_len>0){
        lab_diag_event(LAB_AUDIO_PACKET,data->ct);
        lab_audio_receive_timed(data->ct,data->data,(size_t)data->data_len,data->ntp_time_local);
    }
}
static void audio_format_cb(void *ctx,unsigned char *ct,unsigned short *spf,bool *usingScreen,bool *isMedia,uint64_t *format) {
    (void)ctx;(void)usingScreen;(void)isMedia;(void)format;
    if(ct){lab_diag_event(LAB_AUDIO_FORMAT,*ct);lab_audio_format(*ct,spf?*spf:0);}
}
static void audio_flush_cb(void *ctx){(void)ctx;lab_diag_event(LAB_AUDIO_FLUSH,0);lab_audio_flush();}
static void video_cb(void *ctx,raop_ntp_t *ntp,video_decode_struct *data) {
    (void)ntp;[(Receiver *)ctx consume:data];
}
static int dimensions_cb(void *ctx,video_codec_t codec,unsigned short ws,unsigned short hs,unsigned short xo,unsigned short yo,unsigned short w,unsigned short h) {
    (void)ws;(void)hs;(void)xo;(void)yo;
    return [(Receiver *)ctx dimensions:w height:h codec:codec];
}
static void reset_cb(void *ctx,reset_type_t type) {
    lab_diag_event(LAB_VIDEORESET,(int)type);[(Receiver *)ctx reset];
}
static void flush_cb(void *ctx) { [(Receiver *)ctx flushVideo]; }
static const char *password_cb(void *ctx,int *len) { return [(Receiver *)ctx password:len]; }
static void pin_cb(void *ctx,char *pin) { [(Receiver *)ctx displayCode:pin]; }
/* Report a conservative audible initial level, then honor sender volume. */
static double client_volume_cb(void *ctx) { (void)ctx; return lab_audio_get_volume(); }
static void volume_cb(void *ctx,float db) { (void)ctx;lab_audio_volume(db); }
static void noop_cb(void *ctx) { (void)ctx; }
static void pause_cb(void *ctx){(void)ctx;lab_diag_event(LAB_PAUSE,0);}
static void resume_cb(void *ctx){(void)ctx;lab_diag_event(LAB_RESUME,0);}
static void conn_reset_cb(void *ctx,int reason) { lab_diag_event(LAB_CONNRESET,reason); [(Receiver *)ctx reset]; }
static void feedback_cb(void *ctx){(void)ctx;lab_diag_event(LAB_FEEDBACK,0);}
/* Never persist raw upstream logs: they may contain private session data. */
static void receiver_log(void *ctx,int level,const char *msg) {
    (void)ctx;(void)level;if(!msg)return;
    if(strstr(msg,"LAB_CONTROL_RENEWED_BY_VIDEO"))lab_diag_event(LAB_RENEW,0);
    else if(strstr(msg,"httpd closing dead connection"))lab_diag_event(LAB_TIMEOUT,0);
    else if(strstr(msg,"TEARDOWN request,")){
        int flags=(strstr(msg,"96=1")?1:0)|(strstr(msg,"110=1")?2:0);
        lab_diag_event(LAB_TEARDOWN,flags);
        if(flags&1)lab_audio_format(0,0);
    }
    else if(strstr(msg,"Connection closed on socket"))lab_diag_event(LAB_CLOSED,0);
    else if(strstr(msg,"raop_rtp_mirror exiting TCP thread"))lab_diag_event(LAB_TCPEND,0);
    else if(strstr(msg,"Mirroring initialized successfully"))lab_diag_event(LAB_SETUP_VIDEO,0);
    else if(strstr(msg,"RAOP initialized success"))lab_diag_event(LAB_SETUP_AUDIO,0);
    else if(strstr(msg,"SETUP tries to setup stream of unknown type"))lab_diag_event(LAB_SETUP_UNKNOWN,0);
    else if(strstr(msg,"raop_ntp received timeout")||strstr(msg,"raop_ntp error sending request"))lab_diag_event(LAB_NTP_FAIL,0);
    else if(strstr(msg,"current client NTP offset (secs)"))lab_diag_event(LAB_NTP_UPDATE,0);
    else if(!strcmp(msg,"LAB_AUDIO_UDP"))lab_diag_event(LAB_AUDIO_UDP,0);
    else if(!strcmp(msg,"LAB_AUDIO_SYNC"))lab_diag_event(LAB_AUDIO_SYNC,0);
    else if(!strcmp(msg,"LAB_AUDIO_MARKER"))lab_diag_event(LAB_AUDIO_MARKER,0);
    else if(!strcmp(msg,"LAB_AUDIO_RTP_SKIP"))lab_audio_transport_skip();
    else if(strstr(msg,"raop_rtp initializing sockets failed"))lab_diag_event(LAB_AUDIO_SOCKET_FAIL,0);
}
static void hls_play_disabled(void *ctx,const char *url,float pos) { (void)ctx;(void)url;(void)pos; }
static void hls_float_disabled(void *ctx,float value) { (void)ctx;(void)value; }
static void hls_info_disabled(void *ctx,playback_info_t *info) { (void)ctx;if(info){memset(info,0,sizeof(*info));info->duration=-1.0;} }
static float hls_remove_disabled(void *ctx) { (void)ctx;return 0; }
@implementation Receiver
-(void)loadPreferences {
    NSUserDefaults *d=[NSUserDefaults standardUserDefaults];
    [d registerDefaults:[NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithInteger:0],@"AVProfile",
        [NSNumber numberWithInteger:2],@"AVSync",
        [NSNumber numberWithBool:NO],@"AVTurbo",
        [NSNumber numberWithBool:NO],@"AVPin",
        [NSNumber numberWithBool:NO],@"AVAutoSync",nil]];
    selectedProfile=[d integerForKey:@"AVProfile"];
    if(selectedProfile<0||selectedProfile>2)selectedProfile=0;
    normalSyncChoice=[d integerForKey:@"AVSync"];
    if(normalSyncChoice<0||normalSyncChoice>2)normalSyncChoice=2;
    NSInteger savedFPS=[d integerForKey:@"AVHDFPS"];
    /* RX57: migrate retired modes; retain proven 1600/30 default. */
    hdFPS=lab_hd_normalize((unsigned)savedFPS);
    requirePin=[d boolForKey:@"AVPin"];autoSync=[d boolForKey:@"AVAutoSync"];
    /* If a Full HD session did not stop cleanly, start from the safe profile.
       Do not auto-start the receiver or reattempt a potentially failing mode. */
    if([d boolForKey:@"AVHDActive"]){selectedProfile=0;hdFPS=31;[d setBool:NO forKey:@"AVHDActive"];[self savePreferences];}
}
-(void)savePreferences {
    NSUserDefaults *d=[NSUserDefaults standardUserDefaults];
    [d setInteger:selectedProfile forKey:@"AVProfile"];[d setInteger:normalSyncChoice forKey:@"AVSync"];
    [d setInteger:hdFPS forKey:@"AVHDFPS"];[d setBool:hdFPS>15 forKey:@"AVTurbo"];[d setBool:requirePin forKey:@"AVPin"];[d setBool:autoSync forKey:@"AVAutoSync"];
    [d synchronize];
}
-(void)restoreSafeProfile {
    selectedProfile=0;hdFPS=31;normalSyncChoice=2;videoSync.selectedSegmentIndex=2;
    [self savePreferences];[self updateSettings];
}
-(void)toggleTurbo:(id)sender {
    (void)sender;if(raop||selectedProfile!=2)return;
    hdFPS=lab_hd_next(hdFPS);[self savePreferences];[self updateSettings];
}
-(void)updateSettings {
    BOOL show=settingsOpen,details=show&&advancedOpen;
    LabHDProfile p=lab_hd_profile(hdFPS);
    NSString *label=[NSString stringWithFormat:@"%ux%u / %u FPS - %@",p.width,p.height,p.fps,hdFPS==31?@"Fluidez":hdFPS==33?@"Equilibrado":hdFPS==35?@"Alta qualidade":hdFPS==20?@"Nitidez":@"Experimental"];
    NSArray *titles=[NSArray arrayWithObjects:@"854x480 / 30 FPS - Leve",@"1280x720 / 30 FPS - HD",label,nil];
    for(NSInteger i=0;i<3;i++){
        UIButton *b=profileButtons[i];
        b.hidden=!show;b.enabled=!raop;
        b.backgroundColor=i==selectedProfile?[UIColor colorWithRed:0.15 green:0.34 blue:0.58 alpha:1]:[UIColor colorWithRed:0.13 green:0.17 blue:0.23 alpha:1];
        [b setTitle:[NSString stringWithFormat:@"%@  %@",i==selectedProfile?@"✓":@"○",[titles objectAtIndex:i]] forState:UIControlStateNormal];
    }
    advancedSettings.hidden=!show;
    [advancedSettings setTitle:advancedOpen?@"Ocultar ajustes avancados":@"Ajustes avancados" forState:UIControlStateNormal];
    videoSync.hidden=!details||selectedProfile==2;pinToggle.hidden=!details;autoButton.hidden=!details;
    turboButton.hidden=!details||selectedProfile!=2;
    LabHDProfile next=lab_hd_profile(lab_hd_next(hdFPS));
    [turboButton setTitle:[NSString stringWithFormat:@"Proximo: %ux%u / %u FPS",next.width,next.height,next.fps] forState:UIControlStateNormal];
    [pinToggle setTitle:requirePin?@"Codigo: ligado":@"Codigo: desligado" forState:UIControlStateNormal];
    [settingsButton setTitle:show?@"Fechar":@"Ajustes" forState:UIControlStateNormal];
    videoSync.enabled=selectedProfile!=2;
    [autoButton setTitle:autoSync?@"Auto som: ligado":@"Auto som: desligado" forState:UIControlStateNormal];
}
-(void)toggleSettings:(id)sender { (void)sender;if(raop)return;settingsOpen=!settingsOpen;advancedOpen=NO;[self updateSettings]; }
-(void)toggleAdvancedSettings:(id)sender { (void)sender;if(raop)return;advancedOpen=!advancedOpen;[self updateSettings]; }
-(void)toggleAutoSync:(id)sender { (void)sender;autoSync=!autoSync;syncBadStreak=syncWindow=syncSamples=0;lastSyncReset=CACurrentMediaTime();[self savePreferences];[self updateSettings]; }
-(void)qualityChanged:(id)sender { if(raop)return;NSInteger q=[(UIButton *)sender tag];if(q<0||q>2)return;selectedProfile=q;videoSync.selectedSegmentIndex=q==2?0:normalSyncChoice;[self savePreferences];[self updateSettings]; }
-(void)changeVideoSync:(id)sender {
    (void)sender;
    if(fullHDTrial&&raop){videoSync.selectedSegmentIndex=0;return;}
    NSInteger choice=videoSync.selectedSegmentIndex;
    if(selectedProfile!=2&&choice>=0&&choice<=2){normalSyncChoice=choice;[self savePreferences];}
    @synchronized(videoLock){if(video&&!stopping)lab_live_set_video_delay(video,choice==1?30:choice==2?60:0);}
}
-(void)changeLiveFPS:(NSNotification *)n {
    if(fullHDTrial)return;
    unsigned fps=[(NSNumber *)[n object] unsignedIntValue];
    if(fps!=15&&fps!=18&&fps!=20&&fps!=24&&fps!=30)return;
    @synchronized(videoLock){if(video&&!stopping)lab_live_set_presentation_limit(video,fps);}
}
-(void)changeLiveSync:(NSNotification *)n {
    if(fullHDTrial)return;
    unsigned ms=[(NSNumber *)[n object] unsignedIntValue];
    if(ms!=0&&ms!=30&&ms!=60)return;
    videoSync.selectedSegmentIndex=ms==30?1:ms==60?2:0;
    [self changeVideoSync:videoSync];
}
-(BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    (void)app;(void)opts;
    videoLock=[[NSObject alloc] init];
    statsLock=[[NSObject alloc] init];
    window=[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    controller=[[LabReceiverController alloc] init];
    controller.view.backgroundColor=[UIColor colorWithRed:0.055 green:0.075 blue:0.11 alpha:1];
    status=[[UILabel alloc] initWithFrame:CGRectMake(12,12,window.bounds.size.width-24,65)];
    status.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    status.numberOfLines=3;status.textAlignment=UITextAlignmentCenter;
    status.font=[UIFont systemFontOfSize:16];status.textColor=[UIColor whiteColor];
    status.backgroundColor=[UIColor clearColor];
    status.font=[UIFont boldSystemFontOfSize:21];
    status.text=@"AirView\nPronto para conectar";
    [controller.view addSubview:status];
    toggle=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    toggle.frame=CGRectMake(12,85,window.bounds.size.width-152,44);
    toggle.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [toggle setTitle:@"Iniciar espelhamento" forState:UIControlStateNormal];
    [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventTouchUpInside];
    [controller.view addSubview:toggle];
    settingsButton=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    settingsButton.frame=CGRectMake(window.bounds.size.width-128,85,116,44);settingsButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
    [settingsButton addTarget:self action:@selector(toggleSettings:) forControlEvents:UIControlEventTouchUpInside];[controller.view addSubview:settingsButton];
    pinToggle=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    pinToggle.frame=CGRectMake(12,426,window.bounds.size.width/2-18,44);
    pinToggle.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleRightMargin;
    [self loadPreferences];
    [pinToggle setTitle:@"Codigo: desligado" forState:UIControlStateNormal];
    [pinToggle addTarget:self action:@selector(togglePin:) forControlEvents:UIControlEventTouchUpInside];
    [controller.view addSubview:pinToggle];
    settingsOpen=YES;
    for(NSInteger i=0;i<3;i++){
        UIButton *b=[[UIButton buttonWithType:UIButtonTypeCustom] retain];profileButtons[i]=b;
        b.frame=CGRectMake(12,148+i*56,window.bounds.size.width-24,48);
        b.autoresizingMask=UIViewAutoresizingFlexibleWidth;b.tag=i;
        b.titleLabel.font=[UIFont boldSystemFontOfSize:20];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.layer.cornerRadius=8;b.clipsToBounds=YES;
        [b addTarget:self action:@selector(qualityChanged:) forControlEvents:UIControlEventTouchUpInside];
        [controller.view addSubview:b];
    }
    advancedSettings=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    advancedSettings.frame=CGRectMake(12,320,window.bounds.size.width-24,42);
    advancedSettings.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [advancedSettings addTarget:self action:@selector(toggleAdvancedSettings:) forControlEvents:UIControlEventTouchUpInside];[controller.view addSubview:advancedSettings];
    videoSync=[[UISegmentedControl alloc] initWithItems:[NSArray arrayWithObjects:@"Video 0",@"+30 ms",@"+60 ms",nil]];
    videoSync.frame=CGRectMake(12,374,window.bounds.size.width-24,42);
    videoSync.autoresizingMask=UIViewAutoresizingFlexibleWidth;videoSync.selectedSegmentIndex=selectedProfile==2?0:normalSyncChoice;
    [videoSync addTarget:self action:@selector(changeVideoSync:) forControlEvents:UIControlEventValueChanged];[controller.view addSubview:videoSync];
    autoButton=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    autoButton.frame=CGRectMake(window.bounds.size.width/2+6,426,window.bounds.size.width/2-18,44);
    autoButton.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleLeftMargin;
    [autoButton addTarget:self action:@selector(toggleAutoSync:) forControlEvents:UIControlEventTouchUpInside];[controller.view addSubview:autoButton];
    turboButton=[[UIButton buttonWithType:UIButtonTypeCustom] retain];
    turboButton.frame=CGRectMake(12,374,window.bounds.size.width-24,42);turboButton.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [turboButton addTarget:self action:@selector(toggleTurbo:) forControlEvents:UIControlEventTouchUpInside];[controller.view addSubview:turboButton];
    NSArray *controls=[NSArray arrayWithObjects:toggle,settingsButton,pinToggle,advancedSettings,autoButton,turboButton,nil];
    for(UIButton *b in controls){
        b.backgroundColor=b==toggle?[UIColor colorWithRed:0.12 green:0.38 blue:0.70 alpha:1]:[UIColor colorWithRed:0.16 green:0.22 blue:0.31 alpha:1];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];[b setTitleColor:[UIColor lightGrayColor] forState:UIControlStateDisabled];
        b.titleLabel.font=[UIFont boldSystemFontOfSize:17];b.layer.cornerRadius=8;b.clipsToBounds=YES;
    }
    [self updateSettings];
    window.rootViewController=controller;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(restartAudio:) name:@"LabRestartAudio" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changeLiveFPS:) name:@"LabLiveFPS" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changeLiveSync:) name:@"LabLiveSync" object:nil];
    [window makeKeyAndVisible];
    return YES;
}
-(void)togglePin:(id)sender {
    (void)sender;if(raop)return;
    requirePin=!requirePin;
    [pinToggle setTitle:requirePin?@"Codigo: ligado":@"Codigo: desligado" forState:UIControlStateNormal];
    [self savePreferences];
}
-(const char *)password:(int *)len {
    *len=sessionRequirePin?-1:0;return NULL;
}
-(void)displayCode:(const char *)pin {
    if(!pin || strlen(pin)<4)return;
    for(int i=0;i<4;i++)if(pin[i]<'0'||pin[i]>'9')return;
    char four[5];memcpy(four,pin,4);four[4]=0;
    NSString *code=[[NSString alloc] initWithUTF8String:four];
    unsigned generation;
    @synchronized(videoLock) { generation=authGeneration; }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized(videoLock) {
            if(!stopping && generation==authGeneration) {
                awaitingFrame=YES;
                status.text=[NSString stringWithFormat:@"Codigo AirPlay: %@\nDigite no iPhone. Video H.264 e audio experimental.",code];
            }
        }
    });
    [code release];
}
-(void)consume:(video_decode_struct *)data {
    if(!data||data->is_h265||data->data_len<=0)return;
    double cbStart=CACurrentMediaTime(),lockWait=0,pushSec=0;
    lab_diag_cb_begin(cbStart,data->ntp_time_local);
    lab_diag_event(LAB_RX,0);
    int result=-99;
    uint64_t start=get_local_time();
    int lag=0,valid=0;
    if(data->ntp_time_local){
        double diff=((double)start-(double)data->ntp_time_local)/1000000.0;
        if(diff>-60000&&diff<60000){lag=(int)diff;valid=1;}
    }
    double lockStart=CACurrentMediaTime();
    @synchronized(videoLock) {
        lockWait=CACurrentMediaTime()-lockStart;
        if(video&&!stopping) {
            lab_live_set_pts(video,data->ntp_time_local);
            lab_live_set_input_lag(video,lag,valid);
            double pushStart=CACurrentMediaTime();
            result=lab_live_push(video,data->data,(size_t)data->data_len);
            pushSec=CACurrentMediaTime()-pushStart;
            LabVideoStats st={0};lab_live_stats(video,&st);
            @synchronized(statsLock){snapshot=st;}
        }
    }
    uint64_t end=get_local_time();
    int work=(end>=start&&end-start<60000000000ULL)?(int)((end-start)/1000000ULL):0;
    lab_diag_work(work,lag,valid);
    lab_diag_event(LAB_RETURN,result);
    double cbEnd=CACurrentMediaTime();
    lab_diag_cb_end(cbEnd,cbEnd-cbStart,lockWait,pushSec);
}
-(int)dimensions:(unsigned)w height:(unsigned)h codec:(video_codec_t)codec {
    lab_diag_event(LAB_DIM,0);
    if(codec!=VIDEO_CODEC_H264)return -1;
    @synchronized(videoLock) {
        if(!video||stopping||!lab_live_accepts_size(video,w,h))return -1;
        lab_live_reset(video,w,h);
        LabVideoStats st={0};lab_live_stats(video,&st);
        @synchronized(statsLock){snapshot=st;}
    }
    return 0;
}
-(void)reset {
    @synchronized(videoLock) {
        if(video&&!stopping){
            lab_live_reset(video,0,0);
            LabVideoStats st={0};lab_live_stats(video,&st);
            @synchronized(statsLock){snapshot=st;}
            unsigned generation=++authGeneration;
            dispatch_async(dispatch_get_main_queue(), ^{
                @synchronized(videoLock){
                    if(!stopping && generation==authGeneration){
                        awaitingFrame=YES;
                        status.text=@"AirView 62\nAguardando nova conexao.";
                    }
                }
            });
        }
    }
}
-(void)flushVideo {
    @synchronized(videoLock) {
        if(video&&!stopping) lab_live_flush(video);
    }
}
-(void)toggle:(id)sender {
    (void)sender;
    if(raop){[self stop];return;}
    if([UIApplication sharedApplication].applicationState!=UIApplicationStateActive)return;
    sessionRequirePin=requirePin;pinToggle.enabled=NO;
    fullHDTrial=selectedProfile==2;memoryWarnings=0;
    if(fullHDTrial){NSUserDefaults *d=[NSUserDefaults standardUserDefaults];[d setBool:YES forKey:@"AVHDActive"];[d synchronize];}
    if(fullHDTrial)videoSync.selectedSegmentIndex=0;
    settingsOpen=advancedOpen=NO;[self updateSettings];settingsButton.enabled=NO;
    syncBadStreak=syncRepairs=syncGeneration=syncWindow=syncSamples=0;lastSyncReset=CACurrentMediaTime();
    status.text=@"Preparando receptor...";
    lab_diag_reset();memset(&lastDiag,0,sizeof(lastDiag));
    lab_audio_begin();
    NSInteger syncChoice=videoSync.selectedSegmentIndex;
    lab_audio_set_delay_ms(0);
    diagnosticLog=fopen("/var/mobile/Library/Logs/AirViewLab-diagnostic.txt","w");
    if(diagnosticLog)chmod("/var/mobile/Library/Logs/AirViewLab-diagnostic.txt",0600);
    @synchronized(statsLock){memset(&snapshot,0,sizeof(snapshot));}
    @synchronized(videoLock) { stopping=NO;video=lab_live_create(); }
    if(!video){[self stop];status.text=@"VideoToolbox indisponivel";return;}
    @synchronized(videoLock) { authGeneration++; }
    char hw[6];
    for(int i=0;i<6;i++)hw[i]=(char)(arc4random()&255);
    hw[0]=(hw[0]&0xfc)|0x02;
    char device[18];
    snprintf(device,sizeof(device),"%02X:%02X:%02X:%02X:%02X:%02X",(unsigned char)hw[0],(unsigned char)hw[1],(unsigned char)hw[2],(unsigned char)hw[3],(unsigned char)hw[4],(unsigned char)hw[5]);
    snprintf(keydir,sizeof(keydir),"%s/airview-XXXXXX",[NSTemporaryDirectory() fileSystemRepresentation]);
    if(!mkdtemp(keydir)){keydir[0]=0;[self stop];status.text=@"Falha ao criar pasta de chaves";return;}
    char keyfile[1200];snprintf(keyfile,sizeof(keyfile),"%s/key",keydir);
    int err=0;
    const char *name="AirView 62";
    dns=dnssd_init(name,(int)strlen(name),hw,6,3,&err);
    if(!dns||err){[self stop];status.text=@"Bonjour indisponivel";return;}
    /* Announce only the tested transport features; no HLS, HEVC or protected video. */
    for(int i=0;i<64;i++)dnssd_set_airplay_features(dns,i,0);
    /* Audio transport is required for long-lived mirroring on iOS clients.
       See UxPlay issue #303. AAC-ELD playback is experimental. */
    /* Match upstream audio transport and format capability indicators.
       Keep HLS, HEVC, buffered audio, PTP and other unimplemented modes off. */
    int features[]={7,9,11,12,14,18,19,20,21,22,30};
    for(unsigned i=0;i<sizeof(features)/sizeof(features[0]);i++)dnssd_set_airplay_features(dns,features[i],1);
    raop_callbacks_t cb;memset(&cb,0,sizeof(cb));
    cb.cls=self;cb.audio_process=audio_cb;cb.video_process=video_cb;
    cb.audio_get_format=audio_format_cb;cb.audio_flush=audio_flush_cb;
    cb.video_set_codec_and_size=dimensions_cb;cb.video_reset=reset_cb;cb.video_flush=flush_cb;
    cb.passwd=password_cb;cb.display_pin=pin_cb;
    cb.audio_set_client_volume=client_volume_cb;cb.audio_set_volume=volume_cb;
    cb.conn_feedback=feedback_cb;cb.video_pause=pause_cb;cb.video_resume=resume_cb;
    cb.conn_reset=conn_reset_cb;
    cb.on_video_play=hls_play_disabled;cb.on_video_scrub=hls_float_disabled;
    cb.on_video_rate=hls_float_disabled;cb.on_video_stop=noop_cb;
    cb.on_video_acquire_playback_info=hls_info_disabled;
    cb.on_video_playlist_remove=hls_remove_disabled;
    ntp_global_init();
    raop=raop_init(&cb);
    if(!raop){[self stop];status.text=@"Falha ao inicializar receptor";return;}
    if(raop_init2(raop,0,device,keyfile)){
        /* Upstream init2 failure leaves no valid HTTP daemon. Follow upstream
           failure handling rather than destroying a partially initialized daemon. */
        free(raop);raop=NULL;[self stop];status.text=@"Falha na criptografia/inicializacao";return;
    }
    chmod(keyfile,0600);
    raop_set_log_callback(raop,receiver_log,NULL);
    raop_set_log_level(raop,7);
    int widths[]={854,1280,1920}, heights[]={480,720,1080};
    NSInteger q=selectedProfile;
    if(q<0||q>2)q=0;
    LabHDProfile p=lab_hd_profile(hdFPS);
    const unsigned midMode=(q==2&&lab_hd_is_mid(p.id))?p.id:0;
    widths[2]=(int)p.width;heights[2]=(int)p.height;
    const unsigned fps[]={30,30,p.fps};
    const unsigned advertisedFPS=fps[q];
    lab_live_set_fullhd_trial(video,fullHDTrial);
    lab_live_set_intermediate(video,midMode);
    lab_live_set_presentation_limit(video,fps[q]);
    lab_live_set_video_delay(video,syncChoice==1?30:syncChoice==2?60:0);
    raop_set_plist(raop,"width",widths[q]);raop_set_plist(raop,"height",heights[q]);
    raop_set_plist(raop,"refreshRate",60);raop_set_plist(raop,"maxFPS",advertisedFPS);
    raop_set_plist(raop,"hls",0);
    raop_set_dnssd(raop,dns);
    unsigned short port=0;
    if(raop_start_httpd(raop,&port)<=0||!port){[self stop];status.text=@"Falha ao abrir receptor";return;}
    raop_set_port(raop,port);
    if(dnssd_register_raop(dns,port)||dnssd_register_airplay(dns,port)){
        [self stop];status.text=@"Falha ao anunciar no Bonjour";return;
    }
    audioTimer=[[NSTimer timerWithTimeInterval:0.02 target:self selector:@selector(audioTick:) userInfo:nil repeats:YES] retain];
    [[NSRunLoop mainRunLoop] addTimer:audioTimer forMode:NSRunLoopCommonModes];
    timer=[[NSTimer scheduledTimerWithTimeInterval:0.15 target:self selector:@selector(tick:) userInfo:nil repeats:YES] retain];
    videoSync.enabled=!fullHDTrial;
    awaitingFrame=YES;
    lastFrames=0;lastPresented=0;lastStats=CACurrentMediaTime();
    status.text=sessionRequirePin?@"AirView\nSelecione no iPhone para gerar o codigo.":@"AirView\nAguardando iPhone - rede privada";
    [toggle setTitle:@"Parar espelhamento" forState:UIControlStateNormal];
    [UIApplication sharedApplication].idleTimerDisabled=YES;
}
-(void)restartAudio:(NSNotification *)n { (void)n;if(raop){syncBadStreak=syncWindow=syncSamples=0;lastSyncReset=CACurrentMediaTime();lab_audio_flush();} }
-(void)audioTick:(NSTimer *)t { (void)t;lab_audio_pump(); }
-(void)tick:(NSTimer *)t {
    (void)t;
    if(!dns)return;
    CFTimeInterval now=CACurrentMediaTime();
    if(now-lastStats>=1.0){
        LabVideoStats st={0};
        @synchronized(statsLock) { st=snapshot; }
        double dt=now-lastStats;
        if(st.decoded>lastFrames)awaitingFrame=NO;
        LabDiag d={0};lab_diag_snapshot(&d);
        unsigned rx=d.rx-lastDiag.rx,dec=(d.images+d.skippedCopies)-(lastDiag.images+lastDiag.skippedCopies),shown=d.presented-lastDiag.presented;
        BOOL hdFailed=fullHDTrial&&(d.fullHDBlocked||d.gpuRenderFailures||d.vtFailures);
        LabAudioSyncReading reading={0};BOOL loggedSync=NO;
        const char *stage="idle";
        switch(d.stage){case LAB_CONVERT:stage="convert";break;case LAB_SETUP:stage="setup";break;case LAB_DECODE:stage="decode";break;case LAB_WAIT:stage="wait";break;case LAB_COPY:stage="copy";break;case LAB_RESET:stage="reset";break;case LAB_FLUSH:stage="flush";break;default:break;}
        if(!awaitingFrame && st.width && st.height){
            NSString *label=[NSString stringWithFormat:@"Conectado | %u x %u\nToque na imagem para tela cheia",st.width,st.height];
            if(![status.text isEqualToString:label])status.text=label;
        }
        if(diagnosticLog){
            /* bounded log; no IP, PIN, media or keys. */
            long size=ftell(diagnosticLog);
            if(size>=1048576){
                fclose(diagnosticLog);diagnosticLog=NULL;
                const char *path="/var/mobile/Library/Logs/AirViewLab-diagnostic.txt";
                const char *previous="/var/mobile/Library/Logs/AirViewLab-diagnostic.previous.txt";
                if(rename(path,previous)==0)diagnosticLog=fopen(path,"w");
                if(diagnosticLog)chmod(path,0600);
                size=0;
            }
            if(diagnosticLog && size>=0 && size<1048576){
                fprintf(diagnosticLog,"rx=%u return=%u image=%u screen=%u stage=%s idr=%u nodim=%u reset=%u flush=%u pause=%u resume=%u empty=%u bad=%u dim=%u result=%d sps=%ux%u fb=%u timeout=%u renew=%u teardown=%u close=%u tcpEnd=%u vr=%u/%d cr=%u/%d skipCopy=%u workMs=%d peakMs=%d lagMs=%d lagValid=%d tdA=%u tdV=%u audio=%u aFormat=%u aCodec=%u aFlush=%u setupV=%u setupA=%u setupUnknown=%u ntpFail=%u ntpUpdate=%u attempted=%ux%u spsResult=%d sizeReject=%u spsReject=%u vtFail=%u vtStatus=%d vtCb=%d aUdp=%u aSync=%u aMarker=%u aSockFail=%u",
                    d.rx,d.returned,d.images,d.presented,stage,d.keywait,d.nodims,d.resets,d.flushes,d.pauses,d.resumes,d.empty,d.bad,d.dimensions,d.lastResult,d.spsWidth,d.spsHeight,d.feedback,d.timeouts,d.renewals,d.teardowns,d.closed,d.tcpends,d.videoResets,d.resetType,d.connResets,d.connReason,d.skippedCopies,d.workMs,d.peakWorkMs,d.lagMs,d.lagValid,d.teardownAudio,d.teardownVideo,d.audioPackets,d.audioFormats,d.audioCodec,d.audioFlushes,d.setupVideo,d.setupAudio,d.setupUnknown,d.ntpFail,d.ntpUpdate,d.attemptedWidth,d.attemptedHeight,d.spsResult,d.rejectedSize,d.rejectedSps,d.vtFailures,d.vtStatus,d.vtCallbackStatus,d.audioUdp,d.audioSync,d.audioMarkers,d.audioSocketFail);
                fprintf(diagnosticLog," catchup=%u catchupEntries=%u catchupSkips=%u copyFPS=%u selectedFPS=%u catchupCap=%u catchupEscalations=%u",d.catchup,d.catchupEntries,d.catchupSkips,d.copyFPS,d.selectedFPS,d.catchupCap,d.catchupEscalations);
                unsigned dc=d.decodeSamples-lastDiag.decodeSamples,cc=d.copySamples-lastDiag.copySamples;
                fprintf(diagnosticLog," decodeUs=%u copyUs=%u decodeAvgUs=%u copyAvgUs=%u copyBytes=%u sourceBytes=%u",d.decodeUs,d.copyUs,dc?(unsigned)((d.decodeTotalUs-lastDiag.decodeTotalUs)/dc):0,cc?(unsigned)((d.copyTotalUs-lastDiag.copyTotalUs)/cc):0,d.copyBytes,d.sourceBytes);
                unsigned gc=d.gpuRenderSamples-lastDiag.gpuRenderSamples;
                fprintf(diagnosticLog," gpuActive=%u gpuFrames=%u gpuRenderStatus=%d gpuRenderFailures=%u gpuRenderUs=%u gpuAvgUs=%u",d.gpuActive,d.gpuFrames,d.gpuRenderStatus,d.gpuRenderFailures,d.gpuRenderUs,gc?(unsigned)((d.gpuRenderTotalUs-lastDiag.gpuRenderTotalUs)/gc):0);
                fprintf(diagnosticLog," videoDelay=%u videoHoldMs=%u videoQueue=%u videoOverflow=%u",d.videoDelay,d.videoHoldMs,d.videoQueue,d.videoOverflow);
                fprintf(diagnosticLog," presentDriver=%u presentGapMs=%u presentGapPeakMs=%u presentStutters=%u",d.presentDriver,d.presentGapMs,d.presentGapPeakMs,d.presentStutters);
                fprintf(diagnosticLog," sampleMs=%.0f rxFPS=%.2f screenFPS=%.2f paceEnabled=%u paceActive=%u paceDefers=%u gapShort=%u gapNormal=%u gapLong=%u gapVeryLong=%u",dt*1000.0,rx/dt,shown/dt,d.paceEnabled,d.paceActive,d.paceDefers,d.gapShort-lastDiag.gapShort,d.gapNormal-lastDiag.gapNormal,d.gapLong-lastDiag.gapLong,d.gapVeryLong-lastDiag.gapVeryLong);
                fprintf(diagnosticLog," gpuHoldQueue=%u gpuHoldPeak=%u gpuHoldOverflow=%u gpuHoldMs=%u",d.gpuHoldQueue,d.gpuHoldPeak,d.gpuHoldOverflow,d.gpuHoldMs);
                fprintf(diagnosticLog," fullHDTrial=%u fullHDBlocked=%u autoSync=%u syncBadStreak=%u syncRepairs=%u",d.fullHDTrial,d.fullHDBlocked,autoSync?1:0,syncBadStreak,syncRepairs);
                task_basic_info_data_t mem;mach_msg_type_number_t memCount=TASK_BASIC_INFO_COUNT;
                kern_return_t memStatus=task_info(mach_task_self(),TASK_BASIC_INFO,(task_info_t)&mem,&memCount);
                fprintf(diagnosticLog," pendingReplace=%u budgetSkip=%u residentKB=%lu memoryStatus=%d syncWindowBad=%u syncWindowSamples=%u",d.pendingReplace,d.skippedCopies,memStatus==KERN_SUCCESS?(unsigned long)(mem.resident_size/1024):0,(int)memStatus,syncBadStreak,syncSamples);
                /* Host free/inactive pages are descriptive, not an allocation budget.
                   IOSurface/decoder memory may not appear in task resident size. */
                mach_port_t host=mach_host_self();
                vm_statistics_data_t vm;mach_msg_type_number_t vmCount=HOST_VM_INFO_COUNT;
                vm_size_t pageSize=0;
                kern_return_t vmStatus=host_statistics(host,HOST_VM_INFO,(host_info_t)&vm,&vmCount);
                kern_return_t pageStatus=host_page_size(host,&pageSize);
                mach_port_deallocate(mach_task_self(),host);
                unsigned long freeKB=0,inactiveKB=0;
                if(vmStatus==KERN_SUCCESS&&pageStatus==KERN_SUCCESS){freeKB=(unsigned long)((uint64_t)vm.free_count*pageSize/1024);inactiveKB=(unsigned long)((uint64_t)vm.inactive_count*pageSize/1024);}
                fprintf(diagnosticLog," turboHD=%u sysFreeKB=%lu sysInactiveKB=%lu vmStatus=%d pageStatus=%d memWarnings=%u vtSubmitAvgUs=%u vtWaitAvgUs=%u",fullHDTrial&&hdFPS>15?1:0,freeKB,inactiveKB,(int)vmStatus,(int)pageStatus,memoryWarnings,dc?(unsigned)((d.vtSubmitTotalUs-lastDiag.vtSubmitTotalUs)/dc):0,dc?(unsigned)((d.vtWaitTotalUs-lastDiag.vtWaitTotalUs)/dc):0);
                /* RX49 totals are deltas over this log window; zero samples means unavailable.
                   Callback ingress is after TCP read/decrypt, not a wire-arrival timestamp. */
                unsigned cb=d.cbSamples-lastDiag.cbSamples,cg=d.cbGapSamples-lastDiag.cbGapSamples,ci=d.cbIdleSamples-lastDiag.cbIdleSamples,cp=d.cbPtsSamples-lastDiag.cbPtsSamples,gs=d.gpuStageSamples-lastDiag.gpuStageSamples;
                LabHDProfile logProfile=lab_hd_profile(hdFPS);
                unsigned logW=selectedProfile==0?854u:selectedProfile==1?1280u:logProfile.width;
                unsigned logH=selectedProfile==0?480u:selectedProfile==1?720u:logProfile.height;
                fprintf(diagnosticLog," rxBuild=63 hdRequestedFPS=%u hdAdvertisedFPS=%u midMode=%u requestedWidth=%u requestedHeight=%u pixelFormat=%u cbN=%u cbGapN=%u cbIdleN=%u cbPtsN=%u cbOverlap=%u cbAvgUs=%u cbLockAvgUs=%u cbPushAvgUs=%u cbGapAvgUs=%u cbIdleAvgUs=%u cbPtsAvgUs=%u gpuStageN=%u gpuTextureAvgUs=%u gpuFinishAvgUs=%u gpuPresentAvgUs=%u gpuFlushAvgUs=%u",
                    fullHDTrial?logProfile.fps:0u,fullHDTrial?logProfile.fps:30u,fullHDTrial&&lab_hd_is_mid(logProfile.id)?logProfile.id:0u,logW,logH,d.pixelFormat,cb,cg,ci,cp,d.cbOverlap,cb?(unsigned)((d.cbTotalUs-lastDiag.cbTotalUs)/cb):0,cb?(unsigned)((d.cbLockTotalUs-lastDiag.cbLockTotalUs)/cb):0,cb?(unsigned)((d.cbPushTotalUs-lastDiag.cbPushTotalUs)/cb):0,cg?(unsigned)((d.cbGapTotalUs-lastDiag.cbGapTotalUs)/cg):0,ci?(unsigned)((d.cbIdleTotalUs-lastDiag.cbIdleTotalUs)/ci):0,cp?(unsigned)((d.cbPtsTotalUs-lastDiag.cbPtsTotalUs)/cp):0,gs,gs?(unsigned)((d.gpuTextureTotalUs-lastDiag.gpuTextureTotalUs)/gs):0,gs?(unsigned)((d.gpuFinishTotalUs-lastDiag.gpuFinishTotalUs)/gs):0,gs?(unsigned)((d.gpuPresentTotalUs-lastDiag.gpuPresentTotalUs)/gs):0,gs?(unsigned)((d.gpuFlushTotalUs-lastDiag.gpuFlushTotalUs)/gs):0);
                fprintf(diagnosticLog," profileID=%u paceBypass=%u adaptiveDefers=%u",selectedProfile==2?logProfile.id:(unsigned)selectedProfile,d.paceBypass-lastDiag.paceBypass,d.adaptiveDefers-lastDiag.adaptiveDefers);
                fprintf(diagnosticLog," phaseDefers=%u phaseShown=%u phaseReplaces=%u phaseMisses=%u phaseGuardTrips=%u",
                    d.phaseDefers-lastDiag.phaseDefers,d.phaseShown-lastDiag.phaseShown,d.phaseReplaces-lastDiag.phaseReplaces,d.phaseMisses-lastDiag.phaseMisses,d.phaseGuardTrips);
                reading=lab_audio_sync_log(diagnosticLog,d.presentPts,d.presentTick);loggedSync=YES;
                lab_audio_log(diagnosticLog);
                fflush(diagnosticLog);
            }
        }
        if(!loggedSync)reading=lab_audio_sync_log(NULL,d.presentPts,d.presentTick);
        /* RX58: allow opt-in audio-only repair on advanced 30fps profiles
           with stronger evidence. Invalid clocks, stream changes and video
           recovery reset the window. Never restart video for audio skew. */
        BOOL same=reading.generation==syncGeneration&&d.resets==lastDiag.resets&&d.audioFlushes==lastDiag.audioFlushes;
        BOOL advancedSync=fullHDTrial&&lab_hd_is_mid(hdFPS);
        BOOL stable=same&&reading.valid&&reading.feedValid&&shown/dt>=(advancedSync?24:20)&&d.gpuActive&&!d.catchup&&d.audioPackets>lastDiag.audioPackets&&(d.presentStutters-lastDiag.presentStutters)<=1;
        /* RX62: distinguish timestamp lag at ingress from queued latency.
           A negative A/V reading alone must never restart the audio.
           Require a usable future feed and >=180ms of mapped backlog
           for at least 8 of 12 stable measurements. */
        BOOL bad=stable&&(advancedSync?
            (reading.av<=-150&&reading.feed>=-50&&reading.feed<=400&&reading.feed-reading.av>=180):
            (reading.av<=-150&&reading.feed-reading.av>=300));
        if(!stable){syncWindow=syncSamples=syncBadStreak=0;}
        else{
            syncWindow=((syncWindow<<1)|(bad?1u:0u))&0xfffu;
            if(syncSamples<12)syncSamples++;
            syncBadStreak=0;for(unsigned bit=0;bit<12;bit++)syncBadStreak+=(syncWindow>>bit)&1u;
        }
        syncGeneration=reading.generation;
        if(!syncRepairs&&syncSamples>=12&&bad&&syncBadStreak>=8&&now-lastSyncReset>=30){
            if(advancedSync){
                if(lab_audio_request_skew_repair(reading.generation)){
                    syncRepairs++;syncBadStreak=syncWindow=syncSamples=0;lastSyncReset=now;
                }
            }else if(autoSync&&!fullHDTrial){
                syncRepairs++;syncBadStreak=syncWindow=syncSamples=0;lastSyncReset=now;lab_audio_flush();
            }
        }
        if(hdFailed){[self restoreSafeProfile];[self stop];status.text=@"Full HD interrompido\nPerfil estavel selecionado.";return;}
        lastDiag=d;
        lastFrames=st.decoded;lastPresented=st.presented;lastStats=now;
    }
    for(int service=0;service<=1;service++){
        int fd=dnssd_get_service_fd(dns,service);
        if(fd<0||fd>=FD_SETSIZE)continue;
        fd_set set;FD_ZERO(&set);FD_SET(fd,&set);
        struct timeval timeout={0,0};
        if(select(fd+1,&set,NULL,NULL,&timeout)>0){
            if(dnssd_process_service(dns,service)!=0){[self stop];status.text=@"Erro Bonjour";return;}
        }
    }
}
-(void)stop {
    @synchronized(videoLock) { stopping=YES; }
    [timer invalidate];[timer release];timer=nil;
    [audioTimer invalidate];[audioTimer release];audioTimer=nil;
    if(diagnosticLog){fclose(diagnosticLog);diagnosticLog=NULL;}
    if(dns){dnssd_unregister_airplay(dns);dnssd_unregister_raop(dns);}
    if(raop){raop_destroy(raop);raop=NULL;}
    lab_audio_end();
    if(dns){dnssd_destroy(dns);dns=NULL;}
    @synchronized(videoLock) { if(video){lab_live_destroy(video);video=NULL;} }
    @synchronized(videoLock) { authGeneration++; }
    if(keydir[0]){
        NSString *path=[NSString stringWithUTF8String:keydir];
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];keydir[0]=0;
    }
    [UIApplication sharedApplication].idleTimerDisabled=NO;
    pinToggle.enabled=YES;settingsButton.enabled=YES;
    if(fullHDTrial){NSUserDefaults *d=[NSUserDefaults standardUserDefaults];[d setBool:NO forKey:@"AVHDActive"];[d synchronize];}
    fullHDTrial=NO;settingsOpen=YES;advancedOpen=NO;[self updateSettings];
    status.text=@"Receptor parado";
    [toggle setTitle:@"Iniciar espelhamento" forState:UIControlStateNormal];
}
-(void)applicationDidReceiveMemoryWarning:(UIApplication *)app { (void)app;memoryWarnings++;if(raop&&fullHDTrial){if(diagnosticLog){fprintf(diagnosticLog," memWarnings=%u fullHDMemoryStop=1\n",memoryWarnings);fflush(diagnosticLog);}[self restoreSafeProfile];[self stop];status.text=@"Full HD interrompido: memoria\nPerfil estavel restaurado.";} }
-(void)applicationWillResignActive:(UIApplication *)app { (void)app;[self stop]; }
-(void)applicationWillTerminate:(UIApplication *)app { (void)app;[self stop]; }
@end
int main(int argc,char **argv) {
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    int r=UIApplicationMain(argc,argv,nil,NSStringFromClass([Receiver class]));
    [pool drain];return r;
}
