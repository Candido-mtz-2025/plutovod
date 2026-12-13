#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/CADisplayLink.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES2/gl.h>
#import <OpenGLES/ES2/glext.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>
#include "LabLiveVideo.h"
#include "avc_bridge.h"
#include "LabAutoCrop.h"

static pthread_mutex_t diagnosticMutex=PTHREAD_MUTEX_INITIALIZER;
static LabDiag diagnostic;
/* Resolve texture-cache symbols at runtime: this legacy OS/decoder may not
   support mapping its actual output buffers. Probe only, never replace a
   displayed frame or request a different decoder output configuration. */
typedef CVReturn (*LabGLCacheCreate)(CFAllocatorRef,CFDictionaryRef,EAGLContext *,CFDictionaryRef,CFTypeRef *);
typedef CVReturn (*LabGLTextureCreate)(CFAllocatorRef,CFTypeRef,CVImageBufferRef,CFDictionaryRef,GLenum,GLint,GLsizei,GLsizei,GLenum,GLenum,size_t,CFTypeRef *);
typedef GLuint (*LabGLTextureName)(CFTypeRef);
typedef GLenum (*LabGLTextureTarget)(CFTypeRef);
static int ProbeGLPixel(CVPixelBufferRef pixel) {
    LabGLCacheCreate create=(LabGLCacheCreate)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureCacheCreate");
    LabGLTextureCreate texture=(LabGLTextureCreate)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureCacheCreateTextureFromImage");
    LabGLTextureName name=(LabGLTextureName)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureGetName");
    LabGLTextureTarget target=(LabGLTextureTarget)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureGetTarget");
    if(!create||!texture||!name||!target)return -10001;
    EAGLContext *previous=[[EAGLContext currentContext] retain];
    EAGLContext *context=[[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    CFTypeRef cache=NULL,tex=NULL;
    int status=-10002;
    if(context&&[EAGLContext setCurrentContext:context]){
        status=create(kCFAllocatorDefault,NULL,context,NULL,&cache);
        if(!status&&!cache)status=-10003;
        if(!status){
            status=texture(kCFAllocatorDefault,cache,pixel,NULL,GL_TEXTURE_2D,GL_RGBA,
                (GLsizei)CVPixelBufferGetWidth(pixel),(GLsizei)CVPixelBufferGetHeight(pixel),
                GL_BGRA,GL_UNSIGNED_BYTE,0,&tex);
            if(!status&&!tex)status=-10004;
            if(!status){
                GLuint n=name(tex);GLenum t=target(tex);
                if(!n||t!=GL_TEXTURE_2D)status=-10005;
                else {glBindTexture(t,n);GLenum error=glGetError();glBindTexture(t,0);if(error)status=-(int)error;}
            }
        }
    }
    if(tex)CFRelease(tex);
    if(cache)CFRelease(cache);
    [EAGLContext setCurrentContext:previous];
    [context release];[previous release];
    return status;
}
void lab_diag_reset(void) {
    pthread_mutex_lock(&diagnosticMutex);memset(&diagnostic,0,sizeof(diagnostic));
    diagnostic.stage=LAB_IDLE;pthread_mutex_unlock(&diagnosticMutex);
}
void lab_diag_snapshot(LabDiag *out) {
    pthread_mutex_lock(&diagnosticMutex);*out=diagnostic;pthread_mutex_unlock(&diagnosticMutex);
}
void lab_diag_format(unsigned w,unsigned h) {
    pthread_mutex_lock(&diagnosticMutex);diagnostic.spsWidth=w;diagnostic.spsHeight=h;pthread_mutex_unlock(&diagnosticMutex);
}
static void lab_diag_sps(unsigned w,unsigned h,int result,int tooLarge) {
    pthread_mutex_lock(&diagnosticMutex);
    diagnostic.attemptedWidth=w;diagnostic.attemptedHeight=h;diagnostic.spsResult=result;
    if(result)diagnostic.rejectedSps++;
    else if(tooLarge)diagnostic.rejectedSize++;
    pthread_mutex_unlock(&diagnosticMutex);
}
static void lab_diag_vt(int status,int callback) {
    pthread_mutex_lock(&diagnosticMutex);
    diagnostic.vtFailures++;diagnostic.vtStatus=status;diagnostic.vtCallbackStatus=callback;
    pthread_mutex_unlock(&diagnosticMutex);
}
void lab_diag_work(int elapsedMs,int lagMs,int valid) {
    pthread_mutex_lock(&diagnosticMutex);
    diagnostic.workMs=elapsedMs;
    if(elapsedMs>diagnostic.peakWorkMs)diagnostic.peakWorkMs=elapsedMs;
    diagnostic.lagMs=lagMs;diagnostic.lagValid=valid;
    pthread_mutex_unlock(&diagnosticMutex);
}
void lab_diag_event(LabDiagEvent e,int result) {
    pthread_mutex_lock(&diagnosticMutex);
    switch(e){
        case LAB_RX: diagnostic.rx++;break;
        case LAB_RETURN: diagnostic.returned++;diagnostic.lastResult=result;diagnostic.stage=LAB_IDLE;break;
        case LAB_PRESENT: diagnostic.presented++;break;
        case LAB_IMAGE: diagnostic.images++;break;
        case LAB_KEYWAIT: diagnostic.keywait++;break;
        case LAB_NODIMS: diagnostic.nodims++;break;
        case LAB_RESET: diagnostic.resets++;diagnostic.stage=e;break;
        case LAB_FLUSH: diagnostic.flushes++;diagnostic.stage=e;break;
        case LAB_PAUSE: diagnostic.pauses++;break;
        case LAB_RESUME: diagnostic.resumes++;break;
        case LAB_EMPTY: diagnostic.empty++;break;
        case LAB_BAD: diagnostic.bad++;diagnostic.lastResult=result;break;
        case LAB_DIM: diagnostic.dimensions++;break;
        case LAB_COPY_SKIP: diagnostic.skippedCopies++;break;
        case LAB_AUDIO_PACKET: diagnostic.audioPackets++;diagnostic.audioCodec=(unsigned)result;break;
        case LAB_AUDIO_FORMAT: diagnostic.audioFormats++;diagnostic.audioCodec=(unsigned)result;break;
        case LAB_AUDIO_FLUSH: diagnostic.audioFlushes++;break;
        case LAB_SETUP_VIDEO: diagnostic.setupVideo++;break;
        case LAB_SETUP_AUDIO: diagnostic.setupAudio++;break;
        case LAB_SETUP_UNKNOWN: diagnostic.setupUnknown++;break;
        case LAB_NTP_FAIL: diagnostic.ntpFail++;break;
        case LAB_NTP_UPDATE: diagnostic.ntpUpdate++;break;
        case LAB_AUDIO_UDP: diagnostic.audioUdp++;break;
        case LAB_AUDIO_SYNC: diagnostic.audioSync++;break;
        case LAB_AUDIO_SOCKET_FAIL: diagnostic.audioSocketFail++;break;
        case LAB_AUDIO_MARKER: diagnostic.audioMarkers++;break;
        case LAB_FEEDBACK: diagnostic.feedback++;break;
        case LAB_TIMEOUT: diagnostic.timeouts++;break;
        case LAB_RENEW: diagnostic.renewals++;break;
        case LAB_TEARDOWN: diagnostic.teardowns++;diagnostic.teardownAudio+=(result&1)!=0;diagnostic.teardownVideo+=(result&2)!=0;break;
        case LAB_CLOSED: diagnostic.closed++;break;
        case LAB_TCPEND: diagnostic.tcpends++;break;
        case LAB_VIDEORESET: diagnostic.videoResets++;diagnostic.resetType=result;break;
        case LAB_CONNRESET: diagnostic.connResets++;diagnostic.connReason=result;break;
        default: diagnostic.stage=e;break;
    }
    pthread_mutex_unlock(&diagnosticMutex);
}
typedef void (*OutputCB)(void *,CFDictionaryRef,OSStatus,UInt32,CVBufferRef);
typedef struct { OutputCB callback; void *context; } OutputRecord;
typedef OSStatus (*CreateFn)(CFAllocatorRef,CMFormatDescriptionRef,CFTypeRef,CFDictionaryRef,OutputRecord *,CFTypeRef *);
typedef OSStatus (*DecodeFn)(CFTypeRef,CMSampleBufferRef,uint32_t,CFDictionaryRef,uint32_t);
typedef OSStatus (*WaitFn)(CFTypeRef);
typedef void (*InvalidateFn)(CFTypeRef);
typedef OSStatus (*FormatFn)(CFAllocatorRef,UInt32,UInt32,UInt32,UInt32,const UInt8 *,CFIndex,CFDictionaryRef,CMFormatDescriptionRef *);

/* A clipped viewport keeps zoom and rotation in UIKit, not in the decoder. */
@interface LabZoomViewport : UIView {
    UIImageView *imageView;
    CGFloat zoom;
    BOOL exactWidth,fullScreen;
    CGSize inset,imageSize;
}
-(void)setPicture:(UIImage *)image inset:(CGSize)value;
-(void)setZoom:(CGFloat)value;
-(void)setFullScreen:(BOOL)value;
-(void)toggleExactWidth;
-(CGFloat)zoom;
@end
@implementation LabZoomViewport
-(id)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.backgroundColor=[UIColor blackColor];self.clipsToBounds=YES;
        zoom=1.0;
        imageView=[[UIImageView alloc] initWithFrame:self.bounds];
        imageView.contentMode=UIViewContentModeScaleAspectFit;
        [self addSubview:imageView];
    }
    return self;
}
-(void)layoutSubviews {
    [super layoutSubviews];
    CGRect b=self.bounds;
    if(imageSize.width<=0||imageSize.height<=0){imageView.frame=b;return;}
    CGFloat usefulW=imageSize.width-2*inset.width,usefulH=imageSize.height-2*inset.height;
    if(usefulW<=0||usefulH<=0){usefulW=imageSize.width;usefulH=imageSize.height;}
    CGFloat widthScale=b.size.width/usefulW,heightScale=b.size.height/usefulH;
    CGFloat fit=MIN(widthScale,heightScale);
    /* Use the actual drawable viewport (1024x768 in full landscape on
       iPad 1), not a hard-coded orientation or a stretched texture.
       Automatic near-fit allows at most a 4% uniform enlargement.
       Explicit width mode can crop top/bottom, never distort. */
    BOOL landscape=fullScreen&&b.size.width>b.size.height&&usefulW>=usefulH;
    if(landscape&&(exactWidth||widthScale<=fit*1.04))fit=widthScale;
    CGFloat scale=fit*zoom;
    CGFloat w=imageSize.width*scale,h=imageSize.height*scale;
    imageView.frame=CGRectMake(CGRectGetMidX(b)-w/2,CGRectGetMidY(b)-h/2,w,h);
}
-(void)setPicture:(UIImage *)image inset:(CGSize)value {
    if(!CGSizeEqualToSize(imageSize,image.size)||!CGSizeEqualToSize(inset,value)){
        imageSize=image.size;inset=value;[self setNeedsLayout];
    }
    imageView.image=image;
}
-(void)setZoom:(CGFloat)value { zoom=MAX(1.0,MIN(3.0,value));[self setNeedsLayout]; }
-(void)setFullScreen:(BOOL)value { fullScreen=value;exactWidth=NO;[self setNeedsLayout]; }
-(void)toggleExactWidth { if(fullScreen&&self.bounds.size.width>self.bounds.size.height)exactWidth=!exactWidth;else exactWidth=NO;zoom=1.0;[self setNeedsLayout]; }
-(CGFloat)zoom { return zoom; }
-(void)dealloc { [imageView release];[super dealloc]; }
@end
/* Three retained images maximum, reusing the already-created BGRA copy. */
typedef struct { UIImage *image; CGSize inset; uint64_t pts,tick; } LabHeldImage;
@interface LabLiveSurface : NSObject <UIGestureRecognizerDelegate> {
    LabZoomViewport *view;
    CGFloat pinchStart;
    UIButton *audioButton,*exitButton;
    UISegmentedControl *liveFPS,*liveSync;
    UILabel *fpsLabel;
    unsigned selectedFPS,fpsBaseCount;
    CFAbsoluteTime fpsBaseTime;
    NSTimer *controlsTimer;
    UIImage *pending;
    CGSize pendingInset;
    uint64_t pendingPts;
    LabHeldImage held[3];
    unsigned heldCount,delayMs;
    mach_timebase_info_data_t holdTimebase;
    NSTimer *presentTimer;
    CADisplayLink *presentLink;
    mach_timebase_info_data_t presentTimebase;
    BOOL timerRequested,closed,full,gpuProbeScheduled;
    unsigned presented,dropped;
    unsigned epoch;
}
-(void)submit:(UIImage *)image inset:(CGSize)value pts:(uint64_t)pts;
-(void)probePixelOnce:(CVPixelBufferRef)pixel;
-(void)presentTick:(id)timer;
-(void)setDelayMs:(unsigned)ms;
-(void)setLocalFPS:(unsigned)fps;
-(void)changeLocalFPS:(id)sender;
-(void)changeLocalSync:(id)sender;
-(void)updateFPSLabel;
-(void)discardHeld;
-(void)clear;
-(void)close;
-(void)toggleFull:(UITapGestureRecognizer *)tap;
-(void)pinch:(UIPinchGestureRecognizer *)gesture;
-(void)resetZoom:(UITapGestureRecognizer *)tap;
-(void)restartAudio:(id)sender;
-(void)exitFull:(id)sender;
-(void)setFull:(BOOL)value;
-(void)showControls;
-(void)hideControls;
-(void)hideControlsTick:(NSTimer *)timer;
-(void)cancelControlsTimer;
-(void)counts:(LabVideoStats *)out;
@end
@implementation LabLiveSurface
-(void)probePixelOnce:(CVPixelBufferRef)pixel {
    if(!pixel||CVPixelBufferGetPixelFormatType(pixel)!=kCVPixelFormatType_32BGRA)return;
    /* One landscape frame per receiver lifetime, at most one extra retained
       pixel. Keep all normal UIImage processing and audio unchanged. */
    unsigned w=(unsigned)CVPixelBufferGetWidth(pixel),h=(unsigned)CVPixelBufferGetHeight(pixel);
    if(w<h||!lab_live_size_allowed(w,h))return;
    @synchronized(self){
        if(closed||gpuProbeScheduled)return;
        gpuProbeScheduled=YES;
        CVPixelBufferRetain(pixel);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL run;
        @synchronized(self){run=!closed;}
        if(run&&[UIApplication sharedApplication].applicationState==UIApplicationStateActive){
            uint64_t start=mach_absolute_time();
            int status=ProbeGLPixel(pixel);
            mach_timebase_info_data_t tb;mach_timebase_info(&tb);
            uint64_t end=mach_absolute_time();
            unsigned us=(tb.denom&&end>=start)?(unsigned)((double)(end-start)*tb.numer/tb.denom/1000.0):0;
            pthread_mutex_lock(&diagnosticMutex);
            diagnostic.gpuProbe=status?2:1;diagnostic.gpuProbeStatus=status;diagnostic.gpuProbeUs=us;
            diagnostic.gpuProbeW=w;diagnostic.gpuProbeH=h;
            pthread_mutex_unlock(&diagnosticMutex);
        }
        CVPixelBufferRelease(pixel);
    });
}
-(void)setLocalFPS:(unsigned)fps {
    @synchronized(self){selectedFPS=fps;}
}
-(void)changeLocalFPS:(id)sender {
    (void)sender;
    NSInteger i=liveFPS.selectedSegmentIndex;
    if(i<0||i>2)return;
    const unsigned rates[]={15,18,20};
    [[NSNotificationCenter defaultCenter] postNotificationName:@"LabLiveFPS" object:[NSNumber numberWithUnsignedInt:rates[i]]];
    [self showControls];
}
-(void)changeLocalSync:(id)sender {
    (void)sender;
    NSInteger i=liveSync.selectedSegmentIndex;
    if(i<0||i>2)return;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"LabLiveSync" object:[NSNumber numberWithUnsignedInt:(unsigned)i*60]];
    [self showControls];
}
-(void)updateFPSLabel {
    if(!fpsLabel||fpsLabel.hidden)return;
    CFAbsoluteTime now=CFAbsoluteTimeGetCurrent();
    double elapsed=now-fpsBaseTime;
    if(elapsed<1.0)return;
    unsigned count;@synchronized(self){count=presented;}
    fpsLabel.text=[NSString stringWithFormat:@"Exibidos: %.1f FPS",count>=fpsBaseCount?(count-fpsBaseCount)/elapsed:0.0];
    fpsBaseCount=count;fpsBaseTime=now;
}
-(void)setDelayMs:(unsigned)ms {
    @synchronized(self){
        unsigned selected=(ms==60||ms==120)?ms:0;
        if(selected==delayMs)return;
        /* A live adjustment discards only unpresented images. Do not
           reset the decoder, disconnect the sender or restart audio. */
        if(pending){[pending release];pending=nil;dropped++;}
        dropped+=heldCount;
        [self discardHeld];
        delayMs=selected;mach_timebase_info(&holdTimebase);
        pthread_mutex_lock(&diagnosticMutex);
        diagnostic.videoDelay=delayMs;diagnostic.videoHoldMs=0;diagnostic.videoQueue=0;
        pthread_mutex_unlock(&diagnosticMutex);
    }
}
-(void)discardHeld {
    @synchronized(self){
        for(unsigned i=0;i<heldCount;i++)[held[i].image release];
        heldCount=0;memset(held,0,sizeof(held));
        pthread_mutex_lock(&diagnosticMutex);diagnostic.videoQueue=0;diagnostic.videoHoldMs=0;pthread_mutex_unlock(&diagnosticMutex);
    }
}
-(void)submit:(UIImage *)image inset:(CGSize)value pts:(uint64_t)pts {
    @synchronized(self) {
        if(closed)return;
        if(delayMs&&holdTimebase.denom){
            if(heldCount==3){
                [held[0].image release];held[0]=held[1];held[1]=held[2];heldCount--;dropped++;
                pthread_mutex_lock(&diagnosticMutex);diagnostic.videoOverflow++;pthread_mutex_unlock(&diagnosticMutex);
            }
            held[heldCount++]=(LabHeldImage){[image retain],value,pts,mach_absolute_time()};
            pthread_mutex_lock(&diagnosticMutex);diagnostic.videoDelay=delayMs;diagnostic.videoQueue=heldCount;pthread_mutex_unlock(&diagnosticMutex);
        }else{
            if(pending)dropped++;
            [pending release];pending=[image retain];pendingInset=value;pendingPts=pts;
        }
        if(timerRequested)return;
        timerRequested=YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(self) {
                if(closed)return;
                if(!presentLink&&!presentTimer){
                    mach_timebase_info(&presentTimebase);
                    /* Check eligibility at each refresh, not on an unrelated
                       33ms timer. Empty ticks do no image or decoder work. */
                    presentLink=[[CADisplayLink displayLinkWithTarget:self selector:@selector(presentTick:)] retain];
                    if(presentLink){
                        presentLink.frameInterval=1;
                        [presentLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
                    }else{
                        presentTimer=[[NSTimer timerWithTimeInterval:1.0/30.0 target:self selector:@selector(presentTick:) userInfo:nil repeats:YES] retain];
                        [[NSRunLoop mainRunLoop] addTimer:presentTimer forMode:NSRunLoopCommonModes];
                    }
                    pthread_mutex_lock(&diagnosticMutex);diagnostic.presentDriver=presentLink?1:0;pthread_mutex_unlock(&diagnosticMutex);
                }
            }
        });
    }
}
-(void)presentTick:(id)timer {
    (void)timer;
    UIImage *next=nil;
    CGSize nextInset=CGSizeZero;
    uint64_t nextPts=0;
    unsigned token;
    @synchronized(self) {
        if(closed)return;
        token=epoch;
        if(delayMs&&holdTimebase.denom){
            uint64_t now=mach_absolute_time();unsigned holdMs=0;
            /* Present the newest mature frame; never replay a stale burst. */
            while(heldCount){
                LabHeldImage f=held[0];
                double age=now>=f.tick?(double)(now-f.tick)*holdTimebase.numer/holdTimebase.denom/1e6:0;
                if(age<delayMs)break;
                if(next){[next release];dropped++;}
                next=f.image;nextInset=f.inset;nextPts=f.pts;holdMs=(unsigned)age;
                for(unsigned i=1;i<heldCount;i++)held[i-1]=held[i];
                heldCount--;memset(&held[heldCount],0,sizeof(held[0]));
            }
            pthread_mutex_lock(&diagnosticMutex);diagnostic.videoDelay=delayMs;diagnostic.videoQueue=heldCount;if(next)diagnostic.videoHoldMs=holdMs;pthread_mutex_unlock(&diagnosticMutex);
        }else{
            next=pending;nextInset=pendingInset;nextPts=pendingPts;pending=nil; /* transfer ownership */
        }
    }
    [self updateFPSLabel];
    if(!next)return;
    BOOL current;
    @synchronized(self){current=!closed&&token==epoch;}
    if(current && [UIApplication sharedApplication].applicationState==UIApplicationStateActive){
        UIWindow *w=[[UIApplication sharedApplication] keyWindow];
        UIView *host=w.rootViewController.view;
        if(host){
            if(!view){
                CGRect area=host.bounds;area.origin.y+=184;area.size.height=MAX(0,area.size.height-184);
                view=[[LabZoomViewport alloc] initWithFrame:area];
                view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
                view.userInteractionEnabled=YES;
                UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleFull:)];
                UITapGestureRecognizer *doubleTap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(resetZoom:)];
                doubleTap.numberOfTapsRequired=2;
                [tap requireGestureRecognizerToFail:doubleTap];
                [view addGestureRecognizer:tap];[tap release];
                [view addGestureRecognizer:doubleTap];[doubleTap release];
                UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinch:)];
                tap.delegate=self;doubleTap.delegate=self;pinch.delegate=self;
                [view addGestureRecognizer:pinch];[pinch release];
                audioButton=[UIButton buttonWithType:UIButtonTypeRoundedRect];
                audioButton.frame=CGRectMake(view.bounds.size.width-208,8,112,44);
                audioButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
                [audioButton setTitle:@"Reativar som" forState:UIControlStateNormal];
                [audioButton addTarget:self action:@selector(restartAudio:) forControlEvents:UIControlEventTouchUpInside];
                [view addSubview:audioButton];audioButton.hidden=YES;
                exitButton=[UIButton buttonWithType:UIButtonTypeRoundedRect];
                exitButton.frame=CGRectMake(view.bounds.size.width-88,8,80,44);
                exitButton.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin;
                [exitButton setTitle:@"Sair" forState:UIControlStateNormal];
                [exitButton addTarget:self action:@selector(exitFull:) forControlEvents:UIControlEventTouchUpInside];
                [view addSubview:exitButton];exitButton.hidden=YES;
                liveFPS=[[[UISegmentedControl alloc] initWithItems:[NSArray arrayWithObjects:@"15 FPS",@"18 FPS",@"20 FPS",nil]] autorelease];
                liveFPS.frame=CGRectMake(8,60,view.bounds.size.width/2-12,38);
                liveFPS.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleRightMargin;
                liveFPS.segmentedControlStyle=UISegmentedControlStyleBar;
                [liveFPS addTarget:self action:@selector(changeLocalFPS:) forControlEvents:UIControlEventValueChanged];
                [view addSubview:liveFPS];liveFPS.hidden=YES;
                liveSync=[[[UISegmentedControl alloc] initWithItems:[NSArray arrayWithObjects:@"Video 0",@"+60ms",@"+120ms",nil]] autorelease];
                liveSync.frame=CGRectMake(view.bounds.size.width/2+4,60,view.bounds.size.width/2-12,38);
                liveSync.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleLeftMargin;
                liveSync.segmentedControlStyle=UISegmentedControlStyleBar;
                [liveSync addTarget:self action:@selector(changeLocalSync:) forControlEvents:UIControlEventValueChanged];
                [view addSubview:liveSync];liveSync.hidden=YES;
                fpsLabel=[[[UILabel alloc] initWithFrame:CGRectMake(8,8,240,44)] autorelease];
                fpsLabel.backgroundColor=[UIColor colorWithWhite:0 alpha:0.75];
                fpsLabel.textColor=[UIColor whiteColor];fpsLabel.font=[UIFont systemFontOfSize:16];
                fpsLabel.textAlignment=UITextAlignmentCenter;
                [view addSubview:fpsLabel];fpsLabel.hidden=YES;
                [host addSubview:view];full=NO;
            }
            [view setPicture:next inset:nextInset];
            pthread_mutex_lock(&diagnosticMutex);
            uint64_t tick=mach_absolute_time();
            if(diagnostic.presentTick&&tick>=diagnostic.presentTick&&presentTimebase.denom){
                double ms=(double)(tick-diagnostic.presentTick)*presentTimebase.numer/presentTimebase.denom/1e6;
                /* Ignore long intentional idle intervals for pacing stats. */
                if(ms<1000.0){
                    diagnostic.presentGapMs=(unsigned)ms;
                    if(diagnostic.presentGapMs>diagnostic.presentGapPeakMs)diagnostic.presentGapPeakMs=diagnostic.presentGapMs;
                    if(ms>=150.0)diagnostic.presentStutters++;
                }
            }
            diagnostic.presented++;diagnostic.presentPts=nextPts;diagnostic.presentTick=tick;
            pthread_mutex_unlock(&diagnosticMutex);
            @synchronized(self){presented++;}
        }
    }
    [next release];
}
-(void)toggleFull:(UITapGestureRecognizer *)tap {
    (void)tap;
    if(!view.superview)return;
    if(!full){[self setFull:YES];return;}
    if(audioButton.hidden)[self showControls];else [self hideControls];
}
-(void)exitFull:(id)sender { (void)sender;[self setFull:NO]; }
-(void)setFull:(BOOL)value {
    if(!view.superview||full==value)return;
    full=value;
    [[UIApplication sharedApplication] setStatusBarHidden:full withAnimation:UIStatusBarAnimationNone];
    UIView *host=view.superview;
    [host setNeedsLayout];[host layoutIfNeeded];
    CGRect area=host.bounds;
    if(!full){area.origin.y+=184;area.size.height=MAX(0,area.size.height-184);}
    /* Do not animate a large live texture or rebuild the decoder. */
    BOOL animations=[UIView areAnimationsEnabled];
    [UIView setAnimationsEnabled:NO];
    view.frame=area;
    [view setFullScreen:full];[view setZoom:1.0];
    if(full)[self showControls];else [self hideControls];
    [UIView setAnimationsEnabled:animations];
}
-(void)cancelControlsTimer {
    [controlsTimer invalidate];[controlsTimer release];controlsTimer=nil;
}
-(void)showControls {
    if(!view||!full)return;
    [self cancelControlsTimer];
    unsigned fps,ms,count;@synchronized(self){fps=selectedFPS;ms=delayMs;count=presented;}
    liveFPS.selectedSegmentIndex=fps==15?0:fps==18?1:fps==20?2:UISegmentedControlNoSegment;
    liveSync.selectedSegmentIndex=ms==60?1:ms==120?2:0;
    if(fpsLabel.hidden){fpsBaseCount=count;fpsBaseTime=CFAbsoluteTimeGetCurrent();fpsLabel.text=@"FPS local: medindo...";}
    audioButton.hidden=NO;exitButton.hidden=NO;liveFPS.hidden=NO;liveSync.hidden=NO;fpsLabel.hidden=NO;
    controlsTimer=[[NSTimer timerWithTimeInterval:5.0 target:self selector:@selector(hideControlsTick:) userInfo:nil repeats:NO] retain];
    [[NSRunLoop mainRunLoop] addTimer:controlsTimer forMode:NSRunLoopCommonModes];
}
-(void)hideControls {
    [self cancelControlsTimer];
    audioButton.hidden=YES;exitButton.hidden=YES;liveFPS.hidden=YES;liveSync.hidden=YES;fpsLabel.hidden=YES;
}
-(void)hideControlsTick:(NSTimer *)timer { if(timer==controlsTimer)[self hideControls]; }
-(void)pinch:(UIPinchGestureRecognizer *)gesture {
    if(!view||!full)return;
    if(gesture.state==UIGestureRecognizerStateBegan){pinchStart=[view zoom];[self hideControls];}
    if(gesture.state==UIGestureRecognizerStateBegan||gesture.state==UIGestureRecognizerStateChanged)
        [view setZoom:pinchStart*gesture.scale];
}
-(void)resetZoom:(UITapGestureRecognizer *)tap {
    (void)tap;if(view&&full)[view toggleExactWidth];
}
-(BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    (void)g;UIView *v=touch.view;
    while(v&&v!=view){if([v isKindOfClass:[UIControl class]])return NO;v=v.superview;}
    return YES;
}
-(void)restartAudio:(id)sender {
    (void)sender;
    [[NSNotificationCenter defaultCenter] postNotificationName:@"LabRestartAudio" object:nil];
    [self hideControls];
}
-(void)counts:(LabVideoStats *)out {
    @synchronized(self){out->presented=presented;out->dropped=dropped;}
}
-(void)clear {
    @synchronized(self) {
        [pending release];pending=nil;
        [self discardHeld];
        unsigned token=++epoch;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current;
            @synchronized(self){current=token==epoch;}
            if(current){
                pthread_mutex_lock(&diagnosticMutex);diagnostic.presentPts=diagnostic.presentTick=0;pthread_mutex_unlock(&diagnosticMutex);
                [self hideControls];
                if(view&&full)[[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationNone];
                [view removeFromSuperview];[view release];view=nil;full=NO;
                audioButton=nil;exitButton=nil;liveFPS=nil;liveSync=nil;fpsLabel=nil;
            }
        });
    }
}
-(void)close {
    @synchronized(self){closed=YES;}
    [self clear];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self cancelControlsTimer];
        [presentLink invalidate];[presentLink release];presentLink=nil;
        [presentTimer invalidate];[presentTimer release];presentTimer=nil;
    });
}
-(void)dealloc { [controlsTimer invalidate];[controlsTimer release];[pending release];for(unsigned i=0;i<heldCount;i++)[held[i].image release];[view release];[super dealloc]; }
@end

