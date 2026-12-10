
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <stdint.h>
#include <mach/mach_time.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>

#include "LabSequenceFixture.h"

typedef struct {
    unsigned calls, frames;
    int32_t status;
    size_t width, height;
    uint32_t pixelFormat;
    BOOL show;
    CVPixelBufferRef pixel;
} LabFrameReport;
// Pre-public iOS VideoToolbox ABI, NOT the modern SDK callback ABI.
typedef void (*LabLegacyCallback)(void *, CFDictionaryRef, OSStatus, UInt32, CVBufferRef);
typedef struct { LabLegacyCallback callback; void *context; } LabLegacyRecord;
typedef OSStatus (*LabCreate)(CFAllocatorRef, CMFormatDescriptionRef, CFTypeRef, CFDictionaryRef, LabLegacyRecord *, CFTypeRef *);
typedef OSStatus (*LabDecode)(CFTypeRef, CMSampleBufferRef, uint32_t, CFDictionaryRef, uint32_t);
typedef OSStatus (*LabWait)(CFTypeRef);
typedef void (*LabInvalidate)(CFTypeRef);
typedef OSStatus (*LabFigFormat)(CFAllocatorRef, UInt32, UInt32, UInt32, UInt32, const UInt8 *, CFIndex, CFDictionaryRef, CMFormatDescriptionRef *);

static void LabOutput(void *context, CFDictionaryRef info, OSStatus status, UInt32 flags, CVBufferRef image)
{
    LabFrameReport *r=(LabFrameReport *)context;
    r->calls++;
    r->status=status;
    if (status==0 && image) {
        r->frames++;
        r->width=CVPixelBufferGetWidth((CVPixelBufferRef)image);
        r->height=CVPixelBufferGetHeight((CVPixelBufferRef)image);
        r->pixelFormat=CVPixelBufferGetPixelFormatType((CVPixelBufferRef)image);
        if (r->show) {
            if (r->pixel) CVPixelBufferRelease(r->pixel);
            r->pixel=CVPixelBufferRetain((CVPixelBufferRef)image);
        }
    }
}
static void LabStatus(NSMutableDictionary *out, NSString *key, OSStatus status)
{
    [out setObject:[NSNumber numberWithInt:status] forKey:key];
}

static double LabMonotonic(void)
{
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    return (double)mach_absolute_time() * ((double)t.numer / t.denom) / 1e9;
}
// Copy pixel data into owned CFData before releasing the CV buffer. Keep only
// one current image; no unbounded queue of decoded frames.
static UIImage *LabMakeImage(CVPixelBufferRef pixel)
{
    if (!pixel || CVPixelBufferGetPixelFormatType(pixel)!=kCVPixelFormatType_32BGRA)
        return nil;
    if (CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess)
        return nil;
    size_t w=CVPixelBufferGetWidth(pixel), h=CVPixelBufferGetHeight(pixel), stride=CVPixelBufferGetBytesPerRow(pixel);
    void *base=CVPixelBufferGetBaseAddress(pixel);
    CFDataRef data=NULL;
    if (base && w==640 && h==480 && stride>=w*4 && stride<=16384)
        data=CFDataCreate(NULL,(const UInt8 *)base,stride*h);
    CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
    if (!data) return nil;
    CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=NULL;
    if (provider && rgb)
        image=CGImageCreate(w,h,8,32,stride,rgb,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,NULL,false,kCGRenderingIntentDefault);
    UIImage *result=image ? [UIImage imageWithCGImage:image] : nil;
    if (image) CGImageRelease(image);
    if (rgb) CGColorSpaceRelease(rgb);
    if (provider) CGDataProviderRelease(provider);
    CFRelease(data);
    return result;
}
static UIImageView *LabCreateView(void)
{
    __block UIImageView *view=nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        UIWindow *window=[[UIApplication sharedApplication] keyWindow];
        if (!window || [UIApplication sharedApplication].applicationState!=UIApplicationStateActive) return;
        view=[[UIImageView alloc] initWithFrame:window.bounds];
        view.backgroundColor=[UIColor blackColor];
        view.contentMode=UIViewContentModeScaleAspectFit;
        view.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        view.userInteractionEnabled=NO;
        [window addSubview:view];
    });
    return view;
}
static BOOL LabPresent(UIImageView *view,UIImage *image)
{
    if (!view || !image) return NO;
    __block BOOL accepted=NO;
    dispatch_sync(dispatch_get_main_queue(), ^{
        if ([UIApplication sharedApplication].applicationState==UIApplicationStateActive && view.superview) {
            view.image=image;
            accepted=YES;
        }
    });
    return accepted;
}
static void LabRemoveView(UIImageView *view)
{
    if (!view) return;
    dispatch_sync(dispatch_get_main_queue(), ^{
        view.image=nil;
        [view removeFromSuperview];
        [view release];
    });
}

