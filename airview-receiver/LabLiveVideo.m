#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include "LabLiveVideo.h"
#include "avc_bridge.h"

typedef void (*OutputCB)(void *,CFDictionaryRef,OSStatus,UInt32,CVBufferRef);
typedef struct { OutputCB callback; void *context; } OutputRecord;
typedef OSStatus (*CreateFn)(CFAllocatorRef,CMFormatDescriptionRef,CFTypeRef,CFDictionaryRef,OutputRecord *,CFTypeRef *);
typedef OSStatus (*DecodeFn)(CFTypeRef,CMSampleBufferRef,uint32_t,CFDictionaryRef,uint32_t);
typedef OSStatus (*WaitFn)(CFTypeRef);
typedef void (*InvalidateFn)(CFTypeRef);
typedef OSStatus (*FormatFn)(CFAllocatorRef,UInt32,UInt32,UInt32,UInt32,const UInt8 *,CFIndex,CFDictionaryRef,CMFormatDescriptionRef *);

@interface LabLiveSurface : NSObject {
    UIImageView *view;
    UIImage *pending;
    NSTimer *presentTimer;
    BOOL timerRequested,closed,full;
    unsigned presented,dropped;
    unsigned epoch;
}
-(void)submit:(UIImage *)image;
-(void)presentTick:(NSTimer *)timer;
-(void)clear;
-(void)close;
-(void)toggleFull:(UITapGestureRecognizer *)tap;
-(void)counts:(LabVideoStats *)out;
@end
@implementation LabLiveSurface
-(void)submit:(UIImage *)image {
    @synchronized(self) {
        if(closed)return;
        if(pending)dropped++;
        [pending release];pending=[image retain];
        if(timerRequested)return;
        timerRequested=YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized(self) {
                if(closed)return;
                if(!presentTimer){
                    presentTimer=[[NSTimer timerWithTimeInterval:1.0/30.0 target:self selector:@selector(presentTick:) userInfo:nil repeats:YES] retain];
                    [[NSRunLoop mainRunLoop] addTimer:presentTimer forMode:NSRunLoopCommonModes];
                }
            }
        });
    }
}
-(void)presentTick:(NSTimer *)timer {
    (void)timer;
    UIImage *next=nil;
    unsigned token;
    @synchronized(self) {
        if(closed)return;
        token=epoch;next=pending;pending=nil; /* transfer ownership */
    }
    if(!next)return;
    BOOL current;
    @synchronized(self){current=!closed&&token==epoch;}
    if(current && [UIApplication sharedApplication].applicationState==UIApplicationStateActive){
        UIWindow *w=[[UIApplication sharedApplication] keyWindow];
        UIView *host=w.rootViewController.view;
        if(host){
            if(!view){
                CGRect area=host.bounds;area.origin.y+=184;area.size.height=MAX(0,area.size.height-184);
                view=[[UIImageView alloc] initWithFrame:area];
                view.backgroundColor=[UIColor blackColor];
                view.contentMode=UIViewContentModeScaleAspectFit;
                view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
                view.userInteractionEnabled=YES;
                UITapGestureRecognizer *tap=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleFull:)];
                [view addGestureRecognizer:tap];[tap release];
                [host addSubview:view];full=NO;
            }
            view.image=next;
            @synchronized(self){presented++;}
        }
    }
    [next release];
}
-(void)toggleFull:(UITapGestureRecognizer *)tap {
    (void)tap;
    if(!view.superview)return;
    full=!full;
    CGRect area=view.superview.bounds;
    if(!full){area.origin.y+=184;area.size.height=MAX(0,area.size.height-184);}
    /* Do not animate a large live texture or rebuild the decoder. */
    BOOL animations=[UIView areAnimationsEnabled];
    [UIView setAnimationsEnabled:NO];
    view.frame=area;
    [UIView setAnimationsEnabled:animations];
}
-(void)counts:(LabVideoStats *)out {
    @synchronized(self){out->presented=presented;out->dropped=dropped;}
}
-(void)clear {
    @synchronized(self) {
        [pending release];pending=nil;
        unsigned token=++epoch;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current;
            @synchronized(self){current=token==epoch;}
            if(current){[view removeFromSuperview];[view release];view=nil;}
        });
    }
}
-(void)close {
    @synchronized(self){closed=YES;}
    [self clear];
    dispatch_async(dispatch_get_main_queue(), ^{
        [presentTimer invalidate];[presentTimer release];presentTimer=nil;
    });
}
-(void)dealloc { [pending release];[view release];[super dealloc]; }
@end