struct LabLiveVideo {
    lab_avc_config config;
    uint8_t *sampleBytes;
    unsigned width,height;
    unsigned configWidth,configHeight;
    unsigned decoded,errors,pixelWidth,pixelHeight;
    int waitingIDR;
    uint64_t sessionFrames,inputPts;
    uint64_t lastCopyTick,lastCropTick;
    double copyBudget;
    int inputLag,inputLagValid;
    unsigned catchup,lateFrames,earlyFrames;
    LabCropState cropState;
    unsigned cropWidth,cropHeight;
    unsigned presentationFPS;
    mach_timebase_info_data_t timebase;
    CFTypeRef session;
    CMFormatDescriptionRef fmt;
    CreateFn create; DecodeFn decode; WaitFn wait; InvalidateFn invalidate; FormatFn format;
    LabLiveSurface *surface;
    CVPixelBufferRef pixel;
    OSStatus callbackStatus;
};

static void Output(void *ctx,CFDictionaryRef info,OSStatus status,UInt32 flags,CVBufferRef image) {
    LabLiveVideo *v=ctx;
    (void)info;(void)flags;
    v->callbackStatus=status;
    if(v->pixel) { CVPixelBufferRelease(v->pixel); v->pixel=NULL; }
    if(!status && image) v->pixel=CVPixelBufferRetain((CVPixelBufferRef)image);
}
static void UpdateCrop(LabLiveVideo *v,const uint8_t *base,size_t stride,unsigned w,unsigned h,uint64_t now) {
    if(v->cropWidth!=w||v->cropHeight!=h){
        v->cropWidth=w;v->cropHeight=h;v->lastCropTick=0;
        memset(&v->cropState,0,sizeof(v->cropState));
    }
    if(v->lastCropTick&&v->timebase.denom&&
       (double)(now-v->lastCropTick)*v->timebase.numer/v->timebase.denom<500000000.0)return;
    v->lastCropTick=now;
    LabCropState *s=&v->cropState;
    LabInset found={0,0};
    int content=0;
    /* Once locked, use only the cheap hidden-edge check rather than
       redetecting all bars on every sampled scene. */
    if(s->active.x||s->active.y)content=lab_crop_has_content(base,stride,w,h,s->active);
    else if(!s->cooldown)found=lab_crop_detect(base,stride,w,h);
    lab_crop_update(s,found,content);
}
static unsigned ElapsedUs(LabLiveVideo *v,uint64_t start) {
    uint64_t end=mach_absolute_time();
    if(end<start||!v->timebase.denom)return 0;
    double us=(double)(end-start)*v->timebase.numer/v->timebase.denom/1000.0;
    return us>10000000.0?10000000:(unsigned)us;
}
static UIImage *ImageFromPixel(LabLiveVideo *v,CVPixelBufferRef p,uint64_t now) {
    if(!p || CVPixelBufferGetPixelFormatType(p)!=kCVPixelFormatType_32BGRA) return nil;
    if(CVPixelBufferLockBaseAddress(p,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess) return nil;
    size_t w=CVPixelBufferGetWidth(p),h=CVPixelBufferGetHeight(p),stride=CVPixelBufferGetBytesPerRow(p);
    void *base=CVPixelBufferGetBaseAddress(p);
    CFDataRef data=NULL;
    if(base && lab_live_size_allowed(w,h) && stride>=4*w && stride<=8192){
        UpdateCrop(v,base,stride,(unsigned)w,(unsigned)h,now);
        data=CFDataCreate(NULL,base,stride*h);
    }
    CVPixelBufferUnlockBaseAddress(p,kCVPixelBufferLock_ReadOnly);
    if(!data) return nil;
    CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGImageRef cg=(provider&&rgb)?CGImageCreate(w,h,8,32,stride,rgb,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,NULL,false,kCGRenderingIntentDefault):NULL;
    UIImage *im=cg?[UIImage imageWithCGImage:cg]:nil;
    if(cg)CGImageRelease(cg);
    if(rgb)CGColorSpaceRelease(rgb);
    if(provider)CGDataProviderRelease(provider);
    CFRelease(data);
    pthread_mutex_lock(&diagnosticMutex);
    diagnostic.copyBytes=diagnostic.sourceBytes=(unsigned)(stride*h);
    pthread_mutex_unlock(&diagnosticMutex);
    return im;
}
static void ResetSession(LabLiveVideo *v) {
    [v->surface discardHeld];
    if(v->session) {
        v->wait(v->session);
        v->invalidate(v->session); CFRelease(v->session); v->session=NULL;
    }
    if(v->fmt) { CFRelease(v->fmt); v->fmt=NULL; }
    if(v->pixel) { CVPixelBufferRelease(v->pixel); v->pixel=NULL; }
    v->waitingIDR=1;v->sessionFrames=0;v->lastCopyTick=v->lastCropTick=0;v->copyBudget=0;
    v->catchup=v->lateFrames=v->earlyFrames=0;
    pthread_mutex_lock(&diagnosticMutex);diagnostic.catchup=0;pthread_mutex_unlock(&diagnosticMutex);
    memset(&v->cropState,0,sizeof(v->cropState));v->cropWidth=v->cropHeight=0;
}
LabLiveVideo *lab_live_create(void) {
    LabLiveVideo *v=calloc(1,sizeof(*v));
    if(!v)return NULL;
    static void *vt=NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ vt=dlopen("/System/Library/PrivateFrameworks/VideoToolbox.framework/VideoToolbox",RTLD_LAZY|RTLD_LOCAL); });
    if(!vt){free(v);return NULL;}
    v->create=(CreateFn)dlsym(vt,"VTDecompressionSessionCreate");
    v->decode=(DecodeFn)dlsym(vt,"VTDecompressionSessionDecodeFrame");
    v->wait=(WaitFn)dlsym(vt,"VTDecompressionSessionWaitForAsynchronousFrames");
    v->invalidate=(InvalidateFn)dlsym(vt,"VTDecompressionSessionInvalidate");
    v->format=(FormatFn)dlsym(RTLD_DEFAULT,"FigVideoFormatDescriptionCreateWithSampleDescriptionExtensionAtom");
    if(!v->create||!v->decode||!v->wait||!v->invalidate||!v->format){free(v);return NULL;}
    v->sampleBytes=malloc(LAB_AVC_MAX_PACKET+65536);
    if(!v->sampleBytes){free(v);return NULL;}
    v->surface=[[LabLiveSurface alloc] init];
    v->waitingIDR=1;
    v->presentationFPS=20;
    mach_timebase_info(&v->timebase);
    return v;
}
void lab_live_set_pts(LabLiveVideo *v,uint64_t pts) { if(v)v->inputPts=pts; }
void lab_live_set_input_lag(LabLiveVideo *v,int lagMs,int valid) { if(v){v->inputLag=lagMs;v->inputLagValid=valid;} }
void lab_live_set_video_delay(LabLiveVideo *v,unsigned ms) { if(v)[v->surface setDelayMs:ms]; }
void lab_live_set_presentation_limit(LabLiveVideo *v,unsigned fps) {
    if(v&&fps>=10&&fps<=30){
        if(v->presentationFPS!=fps){v->copyBudget=0;v->lastCopyTick=0;}
        v->presentationFPS=fps;[v->surface setLocalFPS:fps];
    }
}
void lab_live_reset(LabLiveVideo *v,unsigned w,unsigned h) {
    if(!v)return;
    if(w&&h&&w==v->width&&h==v->height)return;
    lab_diag_event(LAB_RESET,0);
    ResetSession(v);
    memset(&v->config,0,sizeof(v->config));
    v->width=w;v->height=h;v->configWidth=0;v->configHeight=0;
    v->pixelWidth=0;v->pixelHeight=0;
    [v->surface clear];
}
void lab_live_flush(LabLiveVideo *v) {
    if(!v)return;
    lab_diag_event(LAB_FLUSH,0);
    ResetSession(v); /* retain dimensions and cached SPS/PPS until next IDR */
    [v->surface clear];
}
void lab_live_stats(LabLiveVideo *v,LabVideoStats *out) {
    if(!v||!out)return;
    memset(out,0,sizeof(*out));
    out->width=v->pixelWidth;out->height=v->pixelHeight;
    out->decoded=v->decoded;out->errors=v->errors;
    [v->surface counts:out];
}
static int SetupSession(LabLiveVideo *v) {
    uint8_t avcc[2*LAB_AVC_MAX_CONFIG+16];size_t n=0;
    if(lab_avc_make_config(&v->config,avcc,sizeof(avcc),&n))return -1;
    OSStatus status=v->format(NULL,kCMVideoCodecType_H264,v->configWidth,v->configHeight,0x61766343,avcc,n,NULL,&v->fmt);
    if(status||!v->fmt){lab_diag_vt(status?status:-10001,0);return -1;}
    NSDictionary *attrs=[NSDictionary dictionaryWithObjectsAndKeys:
       [NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA],(NSString *)kCVPixelBufferPixelFormatTypeKey,
       [NSNumber numberWithUnsignedInt:v->configWidth],(NSString *)kCVPixelBufferWidthKey,
       [NSNumber numberWithUnsignedInt:v->configHeight],(NSString *)kCVPixelBufferHeightKey,nil];
    OutputRecord cb={Output,v};
    status=v->create(NULL,v->fmt,NULL,(CFDictionaryRef)attrs,&cb,&v->session);
    if(status||!v->session){lab_diag_vt(status?status:-10002,0);return -1;}
    v->waitingIDR=0;return 0;
}
int lab_live_push(LabLiveVideo *v,const uint8_t *annexb,size_t length) {
    if(!v||!lab_live_size_allowed(v->width,v->height)){lab_diag_event(LAB_NODIMS,0);return -1;}
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    lab_avc_packet p;
    lab_diag_event(LAB_CONVERT,0);
    int result=lab_avc_convert(&v->config,annexb,length,v->sampleBytes,LAB_AVC_MAX_PACKET+65536,&p);
    if(result) goto done;
    if(p.config_changed||!v->configWidth||!v->configHeight){
        unsigned sw=0,sh=0;
        if(p.config_changed&&v->session){lab_diag_event(LAB_RESET,0);ResetSession(v);}
        int parsed=lab_avc_dimensions(&v->config,&sw,&sh);
        int tooLarge=!lab_live_size_allowed(sw,sh);
        lab_diag_sps(sw,sh,parsed,tooLarge);
        if(parsed||tooLarge){
            v->configWidth=0;v->configHeight=0;result=parsed?-11:-12;goto done;
        }
        v->configWidth=sw;v->configHeight=sh;
        lab_diag_format(sw,sh);
    }
    if(!p.has_vcl){lab_diag_event(LAB_EMPTY,0);goto done;}
    if(v->waitingIDR&&!p.keyframe){lab_diag_event(LAB_KEYWAIT,0);goto done;}
    if(!v->session){lab_diag_event(LAB_SETUP,0);if(SetupSession(v)){result=-2;goto failed;}}
    CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    size_t n=p.sample_len;
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,v->sampleBytes,n,kCFAllocatorNull,NULL,0,n,0,&block);
    if(!status)status=CMSampleBufferCreate(NULL,block,true,NULL,NULL,v->fmt,1,0,NULL,1,&n,&sample);
    v->callbackStatus=0;
    uint64_t decodeStart=mach_absolute_time();
    if(!status){
        lab_diag_event(LAB_DECODE,0);
        /* Legacy timing dictionary used by the on-device sequence fixture. */
        double t=(double)v->sessionFrames++/30.0;
        NSDictionary *timing=[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithDouble:t],@"VideoDisplay_TIME",
            [NSNumber numberWithDouble:t],@"VideoDisplay_DTS",
            [NSNumber numberWithDouble:t],@"VideoDisplay_PTS",nil];
        status=v->decode(v->session,sample,0,(CFDictionaryRef)timing,0);
        if(!status){lab_diag_event(LAB_WAIT,0);status=v->wait(v->session);}
    }
    unsigned decodeUs=ElapsedUs(v,decodeStart);
    pthread_mutex_lock(&diagnosticMutex);diagnostic.decodeUs=decodeUs;diagnostic.decodeTotalUs+=decodeUs;diagnostic.decodeSamples++;pthread_mutex_unlock(&diagnosticMutex);
    if(sample)CFRelease(sample);
    if(block)CFRelease(block);
    if(status||v->callbackStatus){lab_diag_vt(status,v->callbackStatus);result=-13;goto failed;}
    if(v->pixel) {
        /* Decode every reference picture. On large images, avoid copying
           BGRA frames faster than the presentation budget. */
        uint64_t now=mach_absolute_time();
        unsigned limit=v->presentationFPS;
        /* Reduce expensive BGRA/UI copies during a persistent backlog.
           Always decode reference pictures, never discard compressed input.
           Hysteresis prevents oscillation on individual timestamp spikes. */
        /* Keep existing 15/18/30 profiles unchanged. Only the explicit
           intermediate 20 FPS trial raises the large-frame copy ceiling. */
        if(limit>18&&v->presentationFPS!=20)limit=18;
        if(v->configWidth*v->configHeight>500000&&limit>15&&v->presentationFPS!=18&&v->presentationFPS!=20)limit=15;
        if(v->inputLagValid&&v->inputLag>200){
            v->earlyFrames=0;
            if(v->lateFrames<3)v->lateFrames++;
            if(v->lateFrames>=3&&!v->catchup){
                v->catchup=1;v->copyBudget=0;
                pthread_mutex_lock(&diagnosticMutex);diagnostic.catchupEntries++;pthread_mutex_unlock(&diagnosticMutex);
            }
        }else if(!v->inputLagValid||v->inputLag<80){
            v->lateFrames=0;
            if(v->earlyFrames<6)v->earlyFrames++;
            if(v->earlyFrames>=6&&v->catchup){v->catchup=0;v->copyBudget=0;}
        }else {v->lateFrames=v->earlyFrames=0;}
        if(v->catchup&&limit>8)limit=8;
        pthread_mutex_lock(&diagnosticMutex);diagnostic.catchup=v->catchup;diagnostic.copyFPS=limit;diagnostic.selectedFPS=v->presentationFPS;pthread_mutex_unlock(&diagnosticMutex);
        /* Accumulate time across skipped pictures. Allow modest arrival jitter,
           but cap credit at one frame and never catch up with a burst. */
        if(v->timebase.denom&&limit){
            double period=1000000000.0/limit;
            if(!v->lastCopyTick||now<v->lastCopyTick)v->copyBudget=period;
            else {
                double elapsed=(double)(now-v->lastCopyTick)*v->timebase.numer/v->timebase.denom;
                v->copyBudget+=elapsed;
                if(v->copyBudget>period*1.25)v->copyBudget=period*1.25;
            }
            v->lastCopyTick=now;
            if(v->copyBudget<period*0.75){
                CVPixelBufferRelease(v->pixel);v->pixel=NULL;
                v->decoded++;lab_diag_event(LAB_COPY_SKIP,0);
                if(v->catchup){pthread_mutex_lock(&diagnosticMutex);diagnostic.catchupSkips++;pthread_mutex_unlock(&diagnosticMutex);}
                goto done;
            }
            v->copyBudget-=period;
        }
        [v->surface probePixelOnce:v->pixel];
        lab_diag_event(LAB_COPY,0);
        uint64_t copyStart=mach_absolute_time();
        UIImage *im=ImageFromPixel(v,v->pixel,now);
        unsigned copyUs=ElapsedUs(v,copyStart);
        pthread_mutex_lock(&diagnosticMutex);diagnostic.copyUs=copyUs;diagnostic.copyTotalUs+=copyUs;diagnostic.copySamples++;pthread_mutex_unlock(&diagnosticMutex);
        CVPixelBufferRelease(v->pixel);v->pixel=NULL;
        if(im){lab_diag_event(LAB_IMAGE,0);v->decoded++;v->pixelWidth=(unsigned)im.size.width;v->pixelHeight=(unsigned)im.size.height;[v->surface submit:im inset:CGSizeMake(v->cropState.active.x,v->cropState.active.y) pts:v->inputPts];}
        else v->errors++;
    } else lab_diag_event(LAB_EMPTY,0);
    goto done;
failed:
    ResetSession(v);
done:
    if(result){lab_diag_event(LAB_BAD,result);if(result!=LAB_AVC_NO_CONFIG)v->errors++;}
    [pool drain];return result;
}
void lab_live_destroy(LabLiveVideo *v) {
    if(!v)return;
    ResetSession(v);
    [v->surface close];[v->surface release];
    free(v->sampleBytes);free(v);
}