static NSDictionary *LabRunSequence(BOOL show)
{
    NSMutableDictionary *out=[NSMutableDictionary dictionary];
    [out setObject:@"05" forKey:@"revision"];
    [out setObject:[NSNumber numberWithBool:show] forKey:@"displayTest"];
    if (show && [NSThread isMainThread]) { [out setObject:@"Must run off main thread" forKey:@"error"]; return out; }
    [out setObject:@"synthetic moving 640x480 baseline H264, 60 frames at 30 fps" forKey:@"fixture"];
    [out setObject:[NSNumber numberWithBool:NO] forKey:@"decoded"];
    void *vt=dlopen("/System/Library/PrivateFrameworks/VideoToolbox.framework/VideoToolbox", RTLD_LAZY|RTLD_LOCAL);
    if (!vt) { [out setObject:@"VideoToolbox unavailable" forKey:@"error"]; return out; }
    LabCreate create=(LabCreate)dlsym(vt,"VTDecompressionSessionCreate");
    LabDecode decode=(LabDecode)dlsym(vt,"VTDecompressionSessionDecodeFrame");
    LabWait wait=(LabWait)dlsym(vt,"VTDecompressionSessionWaitForAsynchronousFrames");
    LabInvalidate invalidate=(LabInvalidate)dlsym(vt,"VTDecompressionSessionInvalidate");
    LabFigFormat fig=(LabFigFormat)dlsym(RTLD_DEFAULT,"FigVideoFormatDescriptionCreateWithSampleDescriptionExtensionAtom");
    [out setObject:[NSNumber numberWithBool:fig!=NULL] forKey:@"legacyFigFormat"];
    if (!create || !decode || !wait || !invalidate) { [out setObject:@"Required legacy symbols unavailable" forKey:@"error"]; return out; }
    CMFormatDescriptionRef fmt=NULL;
    CMBlockBufferRef block=NULL;
    CMSampleBufferRef sample=NULL;
    CFTypeRef session=NULL;
    OSStatus status=-1;
    LabFrameReport report={0};
    report.show=show;
    UIImageView *view=nil;
    unsigned presented=0;
    unsigned late=0;
    double displayStart=0;
    LabLegacyRecord callback={LabOutput,&report};
    NSDictionary *attrs=[NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA], (NSString *)kCVPixelBufferPixelFormatTypeKey,
        [NSNumber numberWithInt:640], (NSString *)kCVPixelBufferWidthKey,
        [NSNumber numberWithInt:480], (NSString *)kCVPixelBufferHeightKey,nil];
    unsigned submitted=0;
    CFAbsoluteTime started=0, elapsed=0;
    unsigned errors=0;
    if (fig) {
        status=fig(NULL,kCMVideoCodecType_H264,640,480,0x61766343,configBytes,sizeof(configBytes),NULL,&fmt);
        LabStatus(out,@"figFormatStatus",status);
    }
    if (!fmt || status) {
        if (fmt) { CFRelease(fmt); fmt=NULL; }
        NSData *avcc=[NSData dataWithBytes:configBytes length:sizeof(configBytes)];
        NSDictionary *ext=[NSDictionary dictionaryWithObject:[NSDictionary dictionaryWithObject:avcc forKey:@"avcC"] forKey:@"SampleDescriptionExtensionAtoms"];
        status=CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_H264,640,480,(CFDictionaryRef)ext,&fmt);
        LabStatus(out,@"fallbackFormatStatus",status);
    }
    if (status || !fmt) goto cleanup;
    status=create(NULL,fmt,NULL,(CFDictionaryRef)attrs,&callback,&session);
    LabStatus(out,@"sessionStatus",status);
    if (status || !session) goto cleanup;
    if (show) {
        view=LabCreateView();
        if (!view) { [out setObject:@"No active window" forKey:@"error"]; errors++; goto cleanup; }
    }
    started=CFAbsoluteTimeGetCurrent();
    displayStart=LabMonotonic();
    for (unsigned i=0;i<labFrameCount;i++) {
        size_t sampleSize=labSizes[i];
        status=CMBlockBufferCreateWithMemoryBlock(NULL,(void *)labFrames[i],sampleSize,kCFAllocatorNull,NULL,0,sampleSize,0,&block);
        LabStatus(out,@"blockStatus",status);
        if (status || !block) { errors++; break; }
        status=CMSampleBufferCreate(NULL,block,true,NULL,NULL,fmt,1,0,NULL,1,&sampleSize,&sample);
        LabStatus(out,@"sampleStatus",status);
        if (status || !sample) { errors++; break; }
        double t=(double)i/30.0;
        NSDictionary *frameTiming=[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithDouble:t], @"VideoDisplay_TIME",
            [NSNumber numberWithDouble:t], @"VideoDisplay_DTS",
            [NSNumber numberWithDouble:t], @"VideoDisplay_PTS",nil];
        status=decode(session,sample,0,(CFDictionaryRef)frameTiming,0);
        LabStatus(out,@"decodeStatus",status);
        if (status) { errors++; break; }
        submitted++;
        status=wait(session);
        LabStatus(out,@"waitStatus",status);
        if (status) { errors++; break; }
        CFRelease(sample); sample=NULL;
        CFRelease(block); block=NULL;
        if (report.status) { errors++; break; }
        if (show) {
            NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
            UIImage *image=LabMakeImage(report.pixel);
            if (report.pixel) { CVPixelBufferRelease(report.pixel); report.pixel=NULL; }
            double delay=displayStart+(double)i/30.0-LabMonotonic();
            if (delay>0) [NSThread sleepForTimeInterval:delay];
            else if (delay < -1.0/30.0) late++;
            BOOL ok=LabPresent(view,image);
            [pool drain];
            if (!ok) { errors++; break; }
            presented++;
        }
    }
    if (show && presented==labFrameCount) {
        double rest=displayStart+(double)labFrameCount/30.0-LabMonotonic();
        if (rest>0) [NSThread sleepForTimeInterval:rest];
    }
    elapsed=CFAbsoluteTimeGetCurrent()-started;