struct LabLiveVideo {
    lab_avc_config config;
    uint8_t *sampleBytes;
    unsigned width,height;
    unsigned decoded,errors,pixelWidth,pixelHeight;
    int waitingIDR;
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
static UIImage *ImageFromPixel(CVPixelBufferRef p) {
    if(!p || CVPixelBufferGetPixelFormatType(p)!=kCVPixelFormatType_32BGRA) return nil;
    if(CVPixelBufferLockBaseAddress(p,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess) return nil;
    size_t w=CVPixelBufferGetWidth(p),h=CVPixelBufferGetHeight(p),stride=CVPixelBufferGetBytesPerRow(p);
    void *base=CVPixelBufferGetBaseAddress(p);
    CFDataRef data=NULL;
    if(base && w && h && w<=1280 && h<=1280 && w*h<=1280*720 && stride>=4*w && stride<=8192)
        data=CFDataCreate(NULL,base,stride*h);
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
    return im;
}
static void ResetSession(LabLiveVideo *v) {
    if(v->session) {
        v->wait(v->session);
        v->invalidate(v->session); CFRelease(v->session); v->session=NULL;
    }
    if(v->fmt) { CFRelease(v->fmt); v->fmt=NULL; }
    if(v->pixel) { CVPixelBufferRelease(v->pixel); v->pixel=NULL; }
    v->waitingIDR=1;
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
    return v;
}
void lab_live_reset(LabLiveVideo *v,unsigned w,unsigned h) {
    if(!v)return;
    if(w&&h&&w==v->width&&h==v->height)return;
    ResetSession(v);
    memset(&v->config,0,sizeof(v->config));
    v->width=w;v->height=h;
    v->pixelWidth=0;v->pixelHeight=0;
    [v->surface clear];
}
void lab_live_flush(LabLiveVideo *v) {
    if(!v)return;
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
    if(v->format(NULL,kCMVideoCodecType_H264,v->width,v->height,0x61766343,avcc,n,NULL,&v->fmt)||!v->fmt)return -1;
    NSDictionary *attrs=[NSDictionary dictionaryWithObjectsAndKeys:
       [NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA],(NSString *)kCVPixelBufferPixelFormatTypeKey,
       [NSNumber numberWithUnsignedInt:v->width],(NSString *)kCVPixelBufferWidthKey,
       [NSNumber numberWithUnsignedInt:v->height],(NSString *)kCVPixelBufferHeightKey,nil];
    OutputRecord cb={Output,v};
    if(v->create(NULL,v->fmt,NULL,(CFDictionaryRef)attrs,&cb,&v->session)||!v->session)return -1;
    v->waitingIDR=0;return 0;
}
int lab_live_push(LabLiveVideo *v,const uint8_t *annexb,size_t length) {
    if(!v||!v->width||!v->height||v->width>1280||v->height>1280||v->width*v->height>1280*720)return -1;
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    lab_avc_packet p;
    int result=lab_avc_convert(&v->config,annexb,length,v->sampleBytes,LAB_AVC_MAX_PACKET+65536,&p);
    if(result) goto done;
    if(p.config_changed)ResetSession(v);
    if(!p.has_vcl || (v->waitingIDR&&!p.keyframe))goto done;
    if(!v->session && SetupSession(v)){result=-2;goto failed;}
    CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    size_t n=p.sample_len;
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,v->sampleBytes,n,kCFAllocatorNull,NULL,0,n,0,&block);
    if(!status)status=CMSampleBufferCreate(NULL,block,true,NULL,NULL,v->fmt,1,0,NULL,1,&n,&sample);
    if(!status){
        v->callbackStatus=0;
        status=v->decode(v->session,sample,0,(CFDictionaryRef)[NSDictionary dictionary],0);
        if(!status)status=v->wait(v->session);
    }
    if(sample)CFRelease(sample);
    if(block)CFRelease(block);
    if(status||v->callbackStatus){result=-3;goto failed;}
    if(v->pixel) {
        UIImage *im=ImageFromPixel(v->pixel);
        CVPixelBufferRelease(v->pixel);v->pixel=NULL;
        if(im){v->decoded++;v->pixelWidth=(unsigned)im.size.width;v->pixelHeight=(unsigned)im.size.height;[v->surface submit:im];}
        else v->errors++;
    }
    goto done;
failed:
    ResetSession(v);
done:
    if(result && result!=LAB_AVC_NO_CONFIG)v->errors++;
    [pool drain];return result;
}
void lab_live_destroy(LabLiveVideo *v) {
    if(!v)return;
    ResetSession(v);
    [v->surface close];[v->surface release];
    free(v->sampleBytes);free(v);
}
