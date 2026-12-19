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

@interface AVSurface : UIView
@end
@implementation AVSurface
+(Class)layerClass{return [AVPlayerLayer class];}
@end

@interface Receiver : UIViewController {
 DLControl control; DLServer *server; UILabel *status,*diagnostic; UIButton *toggle,*exitButton,*fitButton,*engineButton;
 UIView *video; AVSurface *surface; AVPlayer *player; AVPlayerItem *item; MPMoviePlayerController *movie; NSTimer *timer; NSURL *sourceURL;
 BOOL requested,paused,fill,legacy,failed,lastTimeout,reportedFormat; NSUInteger generation;
 NSTimeInterval started; NSString *format; float savedVolume;
}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)value;
-(NSUInteger)generation;
-(void)stopReceiver;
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
static NSString *mediaFormat(AVPlayerItem *i){
 NSMutableArray *parts=[NSMutableArray array];
 for(AVPlayerItemTrack *it in i.tracks){
  AVAssetTrack *track=it.assetTrack;if(!track)continue;
  NSArray *descriptions=track.formatDescriptions;if(![descriptions count])continue;
  CMFormatDescriptionRef desc=(CMFormatDescriptionRef)[descriptions objectAtIndex:0];
  FourCharCode c=CMFormatDescriptionGetMediaSubType(desc);
  char name[5]={(char)(c>>24),(char)(c>>16),(char)(c>>8),(char)c,0};
  for(int j=0;j<4;j++)if(name[j]<32||name[j]>126)name[j]='?';
  NSString *kind=[track.mediaType isEqualToString:AVMediaTypeVideo]?@"Vídeo":[track.mediaType isEqualToString:AVMediaTypeAudio]?@"Áudio":@"Faixa";
  [parts addObject:[NSString stringWithFormat:@"%@: %s",kind,name]];
 }
 return [parts count]?[parts componentsJoinedByString:@" • "]:@"Codec ainda não identificado";
}
@implementation Receiver
-(NSUInteger)generation {@synchronized(self){return generation;}}
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o{return YES;}
-(void)loadView {
 UIView *root=[[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];root.backgroundColor=[UIColor colorWithRed:.07 green:.10 blue:.15 alpha:1];self.view=root;
 UILabel *title=label(CGRectMake(20,55,root.bounds.size.width-40,65),36);title.font=[UIFont boldSystemFontOfSize:36];title.text=@"AirView DLNA RX02";title.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:title];
 status=label(CGRectMake(30,125,root.bounds.size.width-60,140),23);status.text=@"Receptor parado • RX02";status.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:status];
 toggle=button(@"Ativar receptor",self,@selector(toggleReceiver));toggle.frame=CGRectMake((root.bounds.size.width-280)/2,280,280,55);toggle.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;[root addSubview:toggle];
 UILabel *tip=label(CGRectMake(40,350,root.bounds.size.width-80,80),18);tip.text=@"No celular, escolha SmartTV (DLNA).\nUse somente sua rede Wi-Fi privada.";tip.autoresizingMask=UIViewAutoresizingFlexibleWidth;[root addSubview:tip];
 video=[[[UIView alloc] initWithFrame:root.bounds] autorelease];video.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;video.backgroundColor=[UIColor blackColor];video.hidden=YES;[root addSubview:video];
 surface=[[[AVSurface alloc] initWithFrame:video.bounds] autorelease];surface.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[video addSubview:surface];
 exitButton=button(@"Voltar",self,@selector(leaveVideo));exitButton.frame=CGRectMake(12,12,100,42);[video addSubview:exitButton];
 engineButton=button(@"Motor antigo",self,@selector(toggleEngine));engineButton.frame=CGRectMake((root.bounds.size.width-160)/2,12,160,42);engineButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;[video addSubview:engineButton];
 fitButton=button(@"Preencher",self,@selector(toggleFill));fitButton.frame=CGRectMake(root.bounds.size.width-142,12,130,42);fitButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;[video addSubview:fitButton];
 diagnostic=label(CGRectMake(20,video.bounds.size.height-125,video.bounds.size.width-40,110),20);diagnostic.backgroundColor=[UIColor colorWithWhite:0 alpha:.8];diagnostic.autoresizingMask=UIViewAutoresizingFlexibleTopMargin|UIViewAutoresizingFlexibleWidth;[video addSubview:diagnostic];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(finished:) name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(avFinished:) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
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
 char addr[32];inet_ntop(AF_INET,&ip,addr,sizeof(addr));status.text=[NSString stringWithFormat:@"Disponível: AirView DLNA RX02 - iPad\n%s",addr];
 [toggle setTitle:@"Desativar receptor" forState:UIControlStateNormal];[UIApplication sharedApplication].idleTimerDisabled=YES;
 timer=[NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
-(void)clearEngine {
 if(movie){MPMoviePlayerController *old=movie;movie=nil;[old stop];[old.view removeFromSuperview];[old release];}
 if(player){[player pause];[(AVPlayerLayer*)surface.layer setPlayer:nil];[player replaceCurrentItemWithPlayerItem:nil];[player release];player=nil;}
 [item release];item=nil;[format release];format=nil;reportedFormat=NO;
}
-(void)stopReceiver {
 if(!server)return;DLServer *old=server;server=NULL;dl_server_stop(old);@synchronized(self){generation++;}
 [timer invalidate];timer=nil;requested=paused=NO;[self clearEngine];[sourceURL release];sourceURL=nil;video.hidden=YES;dl_control_destroy(&control);
 [UIApplication sharedApplication].idleTimerDisabled=NO;[toggle setTitle:@"Ativar receptor" forState:UIControlStateNormal];status.text=@"Receptor parado • RX02";
}
-(void)toggleFill {
 fill=!fill;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;
 [(AVPlayerLayer*)surface.layer setVideoGravity:fill?AVLayerVideoGravityResizeAspectFill:AVLayerVideoGravityResizeAspect];
 [fitButton setTitle:fill?@"Ajustar":@"Preencher" forState:UIControlStateNormal];
}
-(void)loadEngine {
 [self clearEngine];failed=lastTimeout=NO;surface.hidden=legacy;diagnostic.hidden=NO;
 [engineButton setTitle:legacy?@"AVPlayer":@"Motor antigo" forState:UIControlStateNormal];
 if(!sourceURL)return;
 if(legacy){movie=[[MPMoviePlayerController alloc] initWithContentURL:sourceURL];movie.shouldAutoplay=NO;movie.controlStyle=MPMovieControlStyleNone;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;movie.view.frame=video.bounds;movie.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[video insertSubview:movie.view aboveSubview:surface];[movie prepareToPlay];}
 else{item=[[AVPlayerItem alloc] initWithURL:sourceURL];player=[[AVPlayer alloc] initWithPlayerItem:item];AVPlayerLayer *layer=(AVPlayerLayer*)surface.layer;layer.player=player;layer.videoGravity=fill?AVLayerVideoGravityResizeAspectFill:AVLayerVideoGravityResizeAspect;}
 diagnostic.text=[NSString stringWithFormat:@"%@ • preparando vídeo\nAguardando Play",legacy?@"MediaPlayer":@"AVPlayer"];
}
-(void)startPlaying {
 if(!sourceURL)return;if(failed||(!player&&!movie))[self loadEngine];
 requested=YES;paused=NO;failed=lastTimeout=NO;started=[NSDate timeIntervalSinceReferenceDate];video.hidden=NO;diagnostic.hidden=NO;
 diagnostic.text=[NSString stringWithFormat:@"%@ • carregando vídeo",legacy?@"MediaPlayer":@"AVPlayer"];
 if(legacy)[movie play];else [player play];dl_report(&control,"TRANSITIONING","OK",0,0);
}
-(void)toggleEngine {if(!server||!sourceURL)return;legacy=!legacy;requested=paused=NO;[self loadEngine];[self startPlaying];}
-(void)leaveVideo {
 if(!server)return;requested=paused=failed=lastTimeout=NO;[self clearEngine];video.hidden=YES;dl_report(&control,"STOPPED","OK",0,0);status.text=@"Disponível: AirView DLNA RX02 - iPad";
}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)v {
 if(!server)return;
 if(c==DL_LOAD){requested=paused=NO;[sourceURL release];sourceURL=[[NSURL URLWithString:uri] retain];legacy=NO;[self loadEngine];if(!sourceURL){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=@"Endereço de vídeo inválido.";return;}video.hidden=YES;status.text=@"Vídeo recebido. Aguardando reprodução.";}
 else if(c==DL_PLAY){if(!sourceURL){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);return;}[self startPlaying];}
 else if(c==DL_PAUSE){requested=NO;paused=YES;[player pause];[movie pause];}
 else if(c==DL_STOP){if(failed||lastTimeout||(requested&&!diagnostic.hidden)){diagnostic.hidden=NO;if(!failed&&!lastTimeout)diagnostic.text=[NSString stringWithFormat:@"%@ • reprodução interrompida durante carregamento\n%@\nTeste o outro motor.",legacy?@"MediaPlayer":@"AVPlayer",format?format:@"Codec ainda não identificado"];requested=paused=NO;[player pause];[movie pause];}else [self leaveVideo];}
 else if(c==DL_SEEK){if(player)[player seekToTime:CMTimeMakeWithSeconds(v,600)];if(movie)movie.currentPlaybackTime=v;}
 else if(c==DL_VOLUME||c==DL_MUTE){DLState s;dl_snapshot(&control,&s);[[MPMusicPlayerController applicationMusicPlayer] setVolume:s.mute?0:(float)s.volume/100];}
}
-(void)failure:(NSString*)message {
 if(failed)return;failed=YES;requested=paused=NO;[player pause];[movie pause];diagnostic.hidden=NO;diagnostic.text=[NSString stringWithFormat:@"%@\n%@\nToque no outro motor para testar.",message,format?format:@"Codec ainda não identificado"];dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=message;
}
-(void)tick:(NSTimer*)t {
 if(!server||(!player&&!movie))return;if(failed)return;
 double pos=0,dur=0;BOOL playing=NO;
 if(!legacy){
  if(item.status==AVPlayerItemStatusFailed||player.status==AVPlayerStatusFailed){NSError *e=item.error?item.error:player.error;[self failure:[NSString stringWithFormat:@"AVPlayer: %@ (%ld)",e?e.domain:@"Falha desconhecida",(long)e.code]];return;}
  pos=seconds(player.currentTime);dur=seconds(item.duration);
  if(item.status==AVPlayerItemStatusReadyToPlay&&!reportedFormat){reportedFormat=YES;format=[mediaFormat(item) copy];}
  playing=item.status==AVPlayerItemStatusReadyToPlay&&player.rate>0&&([(AVPlayerLayer*)surface.layer isReadyForDisplay]||pos>.1);
 }else{pos=movie.currentPlaybackTime;dur=movie.duration;playing=movie.playbackState==MPMoviePlaybackStatePlaying;}
 if(requested){
  NSTimeInterval elapsed=[NSDate timeIntervalSinceReferenceDate]-started;
  if(playing){diagnostic.hidden=YES;lastTimeout=NO;dl_report(&control,"PLAYING","OK",pos,dur);}
  else{
   diagnostic.hidden=NO;
   if(elapsed>25){lastTimeout=YES;diagnostic.text=[NSString stringWithFormat:@"%@ • sem reprodução após %.0fs\n%@\nTeste o outro motor.",legacy?@"MediaPlayer":@"AVPlayer",elapsed,format?format:@"Codec ainda não identificado"];}
   else diagnostic.text=[NSString stringWithFormat:@"%@ • carregando %.0fs\n%@ ",legacy?@"MediaPlayer":@"AVPlayer",elapsed,format?format:@"Codec ainda não identificado"];
   dl_report(&control,"TRANSITIONING","OK",pos,dur);
  }
 }else if(paused){dl_report(&control,"PAUSED_PLAYBACK","OK",pos,dur);}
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
 window=[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];receiver=[[Receiver alloc] init];window.rootViewController=receiver;[window makeKeyAndVisible];return YES;
}
-(void)applicationWillTerminate:(UIApplication*)app{[receiver stopReceiver];}
@end
int main(int argc,char **argv){NSAutoreleasePool *pool=[[NSAutoreleasePool alloc]init];int r=UIApplicationMain(argc,argv,nil,NSStringFromClass([App class]));[pool drain];return r;}