cleanup:
    if (session) { invalidate(session); CFRelease(session); }
    if (report.pixel) CVPixelBufferRelease(report.pixel);
    LabRemoveView(view);
    if (sample) CFRelease(sample);
    if (block) CFRelease(block);
    if (fmt) CFRelease(fmt);
    [out setObject:[NSNumber numberWithUnsignedInt:report.calls] forKey:@"callbacks"];
    [out setObject:[NSNumber numberWithUnsignedInt:report.frames] forKey:@"frames"];
    LabStatus(out,@"callbackStatus",report.status);
    [out setObject:[NSNumber numberWithUnsignedLong:report.width] forKey:@"width"];
    [out setObject:[NSNumber numberWithUnsignedLong:report.height] forKey:@"height"];
    [out setObject:[NSNumber numberWithUnsignedInt:report.pixelFormat] forKey:@"pixelFormat"];
    [out setObject:[NSNumber numberWithBool:(report.frames==labFrameCount && errors==0 && report.width==640 && report.height==480)] forKey:@"decoded"];
    [out setObject:[NSNumber numberWithUnsignedInt:submitted] forKey:@"submitted"];
    [out setObject:[NSNumber numberWithUnsignedInt:errors] forKey:@"errors"];
    [out setObject:[NSNumber numberWithDouble:elapsed] forKey:@"seconds"];
    [out setObject:[NSNumber numberWithDouble:(elapsed>0?report.frames/elapsed:0)] forKey:@"decodeFPS"];
    [out setObject:[NSNumber numberWithUnsignedInt:labFrameCount] forKey:@"expectedFrames"];
    [out setObject:[NSNumber numberWithUnsignedInt:presented] forKey:@"presentedToUIKit"];
    [out setObject:[NSNumber numberWithUnsignedInt:late] forKey:@"lateFrames"];
    [out setObject:[NSNumber numberWithDouble:(elapsed>0?presented/elapsed:0)] forKey:@"presentationFPS"];
    [out setObject:show ? @"UIKit image submissions, not measured LCD refresh; no AirPlay/network/audio." : @"Decoder throughput only." forKey:@"scope"];
    return out;
}
NSDictionary *LabSequenceSelfTest(void)
{
    static NSDictionary *cached=nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cached=[LabRunSequence(NO) copy]; });
    return cached;
}

NSDictionary *LabDisplaySelfTest(void)
{
    // Concurrent requests cannot allocate multiple display pipelines.
    static BOOL running=NO;
    @synchronized([UIApplication class]) {
        if (running) return [NSDictionary dictionaryWithObject:@"Display test already running" forKey:@"error"];
        running=YES;
    }
    NSDictionary *result=nil;
    @try { result=LabRunSequence(YES); }
    @finally { @synchronized([UIApplication class]) { running=NO; } }
    return result;
}
