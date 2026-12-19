#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#include <ifaddrs.h>
#include <string.h>
#include <stdlib.h>
#include <arpa/inet.h>
#include "DLNA.h"

@interface Receiver : UIViewController {
 DLControl control; DLServer *server; UILabel *status; UIButton *toggle,*exitButton,*fitButton;
 UIView *video; MPMoviePlayerController *movie; NSTimer *timer;
 BOOL requested,paused,fill; NSUInteger generation; float savedVolume;
}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)value;
-(NSUInteger)generation;
-(void)stopReceiver;
@end

static void receive(void *p, DLCommand cmd,const char *uri,double v) {
 NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
 Receiver *r=(Receiver*)p;
 NSUInteger tag=[r generation];
 NSString *u=[NSString stringWithUTF8String:uri];
 dispatch_async(dispatch_get_main_queue(), ^{ if(tag==[r generation]) [r command:cmd uri:u value:v]; });
 [pool drain];
}
static BOOL wifi(uint32_t *ip,uint32_t *mask) {
 struct ifaddrs *list=0; BOOL found=NO;
 if(getifaddrs(&list)!=0)return NO;
 for(struct ifaddrs *p=list;p;p=p->ifa_next) {
  if(p->ifa_addr&&p->ifa_netmask&&p->ifa_addr->sa_family==AF_INET&&!strcmp(p->ifa_name,"en0")) {
   *ip=((struct sockaddr_in*)p->ifa_addr)->sin_addr.s_addr;
   *mask=((struct sockaddr_in*)p->ifa_netmask)->sin_addr.s_addr; found=YES;break;
  }
 } freeifaddrs(list);return found;
}
static UIButton *button(NSString *title,id target,SEL selector) {
 UIButton *b=[UIButton buttonWithType:UIButtonTypeRoundedRect];[b setTitle:title forState:UIControlStateNormal]; [b addTarget:target action:selector forControlEvents:UIControlEventTouchUpInside]; return b;
}
@implementation Receiver
-(NSUInteger)generation { @synchronized(self){return generation;} }
-(BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {return YES;}
-(void)loadView {
 UIView *root=[[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease]; root.backgroundColor=[UIColor colorWithRed:.07 green:.10 blue:.15 alpha:1]; self.view=root;
 UILabel *title=[[[UILabel alloc] initWithFrame:CGRectMake(20,60,root.bounds.size.width-40,65)] autorelease];title.autoresizingMask=UIViewAutoresizingFlexibleWidth;title.text=@"AirView DLNA";title.font=[UIFont boldSystemFontOfSize:36];title.textColor=[UIColor whiteColor];title.textAlignment=UITextAlignmentCenter;title.backgroundColor=[UIColor clearColor];[root addSubview:title];
 status=[[[UILabel alloc] initWithFrame:CGRectMake(40,145,root.bounds.size.width-80,110)] autorelease];status.autoresizingMask=UIViewAutoresizingFlexibleWidth;status.textAlignment=UITextAlignmentCenter;status.numberOfLines=0;status.font=[UIFont systemFontOfSize:23];status.textColor=[UIColor lightGrayColor];status.backgroundColor=[UIColor clearColor];status.text=@"Receptor parado • RX01";[root addSubview:status];
 toggle=button(@"Ativar receptor",self,@selector(toggleReceiver));toggle.frame=CGRectMake((root.bounds.size.width-280)/2,280,280,55);toggle.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;[root addSubview:toggle];
 UILabel *tip=[[[UILabel alloc] initWithFrame:CGRectMake(40,355,root.bounds.size.width-80,85)] autorelease];tip.autoresizingMask=UIViewAutoresizingFlexibleWidth;tip.text=@"No celular, escolha SmartTV (DLNA).\nUse somente a sua rede Wi-Fi privada.";tip.numberOfLines=0;tip.textAlignment=UITextAlignmentCenter;tip.font=[UIFont systemFontOfSize:18];tip.textColor=[UIColor lightGrayColor];tip.backgroundColor=[UIColor clearColor];[root addSubview:tip];
 video=[[[UIView alloc] initWithFrame:root.bounds] autorelease];video.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;video.backgroundColor=[UIColor blackColor];video.hidden=YES;[root addSubview:video];
 exitButton=button(@"Voltar",self,@selector(leaveVideo));exitButton.frame=CGRectMake(12,12,100,42);[video addSubview:exitButton];
 fitButton=button(@"Preencher",self,@selector(toggleFill));fitButton.frame=CGRectMake(root.bounds.size.width-142,12,130,42);fitButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;[video addSubview:fitButton];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(finished:) name:MPMoviePlayerPlaybackDidFinishNotification object:nil];
 [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
-(void)background:(NSNotification*)n {[self stopReceiver];}
-(void)toggleReceiver {
 if(server){[self stopReceiver];return;}
 uint32_t ip,mask;if(!wifi(&ip,&mask)){status.text=@"Conecte o iPad ao Wi-Fi.";return;}
 NSString *uuid=[[NSUserDefaults standardUserDefaults] stringForKey:@"DLNAUUID"];
 if(!uuid){CFUUIDRef uid=CFUUIDCreate(NULL);NSString *s=(NSString*)CFUUIDCreateString(NULL,uid);uuid=[@"uuid:" stringByAppendingString:s];[s release];CFRelease(uid);[[NSUserDefaults standardUserDefaults] setObject:uuid forKey:@"DLNAUUID"];}
 dl_control_init(&control,receive,self);
 savedVolume=[[MPMusicPlayerController applicationMusicPlayer] volume];control.state.volume=(int)(savedVolume*100+.5);
 server=dl_server_start(ip,mask,[uuid UTF8String],DL_PORT,&control);
 if(!server){dl_control_destroy(&control);status.text=@"Não foi possível abrir o receptor. Feche outros receptores.";return;}
 char addr[32];inet_ntop(AF_INET,&ip,addr,sizeof(addr));status.text=[NSString stringWithFormat:@"Disponível: AirView DLNA - iPad\n%s",addr];
 [toggle setTitle:@"Desativar receptor" forState:UIControlStateNormal];
 [UIApplication sharedApplication].idleTimerDisabled=YES;
 timer=[NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}
-(void)clearMovie {
 if(movie){MPMoviePlayerController *old=movie;movie=nil;[old stop];[old.view removeFromSuperview];[old release];}
 requested=paused=NO; video.hidden=YES;
}
-(void)stopReceiver {
 if(!server)return;
 DLServer *old=server;server=NULL; dl_server_stop(old); @synchronized(self){generation++;}
 [timer invalidate];timer=nil;
 [self clearMovie];dl_control_destroy(&control);
 [UIApplication sharedApplication].idleTimerDisabled=NO;
 [toggle setTitle:@"Ativar receptor" forState:UIControlStateNormal];status.text=@"Receptor parado • RX01";
}
-(void)toggleFill {fill=!fill;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;[fitButton setTitle:fill?@"Ajustar":@"Preencher" forState:UIControlStateNormal];}
-(void)leaveVideo {if(!server)return;requested=paused=NO;[movie stop];video.hidden=YES;dl_report(&control,"STOPPED","OK",0,0);status.text=@"Disponível: AirView DLNA - iPad";}
-(void)command:(DLCommand)c uri:(NSString*)uri value:(double)v {
 if(!server)return;
 if(c==DL_LOAD){
  [self clearMovie];NSURL *url=[NSURL URLWithString:uri];if(!url){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=@"Endereço de vídeo inválido.";return;}
  movie=[[MPMoviePlayerController alloc] initWithContentURL:url];movie.shouldAutoplay=NO;movie.controlStyle=MPMovieControlStyleNone;movie.scalingMode=fill?MPMovieScalingModeAspectFill:MPMovieScalingModeAspectFit;movie.view.frame=video.bounds;movie.view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;[video insertSubview:movie.view atIndex:0];[movie prepareToPlay];status.text=@"Vídeo recebido. Aguardando reprodução.";
 }else if(c==DL_PLAY){
  if(!movie){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);return;}
  requested=YES;paused=NO;video.hidden=NO;[movie play];
 }else if(c==DL_PAUSE){requested=NO;paused=YES;[movie pause];}
 else if(c==DL_STOP){[self leaveVideo];}
 else if(c==DL_SEEK){if(movie)movie.currentPlaybackTime=v;}
 else if(c==DL_VOLUME||c==DL_MUTE){DLState s;dl_snapshot(&control,&s);[[MPMusicPlayerController applicationMusicPlayer] setVolume:s.mute?0:(float)s.volume/100];}
}
-(void)tick:(NSTimer*)t {
 if(!server||!movie)return;const char *state=NULL;
 if(requested)state=movie.playbackState==MPMoviePlaybackStatePlaying?"PLAYING":"TRANSITIONING";else if(paused)state="PAUSED_PLAYBACK";
 dl_report(&control,state,NULL,movie.currentPlaybackTime,movie.duration);
}
-(void)finished:(NSNotification*)note {
 if(!server||[note object]!=movie||(!requested&&!paused))return;
 NSInteger reason=[[[note userInfo] objectForKey:MPMoviePlayerPlaybackDidFinishReasonUserInfoKey] integerValue];
 requested=paused=NO;video.hidden=YES;
 if(reason==MPMovieFinishReasonPlaybackError){dl_report(&control,"STOPPED","ERROR_OCCURRED",0,0);status.text=@"O iPad não conseguiu reproduzir este vídeo. Formato ou conexão incompatível.";}
 else {dl_report(&control,"STOPPED","OK",0,0);status.text=@"Vídeo encerrado. Aguardando transmissão.";}
}
@end
@interface App : UIResponder <UIApplicationDelegate> {UIWindow *window;Receiver *receiver;}
@end
@implementation App
-(BOOL)application:(UIApplication*)app didFinishLaunchingWithOptions:(NSDictionary*)options {
 window=[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];receiver=[[Receiver alloc] init];window.rootViewController=receiver;[window makeKeyAndVisible];return YES;
}
-(void)applicationWillTerminate:(UIApplication*)app {[receiver stopReceiver];}
@end
int main(int argc,char **argv){NSAutoreleasePool *pool=[[NSAutoreleasePool alloc]init];int r=UIApplicationMain(argc,argv,nil,NSStringFromClass([App class]));[pool drain];return r;}
