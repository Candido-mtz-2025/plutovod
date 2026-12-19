#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include "DLNA.h"
#include "Recovery.h"
#include "MediaControls.h"
#import "CacheProxy.h"

@interface AVSurface : UIView
@end
@implementation AVSurface
+(Class)layerClass{return [AVPlayerLayer class];}
@end

@interface Receiver : UIViewController {
 DLControl control; DLServer *server; UILabel *status,*diagnostic; UIButton *toggle,*exitButton,*fitButton,*engineButton,*bufferButton;
 UIView *video,*panel; UIButton *localPlay,*backTen,*forwardTen; UISlider *scrubber,*volumeBar,*brightnessBar; UILabel *elapsedLabel,*durationLabel; BOOL scrubbing; NSUInteger seekSerial; AVSurface *surface; AVPlayer *player; AVPlayerItem *item; MPMoviePlayerController *movie; NSTimer *timer; NSURL *sourceURL; CacheProxy *proxy;
 BOOL requested,paused,fill,legacy,failed,lastTimeout,reportedFormat; NSUInteger generation;
 NSTimeInterval started,progressAt,controlsAt,gateStarted; int retries,bufferTarget; BOOL gate,seeking,wasPlaying,controlsShown; double lastPos,lastDuration,resumePos; NSString *format; float savedVolume;
}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)value;
-(NSUInteger)generation;
-(void)stopReceiver;
-(void)startAttempt;
-(void)showControls;
-(void)pauseLocal;
-(void)seekLocal:(double)target;
-(void)updateMediaControls;
@end
static void receive(void *p, DLCommand cmd,const char *uri,double v) {
 NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];Receiver *r=(Receiver*)p;NSUInteger tag=[r generation];NSString *u=[NSString stringWithUTF8String:uri];
 dispatch_async(dispatch_get_main_queue(), ^{if(tag==[r generation])[r command:cmd uri:u value:v];});[pool drain];
}
static BOOL wifi(uint32_t *ip,uint32_t *mask) {
 struct ifaddrs *list=0;BOOL found=NO;if(getifaddrs(&list)!=0)return NO;
 for(struct ifaddrs *p=list;p;p=p->ifa_next)if(p->ifa_addr&&p->ifa_netmask&&p->ifa_addr->sa_family==AF_INET&&!strcmp(p->ifa_name,"en0")){
 *ip=((struct sockaddr_in*)p->ifa_addr)->sin_addr.s_addr;*mask=((struct sockaddr_in*)p->ifa_netmask)->sin_addr.s_addr;found=YES;break;}
 freeifaddrs(list);return found;
}
static UIButton *button(NSString *title,id target,SEL selector) {
 UIButton *b=[UIButton buttonWithType:UIButtonTypeRoundedRect];[b setTitle:title forState:UIControlStateNormal];[b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];[b addTarget:target action:selector forControlEvents:UIControlEventTouchUpInside];return b;
}
static UILabel *label(CGRect frame,CGFloat size) {
 UILabel *l=[[[UILabel alloc] initWithFrame:frame] autorelease];l.textAlignment=UITextAlignmentCenter;l.numberOfLines=0;l.font=[UIFont systemFontOfSize:size];l.textColor=[UIColor whiteColor];l.backgroundColor=[UIColor clearColor];return l;
}
static double seconds(CMTime t){double v=CMTimeGetSeconds(t);return isfinite(v)&&v>=0?v:0;}
static NSString *timeLabel(double t){
 if(!isfinite(t)||t<0)t=0;if(t>3600000)t=3600000;int v=(int)t;
 if(v>=3600)return [NSString stringWithFormat:@"%d:%02d:%02d",v/3600,v/60%60,v%60];
 return [NSString stringWithFormat:@"%02d:%02d",v/60,v%60];
}
@implementation Receiver
-(NSUInteger)generation {@synchronized(self){return generation;}}
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o{return YES;}
-(void)loadView {
 bufferTarget=2; UIView *root=[[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];root.backgroundColor=[UIColor colorWithRed:.07 green:.10 blue:.15 alpha:1];self.view=root;
 UILabel *title=label(CGRectMake(20,55,root.bounds.size.width-40,65),36);title.font=[UIFont boldSystemFontOfSize:36];title.text=@"AirView DLNA RX07";title.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:title];
 status=label(CGRectMake(30,125,root.bounds.size.width-60,140),23);status.text=@"Receptor parado • RX07";status.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:status];
 toggle=button(@"Ativar receptor",self,@selector(toggleReceiver));toggle.frame=CGRectMake((root.bounds.size.width-280)/2,280,280,55);toggle.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;[root addSubview:toggle];
 UILabel *tip=label(CGRectMake(40,350,root.bounds.size.width-80,80),18);tip.text=@"No celular, escolha SmartTV (DLNA).\nUse somente sua rede Wi-Fi privada.";tip.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:tip];
 video=[[[UIView alloc] initWithFrame:root.bounds] autorelease];video.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;video.backgroundColor=[UIColor blackColor];video.hidden=YES;[root addSubview:video];
 surface=[[[AVSurface alloc] initWithFrame:video.bounds] autorelease];surface.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[video addSubview:surface];
 exitButton=button(@"Voltar",self,@selector(leaveVideo));exitButton.frame=CGRectMake(12,12,100,42);[video addSubview:exitButton];
 engineButton=button(@"Motor antigo",self,@selector(toggleEngine));engineButton.frame=CGRectMake((root.bounds.size.width-160)/2,12,160,42);engineButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;[video addSubview:engineButton];
 fitButton=button(@"Preencher",self,@selector(toggleFill));fitButton.frame=CGRectMake(root.bounds.size.width-142,12,130,42);fitButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;[video addSubview:fitButton];
 bufferButton=button(@"Buffer 2s",self,@selector(toggleBuffer));bufferButton.frame=CGRectMake(12,65,130,42);[video addSubview:bufferButton];
 UITapGestureRecognizer *tap=[[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapVideo:)] autorelease];tap.cancelsTouchesInView=NO;[video addGestureRecognizer:tap];
 diagnostic=label(CGRectMake(20,video.bounds.size.height-277,video.bounds.size.width-40,110),20);diagnostic.backgroundColor=[UIColor colorWithWhite:0 alpha:.8];diagnostic.autoresizingMask=UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleWidth;[video addSubview:diagnostic];
 panel=[[[UIView alloc] initWithFrame:CGRectMake(0,video.bounds.size.height-159,video.bounds.size.width,159)] autorelease];panel.backgroundColor=[UIColor colorWithWhite:0 alpha:.85];panel.autoresizingMask=UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleWidth;[video addSubview:panel];
 elapsedLabel=label(CGRectMake(10,5,90,34),18);elapsedLabel.text=@"00:00";[panel addSubview:elapsedLabel];
 durationLabel=label(CGRectMake(panel.bounds.size.width-100,5,90,34),18);durationLabel.text=@"--:--";durationLabel.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;[panel addSubview:durationLabel];
 scrubber=[[[UISlider alloc] initWithFrame:CGRectMake(108,5,panel.bounds.size.width-216,34)] autorelease];scrubber.autoresizingMask=UIViewAutoresizingFlexibleWidth;scrubber.minimumValue=0;scrubber.maximumValue=1;scrubber.enabled=NO;scrubber.continuous=YES;
 [scrubber addTarget:self action:@selector(scrubStart) forControlEvents:UIControlEventTouchDown];[scrubber addTarget:self action:@selector(scrubChange) forControlEvents:UIControlEventValueChanged];[scrubber addTarget:self action:@selector(scrubEnd) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside];[scrubber addTarget:self action:@selector(scrubCancel) forControlEvents:UIControlEventTouchCancel];[panel addSubview:scrubber];
 backTen=button(@"-10 s",self,@selector(back10));backTen.frame=CGRectMake(14,55,90,44);[panel addSubview:backTen];
 localPlay=button(@"Pausar",self,@selector(localToggle));localPlay.frame=CGRectMake(115,55,132,44);[panel addSubview:localPlay];
 forwardTen=button(@"+10 s",self,@selector(forward10));forwardTen.frame=CGRectMake(257,55,90,44);[panel addSubview:forwardTen];
 UILabel *volLabel=label(CGRectMake(358,55,84,44),18);volLabel.text=@"Volume";[panel addSubview:volLabel];
 volumeBar=[[[UISlider alloc] initWithFrame:CGRectMake(450,55,panel.bounds.size.width-470,44)] autorelease];volumeBar.autoresizingMask=UIViewAutoresizingFlexibleWidth;volumeBar.minimumValue=0;volumeBar.maximumValue=100;volumeBar.continuous=NO;[volumeBar addTarget:self action:@selector(volumeChanged) forControlEvents:UIControlEventValueChanged];[panel addSubview:volumeBar];
 UILabel *brightLabel=label(CGRectMake(358,104,84,44),18);brightLabel.text=@"Brilho";[panel addSubview:brightLabel];
 brightnessBar=[[[UISlider alloc] initWithFrame:CGRectMake(450,104,panel.bounds.size.width-470,44)] autorelease];brightnessBar.autoresizingMask=UIViewAutoresizingFlexibleWidth;brightnessBar.minimumValue=0;brightnessBar.maximumValue=100;brightnessBar.continuous=YES;brightnessBar.value=(float)([[UIScreen mainScreen] brightness]*100);[brightnessBar addTarget:self action:@selector(brightnessChanged) forControlEvents:UIControlEventValueChanged];[brightnessBar addTarget:self action:@selector(brightnessEnd) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];[panel addSubview:brightnessBar];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(finished:) name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(avFinished:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(memoryPressure:) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
}
-(void)showControls {
 controlsShown=YES;controlsAt=[NSDate timeIntervalSinceReferenceDate];exitButton.hidden=fitButton.hidden=engineButton.hidden=bufferButton.hidden=NO;panel.hidden=NO;[self updateMediaControls];
}
-(void)hideControls {if(scrubbing||volumeBar.tracking||brightnessBar.tracking)return;controlsShown=NO;exitButton.hidden=fitButton.hidden=engineButton.hidden=bufferButton.hidden=YES;panel.hidden=YES;}
-(void)tapVideo:(UITapGestureRecognizer*)tap {
 CGPoint p=[tap locationInView:video];if(controlsShown&&(p.y<120||CGRectContainsPoint(panel.frame,p)))return;
 if(controlsShown&&diagnostic.hidden)[self hideControls];else [self showControls];
}
-(void)updateMediaControls {
 if(!server)return;[localPlay setTitle:requested?@"Pausar":@"Reproduzir" forState:UIControlStateNormal];localPlay.enabled=sourceURL!=nil;
 BOOL canSeek=lastDuration>0&&(player||movie)&&!failed;backTen.enabled=forwardTen.enabled=scrubber.enabled=canSeek;
 if(!scrubbing){scrubber.maximumValue=canSeek?(float)lastDuration:1;scrubber.value=canSeek?(float)fmin(lastPos,lastDuration):0;elapsedLabel.text=timeLabel(lastPos);}
 durationLabel.text=lastDuration>0?timeLabel(lastDuration):@"--:--";
 if(!volumeBar.tracking){DLState state;dl_snapshot(&control,&state);volumeBar.value=state.mute?0:state.volume;}
 if(!brightnessBar.tracking)brightnessBar.value=(float)([[UIScreen mainScreen] brightness]*100);
}
-(void)pauseLocal {
 if(!server||!sourceURL)return;requested=NO;paused=YES;gate=seeking=NO;seekSerial++;[player pause];[movie pause];diagnostic.hidden=YES;
 dl_report(&control,"PAUSED_PLAYBACK","OK",lastPos,lastDuration);[self showControls];
}
-(void)localToggle {if(!server||!sourceURL)return;if(requested)[self pauseLocal];else [self startPlaying];[self showControls];}
-(void)back10 {[self seekLocal:lastPos-10];}
-(void)forward10 {[self seekLocal:lastPos+10];}
-(void)scrubStart {scrubbing=YES;[self showControls];}
-(void)scrubChange {if(scrubbing){elapsedLabel.text=timeLabel(scrubber.value);controlsAt=[NSDate timeIntervalSinceReferenceDate];}}
-(void)scrubEnd {if(!scrubbing)return;double target=scrubber.value;scrubbing=NO;[self seekLocal:target];}
-(void)scrubCancel {scrubbing=NO;[self showControls];}
-(void)volumeChanged {
 if(!server)return;int v=safe_volume(volumeBar.value);pthread_mutex_lock(&control.lock);control.state.volume=v;control.state.mute=v==0;pthread_mutex_unlock(&control.lock);
 [[MPMusicPlayerController applicationMusicPlayer] setVolume:(float)v/100];[self showControls];
}
-(void)brightnessChanged {
 [[UIScreen mainScreen] setBrightness:(CGFloat)safe_volume(brightnessBar.value)/100.0];controlsAt=[NSDate timeIntervalSinceReferenceDate];
}
-(void)brightnessEnd {controlsAt=[NSDate timeIntervalSinceReferenceDate];}
-(void)performSeek:(double)target {
 if(!server||(!player&&!movie)||!isfinite(target)||target<0)return;lastPos=target;resumePos=0;progressAt=[NSDate timeIntervalSinceReferenceDate];
 if(player){seeking=YES;gate=NO;NSUInteger tag=++seekSerial;AVPlayerItem *expected=item;
 [player seekToTime:CMTimeMakeWithSeconds(target,600) completionHandler:^(BOOL ok){dispatch_async(dispatch_get_main_queue(), ^{if(server&&seekSerial==tag&&item==expected){seeking=NO;progressAt=[NSDate timeIntervalSinceReferenceDate];lastPos=seconds(player.currentTime);}});}];}
 else if(movie)movie.currentPlaybackTime=target;
 dl_report(&control,paused?"PAUSED_PLAYBACK":requested?"TRANSITIONING":"STOPPED","OK",lastPos,lastDuration);[self showControls];
}
-(void)seekLocal:(double)target {double p=safe_seek(target,lastDuration);if(p>=0)[self performSeek:p];}
-(void)toggleBuffer {
 bufferTarget=bufferTarget==2?3:bufferTarget==3?5:2;[bufferButton setTitle:[NSString stringWithFormat:@"Buffer %ds",bufferTarget] forState:UIControlStateNormal];[self showControls];
}
-(void)memoryPressure:(NSNotification*)n {
 if(!server)return;[self stopReceiver];status.text=@"Memória baixa: reprodução e cache encerrados. Ative novamente somente após fechar outros apps.";
}
-(void)background:(NSNotification*)n{[self stopReceiver];}
-(void)toggleReceiver {
 if(server){[self stopReceiver];return;}
 uint32_t ip,mask;if(!wifi(&ip,&mask)){status.text=@"Conecte o iPad ao Wi-Fi.";return;}
 NSString *uuid=[[NSUserDefaults standardUserDefaults] stringForKey:@"DLNAUUID"];
 if(!uuid){CFUUIDRef uid=CFUUIDCreate(NULL);NSString *s=(NSString*)CFUUIDCreateString(NULL,uid);uuid=[@"uuid:" stringByAppendingString:s];[s release];CFRelease(uid);[[NSUserDefaults standardUserDefaults] setObject:uuid forKey:@"DLNAUUID"];}
 dl_control_init(&control,receive,self);savedVolume=[[MPMusicPlayerController applicationMusicPlayer] volume];control.state.volume=(int)(savedVolume*100+.5);
 server=dl_server_start(ip,mask,[uuid UTF8String],DL_PORT,&control);
 if(!server){dl_control_destroy(&control);status.text=@"Não foi possível abrir o receptor. Feche os outros receptores.";return;}
 char addr[32];inet_ntop(AF_INET,&ip,addr,sizeof(addr));status.text=[NSString stringWithFormat:@"Disponível: AirView DLNA RX07 - iPad\n%s",addr];
 [toggle setTitle:@"Desativar receptor" forState:UIControlStateNormal];[UIApplication sharedApplication].idleTimerDisabled=YES;
 timer=[NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
-(void)clearProxy {if(proxy){[proxy stop];[proxy release];proxy=nil;}}
-(void)clearEngine {
 seekSerial++;seeking=NO;scrubbing=NO;
 if(movie){MPMoviePlayerController *old=movie;movie=nil;[old stop];[old.view removeFromSuperview];[old release];}
 if(player){[player pause];[(AVPlayerLayer*)surface.layer setPlayer:nil];[player replaceCurrentItemWithPlayerItem:nil];[player release];player=nil;}
 [item release];item=nil;[format release];format=nil;reportedFormat=NO;
}
-(void)stopReceiver {
 if(!server)return;DLServer *old=server;server=NULL;dl_server_stop(old);@synchronized(self){generation++;}
 [timer invalidate];timer=nil;requested=paused=NO;[self clearEngine];[self clearProxy];[sourceURL release];sourceURL=nil;video.hidden=YES;[[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationNone];dl_control_destroy(&control);
 [UIApplication sharedApplication].idleTimerDisabled=NO;[toggle setTitle:@"Ativar receptor" forState:UIControlStateNormal];status.text=@"Receptor parado • RX07";
}
-(void)toggleFill {
 [self showControls];fill=!fill;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;
 [(AVPlayerLayer*)surface.layer setVideoGravity:fill?AVLayerVideoGravityResizeAspectFill:AVLayerVideoGravityResizeAspect];
 [fitButton setTitle:fill?@"Ajustar":@"Preencher" forState:UIControlStateNormal];
}
-(void)loadEngine {
 [self clearEngine];failed=lastTimeout=NO;surface.hidden=legacy;diagnostic.hidden=NO;
 [engineButton setTitle:legacy?@"AVPlayer":@"Motor antigo" forState:UIControlStateNormal];
 if(!sourceURL)return;
 if(!proxy)proxy=[[CacheProxy alloc] initWithURL:sourceURL];
 NSURL *playURL=[proxy localURL];if(!playURL){diagnostic.text=@"Não foi possível iniciar cache local.";return;}
 if(legacy){movie=[[MPMoviePlayerController alloc] initWithContentURL:playURL];movie.shouldAutoplay=NO;movie.controlStyle=MPMovieControlStyleNone;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;movie.view.frame=video.bounds;movie.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[video insertSubview:movie.view aboveSubview:surface];[movie prepareToPlay];}
 else{item=[[AVPlayerItem alloc] initWithURL:playURL];player=[[AVPlayer alloc] initWithPlayerItem:item];AVPlayerLayer *layer=(AVPlayerLayer*)surface.layer;layer.player=player;layer.videoGravity=fill?AVLayerVideoGravityResizeAspectFill:AVLayerVideoGravityResizeAspect;}
 diagnostic.text=[NSString stringWithFormat:@"%@ • preparando vídeo\nAguardando Play",legacy?@"MediaPlayer":@"AVPlayer"];
}
-(void)startAttempt {
 if(!proxy||(!player&&!movie)){video.hidden=NO;diagnostic.hidden=NO;diagnostic.text=@"Falha ao abrir cache local.";dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);return;}
 requested=YES;paused=NO;failed=lastTimeout=NO;started=progressAt=gateStarted=[NSDate timeIntervalSinceReferenceDate];video.hidden=NO;diagnostic.hidden=NO;[self showControls];
 [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationNone];
 gate=!legacy;seeking=NO;wasPlaying=NO;
 diagnostic.text=[NSString stringWithFormat:@"%@ • carregando vídeo (tentativa %d/%d)",legacy?@"MediaPlayer":@"AVPlayer",retries+1,MAX_RETRIES+1];
 if(legacy){if(resumePos>0)movie.currentPlaybackTime=resumePos;[movie play];}
 dl_report(&control,"TRANSITIONING","OK",lastPos,lastDuration);
}
-(void)startPlaying {
 if(!sourceURL)return;
 if(requested&&!failed)return;
 if(failed||(!player&&!movie)){[self loadEngine];resumePos=resume_point(lastPos,lastDuration);}
 retries=0;[self startAttempt];
}
-(void)toggleEngine {
 if(!server||!sourceURL)return;legacy=!legacy;requested=paused=NO;resumePos=resume_point(lastPos,lastDuration);retries=0;[self loadEngine];[self startAttempt];
}
-(void)retryNetwork:(NSString*)reason {
 if(!should_retry(requested,legacy,retries)){[self failure:reason];return;}
 retries++;resumePos=resume_point(lastPos,lastDuration);requested=NO;[self loadEngine];[self startAttempt];
 diagnostic.text=[NSString stringWithFormat:@"%@• reconectando %d/%d\nRetomada: %.0fs",reason,retries,MAX_RETRIES,resumePos];
}
-(double)bufferedAt:(double)position {
 double ahead=0;for(NSValue *v in item.loadedTimeRanges){CMTimeRange r=[v CMTimeRangeValue];double a=seconds(r.start),b=a+seconds(r.duration);if(a<=position+.25&&b>=position)ahead=fmax(ahead,b-position);}return ahead;
}
-(void)leaveVideo {
 if(!server)return;requested=paused=failed=lastTimeout=NO;[self clearEngine];[self clearProxy];video.hidden=YES;lastPos=lastDuration=resumePos=0;[[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationNone];dl_report(&control,"STOPPED","OK",0,0);status.text=@"Disponível: AirView DLNA RX07 - iPad";
}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)v {
 if(!server)return;
 if(c==DL_LOAD){requested=paused=NO;lastPos=lastDuration=resumePos=0;retries=0;[self clearEngine];[self clearProxy];[sourceURL release];sourceURL=[[NSURL URLWithString:uri] retain];legacy=NO;[self loadEngine];if(!sourceURL){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=@"Endereço de vídeo inválido.";return;}video.hidden=YES;status.text=@"Vídeo recebido. Aguardando reprodução.";}
 else if(c==DL_PLAY){if(!sourceURL){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);return;}[self startPlaying];}
 else if(c==DL_PAUSE){[self pauseLocal];}
 else if(c==DL_STOP){if(failed||lastTimeout||(requested&&!diagnostic.hidden)){diagnostic.hidden=NO;if(!failed&&!lastTimeout)diagnostic.text=[NSString stringWithFormat:@"%@ • reprodução interrompida durante carregamento\n%@\nTeste o outro motor.",legacy?@"MediaPlayer":@"AVPlayer",format?format:@"Codec ainda não identificado"];requested=paused=NO;[self clearEngine];[self clearProxy];}else [self leaveVideo];}
 else if(c==DL_SEEK){double p=lastDuration>0?safe_seek(v,lastDuration):v;if(p>=0)[self performSeek:p];}
 else if(c==DL_VOLUME||c==DL_MUTE){DLState s;dl_snapshot(&control,&s);[[MPMusicPlayerController applicationMusicPlayer] setVolume:s.mute?0:(float)s.volume/100];}
}
-(void)failure:(NSString*)message {
 if(failed)return;failed=YES;requested=paused=NO;[self showControls];[player pause];[movie pause];diagnostic.hidden=NO;diagnostic.text=[NSString stringWithFormat:@"%@\n%@\nToque no outro motor para testar.",message,format?format:@"Codec ainda não identificado"];dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=message;[self clearEngine];[self clearProxy];
}
-(void)tick:(NSTimer*)t {
 if(!server)return;if(controlsShown)[self updateMediaControls];if((!player&&!movie)||failed)return;
 NSTimeInterval now=[NSDate timeIntervalSinceReferenceDate];
 double pos=0,dur=0,ahead=0;BOOL playing=NO;
 if(!legacy){
  if(item.status==AVPlayerItemStatusFailed||player.status==AVPlayerStatusFailed){
   NSError *e=item.error?item.error:player.error;NSString *msg=[NSString stringWithFormat:@"AVPlayer: %@ (%ld)",e?e.domain:@"Falha desconhecida",(long)e.code];
   if([e.domain isEqualToString:NSURLErrorDomain]&&recoverable_error(e.code)&&requested){[self retryNetwork:msg];}else [self failure:msg];return;
  }
  pos=seconds(player.currentTime);dur=seconds(item.duration);
  if(item.status==AVPlayerItemStatusReadyToPlay){
   if(!reportedFormat&&pos>.1){reportedFormat=YES;format=[@"MP4 • perfil leve" copy];}
   if(gate&&resumePos>0&&!seeking){
    seeking=YES;double target=resumePos;resumePos=0;AVPlayerItem *expected=item;
    [player seekToTime:CMTimeMakeWithSeconds(target,600) completionHandler:^(BOOL done){if(item==expected&&requested){seeking=NO;gateStarted=[NSDate timeIntervalSinceReferenceDate];progressAt=gateStarted;}}];
   }
   ahead=[self bufferedAt:pos];
   if(gate&&!seeking&&buffer_gate(ahead,bufferTarget,now-gateStarted,dur>pos?dur-pos:0)){
    gate=NO;[player play];progressAt=now;
   }
   playing=!gate&&!seeking&&player.rate>0&&([(AVPlayerLayer*)surface.layer isReadyForDisplay]||pos>.1);
  }
  if(gate&&!seeking&&resumePos<=0&&now-gateStarted>=3&&item.status!=AVPlayerItemStatusReadyToPlay){
   gate=NO;[player play];progressAt=now;
  }
 }else{pos=movie.currentPlaybackTime;dur=movie.duration;playing=movie.playbackState==MPMoviePlaybackStatePlaying;}
 if(!isfinite(pos)||pos<0)pos=0;if(!isfinite(dur)||dur<0)dur=0;
 if(requested){
  if(dur>0)lastDuration=dur;
  if(!seeking&&pos>lastPos+.02){lastPos=pos;progressAt=now;}
  if(playing&&!wasPlaying){wasPlaying=YES;progressAt=now;}
  if(playing&&now-progressAt<3){diagnostic.hidden=YES;lastTimeout=NO;dl_report(&control,"PLAYING","OK",lastPos,lastDuration);if(controlsShown&&now-controlsAt>3)[self hideControls];}
  else {
   diagnostic.hidden=NO;[self showControls];NSTimeInterval stalled=now-progressAt;
   if(stalled>18&&!legacy){[self retryNetwork:@"Sem progresso no vídeo"];return;}
   if(stalled>25){lastTimeout=YES;diagnostic.text=[NSString stringWithFormat:@"%@ • sem reprodução após %.0fs\n%@\nTeste o outro motor.",legacy?@"MediaPlayer":@"AVPlayer",stalled,format?format:@"Codec ainda não identificado"];}
   else diagnostic.text=[NSString stringWithFormat:@"%@ • tentativa %d/%d\n%@\n%@",legacy?@"MediaPlayer":@"AVPlayer",retries+1,MAX_RETRIES+1,[proxy statusLine],format?format:@"Codec ainda não identificado"];
   dl_report(&control,"TRANSITIONING","OK",lastPos,lastDuration);
  }
 }else if(paused){if(!seeking){lastPos=pos;if(dur>0)lastDuration=dur;}dl_report(&control,"PAUSED_PLAYBACK","OK",lastPos,lastDuration);}
}
-(void)finished:(NSNotification*)note {
 if(!server||[note object]!=movie||(!requested&&!paused))return;
 NSInteger reason=[[[note userInfo] objectForKey:MPMoviePlayerPlaybackDidFinishReasonUserInfoKey] integerValue];
 if(reason==MPMovieFinishReasonPlaybackError){[self failure:@"MediaPlayer: erro de reprodução"];return;}[self leaveVideo];
}
-(void)avFinished:(NSNotification*)note{if(server&&[note object]==item&&requested)[self leaveVideo];}
@end

@interface App : UIResponder <UIApplicationDelegate> {UIWindow *window;Receiver *receiver;}
@end
@implementation App
-(BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options {
 for(NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:NSTemporaryDirectory() error:nil])if([name hasPrefix:@"airview-cache-"])[[NSFileManager defaultManager] removeItemAtPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name] error:nil];
 window=[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];receiver=[[Receiver alloc] init];window.rootViewController=receiver;[window makeKeyAndVisible];return YES;
}
-(void)applicationWillTerminate:(UIApplication*)app{[receiver stopReceiver];}
@end
int main(int argc,char **argv){NSAutoreleasePool *pool=[[NSAutoreleasePool alloc]init];int r=UIApplicationMain(argc,argv,nil,NSStringFromClass([App class]));[pool drain];return r;}
