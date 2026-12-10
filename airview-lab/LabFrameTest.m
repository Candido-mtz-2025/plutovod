
#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <stdint.h>

// One original, synthetic 64x64 baseline H.264 IDR generated with libx264.
// Not network input. AVCC uses four-byte NAL lengths.
static const uint8_t configBytes[] = {0x01,0x42,0xc0,0x0a,0xff,0xe1,0x00,0x16,0x67,0x42,0xc0,0x0a,0xdc,0x42,0x6c,0x04,0x40,0x00,0x00,0x03,0x00,0x40,0x00,0x00,0x03,0x00,0x83,0xc4,0x89,0xe0,0x01,0x00,0x05,0x68,0xce,0x0f,0x2c,0x80};
static const uint8_t sampleBytes[] = {0x00,0x00,0x00,0x20,0x65,0x88,0x84,0x04,0xbc,0x46,0x28,0x00,0x0a,0x8b,0xc7,0x00,0x01,0x28,0xd8,0xe0,0x00,0x2f,0xad,0x27,0x27,0x27,0x5d,0x75,0xd7,0x5d,0x75,0xd7,0x5d,0x75,0xd7,0x80};

typedef struct {
    unsigned calls, frames;
    int32_t status;
    size_t width, height;
    uint32_t pixelFormat;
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
    }
}
static void LabStatus(NSMutableDictionary *out, NSString *key, OSStatus status)
{
    [out setObject:[NSNumber numberWithInt:status] forKey:key];
}
static NSDictionary *LabRunFrame(void)
{
    NSMutableDictionary *out=[NSMutableDictionary dictionary];
    [out setObject:@"03" forKey:@"revision"];
    [out setObject:@"fixed synthetic H264 IDR 64x64, legacy iOS 5 ABI" forKey:@"fixture"];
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
    LabFrameReport report={0,0,0,0,0,0};
    LabLegacyRecord callback={LabOutput,&report};
    NSDictionary *attrs=[NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA], (NSString *)kCVPixelBufferPixelFormatTypeKey,
        [NSNumber numberWithInt:64], (NSString *)kCVPixelBufferWidthKey,
        [NSNumber numberWithInt:64], (NSString *)kCVPixelBufferHeightKey,nil];
    NSDictionary *timing=[NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithDouble:0], @"VideoDisplay_TIME",
        [NSNumber numberWithDouble:0], @"VideoDisplay_DTS",
        [NSNumber numberWithDouble:0], @"VideoDisplay_PTS",nil];
    size_t sampleSize=sizeof(sampleBytes);
    if (fig) {
        status=fig(NULL,kCMVideoCodecType_H264,64,64,0x61766343,configBytes,sizeof(configBytes),NULL,&fmt);
        LabStatus(out,@"figFormatStatus",status);
    }
    if (!fmt || status) {
        if (fmt) { CFRelease(fmt); fmt=NULL; }
        NSData *avcc=[NSData dataWithBytes:configBytes length:sizeof(configBytes)];
        NSDictionary *ext=[NSDictionary dictionaryWithObject:[NSDictionary dictionaryWithObject:avcc forKey:@"avcC"] forKey:@"SampleDescriptionExtensionAtoms"];
        status=CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_H264,64,64,(CFDictionaryRef)ext,&fmt);
        LabStatus(out,@"fallbackFormatStatus",status);
    }
    if (status || !fmt) goto cleanup;
    status=CMBlockBufferCreateWithMemoryBlock(NULL,(void *)sampleBytes,sizeof(sampleBytes),kCFAllocatorNull,NULL,0,sizeof(sampleBytes),0,&block);
    LabStatus(out,@"blockStatus",status);
    if (status || !block) goto cleanup;
    status=CMSampleBufferCreate(NULL,block,true,NULL,NULL,fmt,1,0,NULL,1,&sampleSize,&sample);
    LabStatus(out,@"sampleStatus",status);
    if (status || !sample) goto cleanup;
    status=create(NULL,fmt,NULL,(CFDictionaryRef)attrs,&callback,&session);
    LabStatus(out,@"sessionStatus",status);
    if (status || !session) goto cleanup;
    status=decode(session,sample,0,(CFDictionaryRef)timing,0);
    LabStatus(out,@"decodeStatus",status);
    if (!status) LabStatus(out,@"waitStatus",wait(session));
cleanup:
    if (session) { invalidate(session); CFRelease(session); }
    if (sample) CFRelease(sample);
    if (block) CFRelease(block);
    if (fmt) CFRelease(fmt);
    [out setObject:[NSNumber numberWithUnsignedInt:report.calls] forKey:@"callbacks"];
    [out setObject:[NSNumber numberWithUnsignedInt:report.frames] forKey:@"frames"];
    LabStatus(out,@"callbackStatus",report.status);
    [out setObject:[NSNumber numberWithUnsignedLong:report.width] forKey:@"width"];
    [out setObject:[NSNumber numberWithUnsignedLong:report.height] forKey:@"height"];
    [out setObject:[NSNumber numberWithUnsignedInt:report.pixelFormat] forKey:@"pixelFormat"];
    [out setObject:[NSNumber numberWithBool:(report.frames>0 && report.width==64 && report.height==64)] forKey:@"decoded"];
    [out setObject:@"Frame callback proves decoding only; hardware path and realtime speed not proven." forKey:@"scope"];
    return out;
}
NSDictionary *LabFrameSelfTest(void)
{
    static NSDictionary *cached=nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cached=[LabRunFrame() copy]; });
    return cached;
}
