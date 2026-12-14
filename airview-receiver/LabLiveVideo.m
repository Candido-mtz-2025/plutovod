#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <QuartzCore/CADisplayLink.h>
#import <QuartzCore/CAEAGLLayer.h>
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
static double cbLastStart,cbLastEnd;
static uint64_t cbLastPts;
static unsigned cbActive;
static unsigned LabDurationUs(double seconds) {
    return seconds>=0.0&&seconds<=60.0?(unsigned)(seconds*1000000.0):0;
}
void lab_diag_cb_begin(double now,uint64_t pts) {
    pthread_mutex_lock(&diagnosticMutex);
    if(cbActive){
        diagnostic.cbOverlap++;
        cbLastStart=cbLastEnd=0;cbLastPts=0;
    }else{
        if(cbLastStart>0&&now>=cbLastStart&&now-cbLastStart<=2.0){
            diagnostic.cbGapSamples++;diagnostic.cbGapTotalUs+=LabDurationUs(now-cbLastStart);
            if(pts&&cbLastPts&&pts>cbLastPts&&pts-cbLastPts<=2000000000ULL){
                diagnostic.cbPtsSamples++;diagnostic.cbPtsTotalUs+=(pts-cbLastPts)/1000ULL;
            }
        }
        if(cbLastEnd>0&&now>=cbLastEnd&&now-cbLastEnd<=2.0){
            diagnostic.cbIdleSamples++;diagnostic.cbIdleTotalUs+=LabDurationUs(now-cbLastEnd);
        }
        cbLastStart=now;cbLastPts=pts;
    }
    cbActive++;
    pthread_mutex_unlock(&diagnosticMutex);
}
void lab_diag_cb_end(double now,double elapsed,double lockWait,double push) {
    pthread_mutex_lock(&diagnosticMutex);
    if(cbActive){
        cbActive--;
        if(!cbActive)cbLastEnd=now;
        if(elapsed>=0.0&&elapsed<=60.0){
            diagnostic.cbSamples++;diagnostic.cbTotalUs+=LabDurationUs(elapsed);
            diagnostic.cbLockTotalUs+=LabDurationUs(lockWait);
            diagnostic.cbPushTotalUs+=LabDurationUs(push);
        }
    }
    pthread_mutex_unlock(&diagnosticMutex);
}
/* Same texture-cache ABI validated by RX41 on the real iPad. */
typedef CVReturn (*LabGLCacheCreate)(CFAllocatorRef,CFDictionaryRef,EAGLContext *,CFDictionaryRef,CFTypeRef *);
typedef CVReturn (*LabGLTextureCreate)(CFAllocatorRef,CFTypeRef,CVImageBufferRef,CFDictionaryRef,GLenum,GLint,GLsizei,GLsizei,GLenum,GLenum,size_t,CFTypeRef *);
typedef GLuint (*LabGLTextureName)(CFTypeRef);
typedef GLenum (*LabGLTextureTarget)(CFTypeRef);
typedef void (*LabGLTextureCoords)(CFTypeRef,GLfloat *,GLfloat *,GLfloat *,GLfloat *);
typedef void (*LabGLCacheFlush)(CFTypeRef,CVOptionFlags);
void lab_diag_reset(void) {
    pthread_mutex_lock(&diagnosticMutex);memset(&diagnostic,0,sizeof(diagnostic));
    diagnostic.stage=LAB_IDLE;cbLastStart=cbLastEnd=0;cbLastPts=0;cbActive=0;
    pthread_mutex_unlock(&diagnosticMutex);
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

/* Main-thread-only renderer. One framebuffer, no retained decoder pixel
   after drawing; glFinish is deliberate for first-device lifetime safety. */
@interface LabGPUView : UIView {
    EAGLContext *context;
    CFTypeRef cache;
    LabGLTextureCreate makeTexture;
    LabGLTextureName textureName;
    LabGLTextureTarget textureTarget;
    LabGLTextureCoords textureCoords;
    LabGLCacheFlush flushCache;
    GLuint program,yuvProgram,framebuffer,colorbuffer;
    GLint yuvY,yuvUV,yuvMatrix;
    GLint sampler;
    GLint bw,bh;
    CGSize drawableSize;
}
-(int)drawPixel:(CVPixelBufferRef)pixel pictureRect:(CGRect)rect;
-(int)drawYUV:(CVPixelBufferRef)pixel pictureRect:(CGRect)rect;
@end
static GLuint LabShader(GLenum type,const char *source) {
    GLuint shader=glCreateShader(type);
    if(!shader)return 0;
    glShaderSource(shader,1,&source,NULL);glCompileShader(shader);
    GLint ok=0;glGetShaderiv(shader,GL_COMPILE_STATUS,&ok);
    if(!ok){glDeleteShader(shader);return 0;}
    return shader;
}
@implementation LabGPUView
+(Class)layerClass {return [CAEAGLLayer class];}
-(id)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])){
        self.opaque=YES;self.userInteractionEnabled=NO;
        self.contentScaleFactor=1.0;
        CAEAGLLayer *layer=(CAEAGLLayer *)self.layer;
        layer.opaque=YES;
        layer.drawableProperties=[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithBool:NO],kEAGLDrawablePropertyRetainedBacking,
            kEAGLColorFormatRGBA8,kEAGLDrawablePropertyColorFormat,nil];
    }
    return self;
}
-(int)prepare {
    if(program&&cache)return 0;
    LabGLCacheCreate create=(LabGLCacheCreate)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureCacheCreate");
    makeTexture=(LabGLTextureCreate)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureCacheCreateTextureFromImage");
    textureName=(LabGLTextureName)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureGetName");
    textureTarget=(LabGLTextureTarget)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureGetTarget");
    textureCoords=(LabGLTextureCoords)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureGetCleanTexCoords");
    flushCache=(LabGLCacheFlush)dlsym(RTLD_DEFAULT,"CVOpenGLESTextureCacheFlush");
    if(!create||!makeTexture||!textureName||!textureTarget||!textureCoords||!flushCache)return -11001;
    int status=create(kCFAllocatorDefault,NULL,context,NULL,&cache);
    if(status||!cache)return status?status:-11002;
    GLuint vs=LabShader(GL_VERTEX_SHADER,"attribute vec2 position;attribute vec2 texcoord;varying mediump vec2 uv;void main(){gl_Position=vec4(position,0.0,1.0);uv=texcoord;}");
    GLuint fs=LabShader(GL_FRAGMENT_SHADER,"precision mediump float;varying mediump vec2 uv;uniform sampler2D picture;void main(){gl_FragColor=vec4(texture2D(picture,uv).rgb,1.0);}");
    if(!vs||!fs){if(vs)glDeleteShader(vs);if(fs)glDeleteShader(fs);return -11003;}
    program=glCreateProgram();
    if(program){glAttachShader(program,vs);glAttachShader(program,fs);glBindAttribLocation(program,0,"position");glBindAttribLocation(program,1,"texcoord");glLinkProgram(program);}
    glDeleteShader(vs);glDeleteShader(fs);
    GLint ok=0;if(program)glGetProgramiv(program,GL_LINK_STATUS,&ok);
    if(!ok)return -11004;
    sampler=glGetUniformLocation(program,"picture");
    return sampler>=0?0:-11005;
}
-(int)prepareDrawable {
    CGSize size=self.bounds.size;
    if(size.width<1||size.height<1)return -11006;
    if(framebuffer&&CGSizeEqualToSize(size,drawableSize))return 0;
    if(framebuffer)glDeleteFramebuffers(1,&framebuffer);
    if(colorbuffer)glDeleteRenderbuffers(1,&colorbuffer);
    framebuffer=colorbuffer=0;drawableSize=CGSizeZero;
    glGenFramebuffers(1,&framebuffer);glGenRenderbuffers(1,&colorbuffer);
    glBindFramebuffer(GL_FRAMEBUFFER,framebuffer);
    glBindRenderbuffer(GL_RENDERBUFFER,colorbuffer);
    if(![context renderbufferStorage:GL_RENDERBUFFER fromDrawable:(CAEAGLLayer *)self.layer])return -11007;
    glFramebufferRenderbuffer(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_RENDERBUFFER,colorbuffer);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER,GL_RENDERBUFFER_WIDTH,&bw);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER,GL_RENDERBUFFER_HEIGHT,&bh);
    if(bw<1||bh<1||glCheckFramebufferStatus(GL_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE)return -11008;
    drawableSize=size;return 0;
}
/* RX53: video-range NV12 only. No CPU conversion or extra retained surfaces.
   Two independent clean texture coordinates; retain input until glFinish. */
-(int)drawYUV:(CVPixelBufferRef)pixel pictureRect:(CGRect)rect {
    if(CVPixelBufferGetPlaneCount(pixel)!=2)return -11301;
    EAGLContext *previous=[[EAGLContext currentContext] retain];
    if(!context)context=[[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    int status=-11302;
    CFTypeRef texY=NULL,texUV=NULL;
    double textureSec=0,finishSec=0,presentSec=0,flushSec=0;
    if(context&&[EAGLContext setCurrentContext:context]){
        status=[self prepare];
        if(!status)status=[self prepareDrawable];
        if(!status&&!yuvProgram){
            GLuint vs=LabShader(GL_VERTEX_SHADER,"attribute vec2 position;attribute vec2 texcoord;attribute vec2 chromacoord;varying mediump vec2 uv;varying mediump vec2 cuv;void main(){gl_Position=vec4(position,0.0,1.0);uv=texcoord;cuv=chromacoord;}");
            GLuint fs=LabShader(GL_FRAGMENT_SHADER,"precision mediump float;varying mediump vec2 uv;varying mediump vec2 cuv;uniform sampler2D planeY;uniform sampler2D planeUV;uniform mat3 conversion;void main(){float y=texture2D(planeY,uv).r-16.0/255.0;vec2 c=texture2D(planeUV,cuv).ra-vec2(128.0/255.0);gl_FragColor=vec4(clamp(conversion*vec3(y,c),0.0,1.0),1.0);}");
            GLint ok=0;
            if(vs&&fs){yuvProgram=glCreateProgram();if(yuvProgram){glAttachShader(yuvProgram,vs);glAttachShader(yuvProgram,fs);glBindAttribLocation(yuvProgram,0,"position");glBindAttribLocation(yuvProgram,1,"texcoord");glBindAttribLocation(yuvProgram,2,"chromacoord");glLinkProgram(yuvProgram);glGetProgramiv(yuvProgram,GL_LINK_STATUS,&ok);}}
            if(vs)glDeleteShader(vs);if(fs)glDeleteShader(fs);
            if(ok){yuvY=glGetUniformLocation(yuvProgram,"planeY");yuvUV=glGetUniformLocation(yuvProgram,"planeUV");yuvMatrix=glGetUniformLocation(yuvProgram,"conversion");}
            if(!ok||yuvY<0||yuvUV<0||yuvMatrix<0){if(yuvProgram)glDeleteProgram(yuvProgram);yuvProgram=0;status=-11303;}
        }
        double stageStart=CACurrentMediaTime();
        if(!status)status=makeTexture(kCFAllocatorDefault,cache,pixel,NULL,GL_TEXTURE_2D,GL_LUMINANCE,(GLsizei)CVPixelBufferGetWidthOfPlane(pixel,0),(GLsizei)CVPixelBufferGetHeightOfPlane(pixel,0),GL_LUMINANCE,GL_UNSIGNED_BYTE,0,&texY);
        if(!status&&texY)status=makeTexture(kCFAllocatorDefault,cache,pixel,NULL,GL_TEXTURE_2D,GL_LUMINANCE_ALPHA,(GLsizei)CVPixelBufferGetWidthOfPlane(pixel,1),(GLsizei)CVPixelBufferGetHeightOfPlane(pixel,1),GL_LUMINANCE_ALPHA,GL_UNSIGNED_BYTE,1,&texUV);
        textureSec=CACurrentMediaTime()-stageStart;
        if(!status&&(!texY||!texUV||!textureName(texY)||!textureName(texUV)||textureTarget(texY)!=GL_TEXTURE_2D||textureTarget(texUV)!=GL_TEXTURE_2D))status=-11304;
        if(!status){
            GLfloat ll[2],lr[2],ur[2],ul[2],cl[2],cr[2],ct[2],cu[2];textureCoords(texY,ll,lr,ur,ul);textureCoords(texUV,cl,cr,ct,cu);
            GLfloat x0=2.0*CGRectGetMinX(rect)/drawableSize.width-1.0,x1=2.0*CGRectGetMaxX(rect)/drawableSize.width-1.0;
            GLfloat y0=1.0-2.0*CGRectGetMaxY(rect)/drawableSize.height,y1=1.0-2.0*CGRectGetMinY(rect)/drawableSize.height;
            GLfloat pos[]={x0,y0,x1,y0,x0,y1,x1,y1};
            GLfloat uv[]={ll[0],ll[1],lr[0],lr[1],ul[0],ul[1],ur[0],ur[1]};
            GLfloat chroma[]={cl[0],cl[1],cr[0],cr[1],cu[0],cu[1],ct[0],ct[1]};
            const GLfloat m709[]={1.1644f,1.1644f,1.1644f,0.0f,-0.2132f,2.1124f,1.7927f,-0.5329f,0.0f};
            const GLfloat m601[]={1.1644f,1.1644f,1.1644f,0.0f,-0.3918f,2.0172f,1.5960f,-0.8130f,0.0f};
            CFTypeRef matrix=CVBufferGetAttachment(pixel,kCVImageBufferYCbCrMatrixKey,NULL);
            BOOL use601=matrix?CFEqual(matrix,kCVImageBufferYCbCrMatrix_ITU_R_601_4):MIN(CVPixelBufferGetWidth(pixel),CVPixelBufferGetHeight(pixel))<=576;
            glBindFramebuffer(GL_FRAMEBUFFER,framebuffer);glViewport(0,0,bw,bh);
            glDisable(GL_BLEND);glDisable(GL_DEPTH_TEST);glClearColor(0,0,0,1);glClear(GL_COLOR_BUFFER_BIT);
            glUseProgram(yuvProgram);
            GLuint names[]={textureName(texY),textureName(texUV)};
            for(unsigned i=0;i<2;i++){glActiveTexture(GL_TEXTURE0+i);glBindTexture(GL_TEXTURE_2D,names[i]);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);}
            glUniform1i(yuvY,0);glUniform1i(yuvUV,1);glUniformMatrix3fv(yuvMatrix,1,GL_FALSE,use601?m601:m709);
            glBindBuffer(GL_ARRAY_BUFFER,0);glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);glEnableVertexAttribArray(2);
            glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,0,pos);glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,0,uv);glVertexAttribPointer(2,2,GL_FLOAT,GL_FALSE,0,chroma);
            glDrawArrays(GL_TRIANGLE_STRIP,0,4);
            stageStart=CACurrentMediaTime();glFinish();finishSec=CACurrentMediaTime()-stageStart;
            GLenum error=glGetError();if(error)status=-(int)error;
            glDisableVertexAttribArray(0);glDisableVertexAttribArray(1);glDisableVertexAttribArray(2);
            glActiveTexture(GL_TEXTURE1);glBindTexture(GL_TEXTURE_2D,0);glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,0);
            glBindRenderbuffer(GL_RENDERBUFFER,colorbuffer);
            stageStart=CACurrentMediaTime();if(!status&&![context presentRenderbuffer:GL_RENDERBUFFER])status=-11305;presentSec=CACurrentMediaTime()-stageStart;
        }
        stageStart=CACurrentMediaTime();if(texY)CFRelease(texY);if(texUV)CFRelease(texUV);if(cache&&flushCache)flushCache(cache,0);flushSec=CACurrentMediaTime()-stageStart;
    }
    [EAGLContext setCurrentContext:previous];[previous release];
    if(!status){pthread_mutex_lock(&diagnosticMutex);diagnostic.gpuStageSamples++;diagnostic.gpuTextureTotalUs+=LabDurationUs(textureSec);diagnostic.gpuFinishTotalUs+=LabDurationUs(finishSec);diagnostic.gpuPresentTotalUs+=LabDurationUs(presentSec);diagnostic.gpuFlushTotalUs+=LabDurationUs(flushSec);pthread_mutex_unlock(&diagnosticMutex);}
    return status;
}
-(int)drawPixel:(CVPixelBufferRef)pixel pictureRect:(CGRect)rect {
    if(CVPixelBufferGetPixelFormatType(pixel)==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)return [self drawYUV:pixel pictureRect:rect];
    EAGLContext *previous=[[EAGLContext currentContext] retain];
    if(!context)context=[[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    int status=-11009;
    CFTypeRef tex=NULL;
    double textureSec=0,finishSec=0,presentSec=0,flushSec=0;
    if(context&&[EAGLContext setCurrentContext:context]){
        status=[self prepare];
        if(!status)status=[self prepareDrawable];
        double stageStart=CACurrentMediaTime();
        if(!status)status=makeTexture(kCFAllocatorDefault,cache,pixel,NULL,GL_TEXTURE_2D,GL_RGBA,
            (GLsizei)CVPixelBufferGetWidth(pixel),(GLsizei)CVPixelBufferGetHeight(pixel),
            GL_BGRA,GL_UNSIGNED_BYTE,0,&tex);
        textureSec=CACurrentMediaTime()-stageStart;
        if(!status&&!tex)status=-11010;
        if(!status){
            GLuint name=textureName(tex);
            if(!name||textureTarget(tex)!=GL_TEXTURE_2D)status=-11011;
            else {
                GLfloat ll[2],lr[2],ur[2],ul[2];textureCoords(tex,ll,lr,ur,ul);
                GLfloat x0=2.0*CGRectGetMinX(rect)/drawableSize.width-1.0;
                GLfloat x1=2.0*CGRectGetMaxX(rect)/drawableSize.width-1.0;
                GLfloat y0=1.0-2.0*CGRectGetMaxY(rect)/drawableSize.height;
                GLfloat y1=1.0-2.0*CGRectGetMinY(rect)/drawableSize.height;
                GLfloat pos[]={x0,y0,x1,y0,x0,y1,x1,y1};
                GLfloat uv[]={ll[0],ll[1],lr[0],lr[1],ul[0],ul[1],ur[0],ur[1]};
                glBindFramebuffer(GL_FRAMEBUFFER,framebuffer);glViewport(0,0,bw,bh);
                glDisable(GL_BLEND);glDisable(GL_DEPTH_TEST);glClearColor(0,0,0,1);glClear(GL_COLOR_BUFFER_BIT);
                glUseProgram(program);glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_2D,name);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);
                glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
                glUniform1i(sampler,0);glBindBuffer(GL_ARRAY_BUFFER,0);
                glEnableVertexAttribArray(0);glEnableVertexAttribArray(1);
                glVertexAttribPointer(0,2,GL_FLOAT,GL_FALSE,0,pos);glVertexAttribPointer(1,2,GL_FLOAT,GL_FALSE,0,uv);
                glDrawArrays(GL_TRIANGLE_STRIP,0,4);
                stageStart=CACurrentMediaTime();
                glFinish(); /* ensure IOSurface is no longer sampled before releasing pixel */
                finishSec=CACurrentMediaTime()-stageStart;
                GLenum error=glGetError();if(error)status=-(int)error;
                glDisableVertexAttribArray(0);glDisableVertexAttribArray(1);glBindTexture(GL_TEXTURE_2D,0);
                glBindRenderbuffer(GL_RENDERBUFFER,colorbuffer);
                stageStart=CACurrentMediaTime();
                if(!status&&![context presentRenderbuffer:GL_RENDERBUFFER])status=-11012;
                presentSec=CACurrentMediaTime()-stageStart;
            }
        }
        stageStart=CACurrentMediaTime();
        if(tex)CFRelease(tex);
        if(cache&&flushCache)flushCache(cache,0);
        flushSec=CACurrentMediaTime()-stageStart;
    }
    [EAGLContext setCurrentContext:previous];[previous release];
    if(!status){
        pthread_mutex_lock(&diagnosticMutex);
        diagnostic.gpuStageSamples++;
        diagnostic.gpuTextureTotalUs+=LabDurationUs(textureSec);
        diagnostic.gpuFinishTotalUs+=LabDurationUs(finishSec);
        diagnostic.gpuPresentTotalUs+=LabDurationUs(presentSec);
        diagnostic.gpuFlushTotalUs+=LabDurationUs(flushSec);
        pthread_mutex_unlock(&diagnosticMutex);
    }
    return status;
}
-(void)dealloc {
    EAGLContext *previous=[[EAGLContext currentContext] retain];
    if(context&&[EAGLContext setCurrentContext:context]){
        glFinish();
        if(cache){if(flushCache)flushCache(cache,0);CFRelease(cache);cache=NULL;}
        if(program)glDeleteProgram(program);
        if(yuvProgram)glDeleteProgram(yuvProgram);
        if(framebuffer)glDeleteFramebuffers(1,&framebuffer);
        if(colorbuffer)glDeleteRenderbuffers(1,&colorbuffer);
    }
    if(cache)CFRelease(cache);
    [EAGLContext setCurrentContext:previous==context?nil:previous];
    [previous release];[context release];[super dealloc];
}
@end
/* A clipped viewport keeps zoom and rotation in UIKit, not in the decoder. */
@interface LabZoomViewport : UIView {
    UIImageView *imageView;
    LabGPUView *gpuView;
    CGFloat zoom;
    BOOL exactWidth,fullScreen;
    CGSize inset,imageSize;
}
-(void)setPicture:(UIImage *)image inset:(CGSize)value;
-(int)setPixel:(CVPixelBufferRef)pixel inset:(CGSize)value;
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
    imageView.hidden=NO;imageView.image=image;
    if(gpuView){[gpuView removeFromSuperview];[gpuView release];gpuView=nil;}
}
-(int)setPixel:(CVPixelBufferRef)pixel inset:(CGSize)value {
    CGSize incoming=CGSizeMake(CVPixelBufferGetWidth(pixel),CVPixelBufferGetHeight(pixel));
    if(!CGSizeEqualToSize(imageSize,incoming)||!CGSizeEqualToSize(inset,value)){
        imageSize=incoming;inset=value;[self setNeedsLayout];
    }
    [self layoutIfNeeded];
    if(!gpuView){
        gpuView=[[LabGPUView alloc] initWithFrame:self.bounds];
        gpuView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
        [self insertSubview:gpuView atIndex:0];
    }
    int status=[gpuView drawPixel:pixel pictureRect:imageView.frame];
    if(!status){imageView.hidden=YES;imageView.image=nil;}
    return status;
}
-(void)setZoom:(CGFloat)value { zoom=MAX(1.0,MIN(3.0,value));[self setNeedsLayout]; }
-(void)setFullScreen:(BOOL)value { fullScreen=value;exactWidth=NO;[self setNeedsLayout]; }
-(void)toggleExactWidth { if(fullScreen&&self.bounds.size.width>self.bounds.size.height)exactWidth=!exactWidth;else exactWidth=NO;zoom=1.0;[self setNeedsLayout]; }
-(CGFloat)zoom { return zoom; }
-(void)dealloc { [gpuView release];[imageView release];[super dealloc]; }
@end
/* At most three queued frames, plus one main-thread in-flight frame.
   Never duplicate a GPU pixel into a UIImage for the delay. */
typedef struct { UIImage *image; CGSize inset; uint64_t pts,tick; CVPixelBufferRef pixel; } LabHeldImage;
static void LabReleaseHeld(LabHeldImage f) {
    [f.image release];if(f.pixel)CVPixelBufferRelease(f.pixel);
}
@interface LabLiveSurface : NSObject <UIGestureRecognizerDelegate> {
    LabZoomViewport *view;
    CGFloat pinchStart;
    UIButton *audioButton,*exitButton,*gpuButton,*paceButton,*advancedButton;
    BOOL advancedVisible,fullHDTrial;
    UISegmentedControl *liveFPS,*liveSync;
    UILabel *fpsLabel;
    unsigned selectedFPS,fpsBaseCount;
    CFAbsoluteTime fpsBaseTime;
    NSTimer *controlsTimer;
    UIImage *pending;
    CVPixelBufferRef pendingPixel;
    CGSize pendingInset;
    uint64_t pendingPts;
    LabHeldImage held[3];
    unsigned heldCount,delayMs;
    mach_timebase_info_data_t holdTimebase;
    NSTimer *presentTimer;
    CADisplayLink *presentLink;
    mach_timebase_info_data_t presentTimebase;
    BOOL timerRequested,closed,full,gpuDisabled,gpuManualCPU,paceEnabled;
    CFTimeInterval lastGPUVsync;
    unsigned presented,dropped;
    unsigned epoch;
}
-(void)submit:(UIImage *)image inset:(CGSize)value pts:(uint64_t)pts;
-(BOOL)wantsGPU;
-(BOOL)submitPixel:(CVPixelBufferRef)pixel inset:(CGSize)value pts:(uint64_t)pts;
-(void)ensureDriver;
-(void)toggleGPU:(id)sender;
-(void)togglePace:(id)sender;
-(void)toggleAdvanced:(id)sender;
-(void)setFullHDTrial:(BOOL)enabled;
-(void)enableDefaultPace;
-(void)presentTick:(id)timer;
-(void)setDelayMs:(unsigned)ms;
-(void)setLocalFPS:(unsigned)fps;
-(void)changeLocalFPS:(id)sender;
-(void)changeLocalSync:(id)sender;
-(void)updateFPSLabel;
-(void)discardHeld;
-(void)appendHeld:(LabHeldImage)frame;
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
-(BOOL)wantsGPU {
    @synchronized(self){return !closed&&!gpuDisabled&&!gpuManualCPU&&delayMs<=60&&(!delayMs||holdTimebase.denom);}
}
-(BOOL)submitPixel:(CVPixelBufferRef)pixel inset:(CGSize)value pts:(uint64_t)pts {
    @synchronized(self){
        if(!pixel||closed||gpuDisabled||gpuManualCPU||delayMs>60||(delayMs&&!holdTimebase.denom))return NO;
        if(delayMs){
            if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;dropped++;}
            if(pending){[pending release];pending=nil;dropped++;}
            [self appendHeld:(LabHeldImage){nil,value,pts,mach_absolute_time(),CVPixelBufferRetain(pixel)}];
        }else{
            if(pendingPixel){CVPixelBufferRelease(pendingPixel);dropped++;pthread_mutex_lock(&diagnosticMutex);diagnostic.pendingReplace++;pthread_mutex_unlock(&diagnosticMutex);}
            if(pending){[pending release];pending=nil;dropped++;}
            pendingPixel=CVPixelBufferRetain(pixel);pendingInset=value;pendingPts=pts;
        }
        [self ensureDriver];return YES;
    }
}
-(void)setFullHDTrial:(BOOL)enabled { @synchronized(self){fullHDTrial=enabled;} }
-(void)enableDefaultPace { @synchronized(self){paceEnabled=YES;pthread_mutex_lock(&diagnosticMutex);diagnostic.paceEnabled=1;pthread_mutex_unlock(&diagnosticMutex);} }
-(void)toggleAdvanced:(id)sender { (void)sender;advancedVisible=!advancedVisible;[self showControls]; }
-(void)toggleGPU:(id)sender {
    (void)sender;if(fullHDTrial)return;
    @synchronized(self){
        if(!gpuDisabled)gpuManualCPU=!gpuManualCPU;
        lastGPUVsync=0;
        if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;dropped++;}
        if(pending){[pending release];pending=nil;dropped++;}
        dropped+=heldCount;[self discardHeld];
    }
    [self showControls];
}
-(void)togglePace:(id)sender {
    (void)sender;
    @synchronized(self){
        if(selectedFPS==30&&!gpuDisabled&&!gpuManualCPU&&delayMs<=60){
            paceEnabled=!paceEnabled;lastGPUVsync=0;
            pthread_mutex_lock(&diagnosticMutex);diagnostic.paceEnabled=paceEnabled?1:0;pthread_mutex_unlock(&diagnosticMutex);
        }
    }
    [self showControls];
}
-(void)setLocalFPS:(unsigned)fps {
    @synchronized(self){if(selectedFPS!=fps)lastGPUVsync=0;selectedFPS=fps;}
}
-(void)changeLocalFPS:(id)sender {
    (void)sender;
    NSInteger i=liveFPS.selectedSegmentIndex;
    if(i<0||i>4)return;
    const unsigned rates[]={15,18,20,24,30};
    [[NSNotificationCenter defaultCenter] postNotificationName:@"LabLiveFPS" object:[NSNumber numberWithUnsignedInt:rates[i]]];
    [self showControls];
}
-(void)changeLocalSync:(id)sender {
    (void)sender;
    NSInteger i=liveSync.selectedSegmentIndex;
    if(i<0||i>2)return;
    const unsigned delays[]={0,30,60};
    [[NSNotificationCenter defaultCenter] postNotificationName:@"LabLiveSync" object:[NSNumber numberWithUnsignedInt:delays[i]]];
    [self showControls];
}
-(void)updateFPSLabel {
    if(!fpsLabel||fpsLabel.hidden)return;
    CFTimeInterval now=CACurrentMediaTime();
    double elapsed=now-fpsBaseTime;
    if(elapsed<1.0)return;
    unsigned count;@synchronized(self){count=presented;}
    fpsLabel.text=[NSString stringWithFormat:@"Exibidos: %.1f FPS",count>=fpsBaseCount?(count-fpsBaseCount)/elapsed:0.0];
    fpsBaseCount=count;fpsBaseTime=now;
}
-(void)setDelayMs:(unsigned)ms {
    @synchronized(self){
        unsigned selected=fullHDTrial?0:((ms==30||ms==60||ms==120)?ms:0);
        if(selected==delayMs)return;
        /* A live adjustment discards only unpresented images. Do not
           reset the decoder, disconnect the sender or restart audio. */
        if(pending){[pending release];pending=nil;dropped++;}
        if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;dropped++;}
        dropped+=heldCount;
        [self discardHeld];
        delayMs=selected;lastGPUVsync=0;mach_timebase_info(&holdTimebase);
        pthread_mutex_lock(&diagnosticMutex);
        diagnostic.videoDelay=delayMs;diagnostic.videoHoldMs=0;diagnostic.videoQueue=0;
        pthread_mutex_unlock(&diagnosticMutex);
    }
}
-(void)discardHeld {
    @synchronized(self){
        for(unsigned i=0;i<heldCount;i++)LabReleaseHeld(held[i]);
        heldCount=0;memset(held,0,sizeof(held));
        pthread_mutex_lock(&diagnosticMutex);diagnostic.videoQueue=0;diagnostic.videoHoldMs=0;diagnostic.gpuHoldQueue=0;diagnostic.gpuHoldMs=0;pthread_mutex_unlock(&diagnosticMutex);
    }
}
/* Caller owns frame and holds surface lock; transfer ownership into queue. */
-(void)appendHeld:(LabHeldImage)frame {
    if(heldCount==3){
        LabReleaseHeld(held[0]);held[0]=held[1];held[1]=held[2];heldCount--;dropped++;
        pthread_mutex_lock(&diagnosticMutex);
        diagnostic.videoOverflow++;if(frame.pixel)diagnostic.gpuHoldOverflow++;
        pthread_mutex_unlock(&diagnosticMutex);
    }
    held[heldCount++]=frame;
    pthread_mutex_lock(&diagnosticMutex);
    diagnostic.videoDelay=delayMs;diagnostic.videoQueue=heldCount;
    unsigned pixels=0;for(unsigned i=0;i<heldCount;i++)if(held[i].pixel)pixels++;
    diagnostic.gpuHoldQueue=pixels;
    if(pixels>diagnostic.gpuHoldPeak)diagnostic.gpuHoldPeak=pixels;
    pthread_mutex_unlock(&diagnosticMutex);
}
-(void)submit:(UIImage *)image inset:(CGSize)value pts:(uint64_t)pts {
    @synchronized(self) {
        if(closed)return;
        if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;dropped++;}
        if(delayMs&&holdTimebase.denom){
            [self appendHeld:(LabHeldImage){[image retain],value,pts,mach_absolute_time(),NULL}];
        }else{
            if(pending)dropped++;
            [pending release];pending=[image retain];pendingInset=value;pendingPts=pts;
        }
        [self ensureDriver];
    }
}
-(void)ensureDriver {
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
-(void)presentTick:(id)timer {
    CFTimeInterval vsync=timer==presentLink?presentLink.timestamp:0;
    UIImage *next=nil;
    CVPixelBufferRef nextPixel=NULL;
    CGSize nextInset=CGSizeZero;
    uint64_t nextPts=0;
    unsigned token;
    @synchronized(self) {
        if(closed)return;
        token=epoch;
        /* Optional 30 fps cadence: on a 60 Hz display avoid back-to-back
           refresh submissions. Never wait for a stale picture, never grow
           the queue, and never apply to CPU, catch-up or timer fallback. */
        uint64_t now=mach_absolute_time();
        BOOL readyGPU=pendingPixel!=NULL;
        if(delayMs&&heldCount&&holdTimebase.denom){
            for(unsigned i=0;i<heldCount;i++){
                LabHeldImage f=held[i];
                double age=now>=f.tick?(double)(now-f.tick)*holdTimebase.numer/holdTimebase.denom/1e6:0;
                if(age<delayMs)break;
                readyGPU=f.pixel!=NULL;
            }
        }
        pthread_mutex_lock(&diagnosticMutex);
        BOOL catchup=diagnostic.catchup!=0;
        BOOL pace=paceEnabled&&selectedFPS==30&&readyGPU&&delayMs<=60&&vsync>0&&!catchup&&diagnostic.copyFPS==30;
        diagnostic.paceActive=paceEnabled&&selectedFPS==30&&!gpuDisabled&&!gpuManualCPU&&delayMs<=60&&vsync>0&&!catchup&&diagnostic.copyFPS==30;
        BOOL defer=pace&&lastGPUVsync>0&&vsync>=lastGPUVsync&&vsync-lastGPUVsync<0.024;
        if(defer)diagnostic.paceDefers++;
        pthread_mutex_unlock(&diagnosticMutex);
        if(defer)return;
        if(delayMs&&holdTimebase.denom){
            unsigned holdMs=0;
            /* Present newest mature frame; catch-up bypasses GPU delay only. */
            while(heldCount){
                LabHeldImage f=held[0];
                double age=now>=f.tick?(double)(now-f.tick)*holdTimebase.numer/holdTimebase.denom/1e6:0;
                if(age<delayMs&&!(catchup&&f.pixel))break;
                if(next||nextPixel){[next release];if(nextPixel)CVPixelBufferRelease(nextPixel);dropped++;}
                next=f.image;nextPixel=f.pixel;nextInset=f.inset;nextPts=f.pts;holdMs=(unsigned)age;
                for(unsigned i=1;i<heldCount;i++)held[i-1]=held[i];
                heldCount--;memset(&held[heldCount],0,sizeof(held[0]));
            }
            unsigned pixels=0;for(unsigned i=0;i<heldCount;i++)if(held[i].pixel)pixels++;
            pthread_mutex_lock(&diagnosticMutex);
            diagnostic.videoDelay=delayMs;diagnostic.videoQueue=heldCount;diagnostic.gpuHoldQueue=pixels;
            if(next||nextPixel){diagnostic.videoHoldMs=holdMs;diagnostic.gpuHoldMs=nextPixel?holdMs:0;}
            pthread_mutex_unlock(&diagnosticMutex);
        }else{
            next=pending;nextPixel=pendingPixel;nextInset=pendingInset;nextPts=pendingPts;pending=nil;pendingPixel=NULL; /* transfer ownership */
        }
    }
    [self updateFPSLabel];
    if(!next&&!nextPixel)return;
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
                liveSync=[[[UISegmentedControl alloc] initWithItems:[NSArray arrayWithObjects:@"Video 0",@"+30 ms",@"+60 ms",nil]] autorelease];
                liveSync.frame=CGRectMake(8,60,view.bounds.size.width-16,38);
                liveSync.autoresizingMask=UIViewAutoresizingFlexibleWidth;
                liveSync.segmentedControlStyle=UISegmentedControlStyleBar;
                [liveSync addTarget:self action:@selector(changeLocalSync:) forControlEvents:UIControlEventValueChanged];
                [view addSubview:liveSync];liveSync.hidden=YES;
                fpsLabel=[[[UILabel alloc] initWithFrame:CGRectMake(8,8,240,44)] autorelease];
                fpsLabel.backgroundColor=[UIColor colorWithWhite:0 alpha:0.75];
                fpsLabel.textColor=[UIColor whiteColor];fpsLabel.font=[UIFont systemFontOfSize:16];
                fpsLabel.textAlignment=UITextAlignmentCenter;
                [view addSubview:fpsLabel];fpsLabel.hidden=YES;
                advancedButton=[UIButton buttonWithType:UIButtonTypeRoundedRect];
                advancedButton.frame=CGRectMake(8,8,128,44);
                [advancedButton setTitle:@"Ajustes" forState:UIControlStateNormal];
                [advancedButton addTarget:self action:@selector(toggleAdvanced:) forControlEvents:UIControlEventTouchUpInside];
                [view addSubview:advancedButton];advancedButton.hidden=YES;
                fpsLabel.frame=CGRectMake(144,8,216,44);
                [host addSubview:view];full=NO;
            }
            if(nextPixel){
                uint64_t start=mach_absolute_time();
                int status=[view setPixel:nextPixel inset:nextInset];
                uint64_t end=mach_absolute_time();
                unsigned us=(presentTimebase.denom&&end>=start)?(unsigned)((double)(end-start)*presentTimebase.numer/presentTimebase.denom/1000.0):0;
                pthread_mutex_lock(&diagnosticMutex);
                diagnostic.gpuRenderUs=us;diagnostic.gpuRenderTotalUs+=us;diagnostic.gpuRenderSamples++;
                diagnostic.gpuRenderStatus=status;
                if(status)diagnostic.gpuRenderFailures++;else diagnostic.gpuFrames++;
                pthread_mutex_unlock(&diagnosticMutex);
                if(!status){@synchronized(self){if(token==epoch)lastGPUVsync=vsync;}}
                if(status){
                    @synchronized(self){gpuDisabled=YES;lastGPUVsync=0;if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;dropped++;}dropped+=heldCount;[self discardHeld];}
                    CVPixelBufferRelease(nextPixel);[next release];return;
                }
            }else [view setPicture:next inset:nextInset];
            pthread_mutex_lock(&diagnosticMutex);
            diagnostic.gpuActive=nextPixel?1:0;
            uint64_t tick=mach_absolute_time();
            if(diagnostic.presentTick&&tick>=diagnostic.presentTick&&presentTimebase.denom){
                double ms=(double)(tick-diagnostic.presentTick)*presentTimebase.numer/presentTimebase.denom/1e6;
                /* Ignore long intentional idle intervals for pacing stats. */
                if(ms<1000.0){
                    diagnostic.presentGapMs=(unsigned)ms;
                    if(diagnostic.presentGapMs>diagnostic.presentGapPeakMs)diagnostic.presentGapPeakMs=diagnostic.presentGapMs;
                    if(ms>=150.0)diagnostic.presentStutters++;
                    if(ms<25.0)diagnostic.gapShort++;
                    else if(ms<42.0)diagnostic.gapNormal++;
                    else if(ms<75.0)diagnostic.gapLong++;
                    else diagnostic.gapVeryLong++;
                }
            }
            diagnostic.presented++;diagnostic.presentPts=nextPts;diagnostic.presentTick=tick;
            pthread_mutex_unlock(&diagnosticMutex);
            @synchronized(self){presented++;}
        }
    }
    if(nextPixel)CVPixelBufferRelease(nextPixel);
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
    liveFPS.selectedSegmentIndex=fps==15?0:fps==18?1:fps==20?2:fps==24?3:fps==30?4:UISegmentedControlNoSegment;
    liveSync.selectedSegmentIndex=ms==30?1:ms==60?2:0;
    if(advancedVisible&&fpsLabel.hidden){fpsBaseCount=count;fpsBaseTime=CACurrentMediaTime();fpsLabel.text=@"FPS local: medindo...";}
    BOOL failed;@synchronized(self){failed=gpuDisabled;}
    [gpuButton setTitle:failed?@"CPU (falha)":([self wantsGPU]?@"GPU ligada":@"CPU ligada") forState:UIControlStateNormal];
    gpuButton.enabled=!failed&&ms<=60&&!fullHDTrial;gpuButton.hidden=!advancedVisible;
    BOOL pacing;@synchronized(self){pacing=paceEnabled;}
    paceButton.hidden=!advancedVisible;paceButton.enabled=fps==30&&[self wantsGPU];
    [paceButton setTitle:pacing?@"Cadencia: regular":@"Cadencia: original" forState:UIControlStateNormal];
    advancedButton.hidden=NO;[advancedButton setTitle:advancedVisible?@"Fechar ajustes":@"Ajustes" forState:UIControlStateNormal];
    liveFPS.enabled=!fullHDTrial;liveSync.enabled=!fullHDTrial;
    audioButton.hidden=NO;exitButton.hidden=NO;liveFPS.hidden=YES;liveSync.hidden=!advancedVisible||fullHDTrial;fpsLabel.hidden=!advancedVisible;
    controlsTimer=[[NSTimer timerWithTimeInterval:5.0 target:self selector:@selector(hideControlsTick:) userInfo:nil repeats:NO] retain];
    [[NSRunLoop mainRunLoop] addTimer:controlsTimer forMode:NSRunLoopCommonModes];
}
-(void)hideControls {
    [self cancelControlsTimer];
    advancedVisible=NO;advancedButton.hidden=YES;paceButton.hidden=YES;gpuButton.hidden=YES;audioButton.hidden=YES;exitButton.hidden=YES;liveFPS.hidden=YES;liveSync.hidden=YES;fpsLabel.hidden=YES;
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
        if(pendingPixel){CVPixelBufferRelease(pendingPixel);pendingPixel=NULL;}
        [self discardHeld];
        lastGPUVsync=0;
        unsigned token=++epoch;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL current;
            @synchronized(self){current=token==epoch;}
            if(current){
                pthread_mutex_lock(&diagnosticMutex);diagnostic.presentPts=diagnostic.presentTick=0;pthread_mutex_unlock(&diagnosticMutex);
                [self hideControls];
                if(view&&full)[[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationNone];
                [view removeFromSuperview];[view release];view=nil;full=NO;
                audioButton=nil;exitButton=nil;gpuButton=nil;paceButton=nil;advancedButton=nil;liveFPS=nil;liveSync=nil;fpsLabel=nil;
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
-(void)dealloc { [controlsTimer invalidate];[controlsTimer release];[pending release];if(pendingPixel)CVPixelBufferRelease(pendingPixel);for(unsigned i=0;i<heldCount;i++)LabReleaseHeld(held[i]);[view release];[super dealloc]; }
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
    int fullHDTrial,hdBlocked,yuvTrial;
    unsigned intermediateMode;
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
    [v->surface enableDefaultPace];
    v->waitingIDR=1;
    v->presentationFPS=20;
    mach_timebase_info(&v->timebase);
    return v;
}
int lab_live_accepts_size(LabLiveVideo *v,size_t w,size_t h) {
    if(!v||v->hdBlocked)return 0;
    if(v->intermediateMode){size_t major=w>h?w:h,minor=w>h?h:w;return w&&h&&major<=(v->intermediateMode==31?1616u:1456u)&&minor<=(v->intermediateMode==31?912u:832u);}
    if(lab_live_size_allowed(w,h))return 1;
    if(!v->fullHDTrial||!w||!h)return 0;
    size_t major=w>h?w:h,minor=w>h?h:w;
    return major<=1936&&minor<=1088;
}
void lab_live_set_fullhd_trial(LabLiveVideo *v,int enabled) {
    if(!v)return;
    v->fullHDTrial=!!enabled;[v->surface setFullHDTrial:v->fullHDTrial];
    pthread_mutex_lock(&diagnosticMutex);diagnostic.fullHDTrial=v->fullHDTrial;pthread_mutex_unlock(&diagnosticMutex);
}
void lab_live_set_yuv_trial(LabLiveVideo *v,int enabled) { if(v)v->yuvTrial=!!enabled&&v->fullHDTrial; }
void lab_live_set_intermediate(LabLiveVideo *v,unsigned mode) { if(v)v->intermediateMode=v->fullHDTrial&&(mode==31||mode==32)?mode:0; }
static void BlockFullHD(LabLiveVideo *v) {
    if(v&&v->fullHDTrial){v->hdBlocked=1;pthread_mutex_lock(&diagnosticMutex);diagnostic.fullHDBlocked=1;pthread_mutex_unlock(&diagnosticMutex);}
}
void lab_live_set_pts(LabLiveVideo *v,uint64_t pts) { if(v)v->inputPts=pts; }
void lab_live_set_input_lag(LabLiveVideo *v,int lagMs,int valid) { if(v){v->inputLag=lagMs;v->inputLagValid=valid;} }
void lab_live_set_video_delay(LabLiveVideo *v,unsigned ms) { if(v)[v->surface setDelayMs:ms]; }
void lab_live_set_presentation_limit(LabLiveVideo *v,unsigned fps) {
    if(v&&fps>=10&&fps<=30){
        if(v->fullHDTrial)fps=(fps==18||fps==20||fps==24||(fps==30&&v->intermediateMode))?fps:15;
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
       [NSNumber numberWithUnsignedInt:(v->yuvTrial?kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:kCVPixelFormatType_32BGRA)],(NSString *)kCVPixelBufferPixelFormatTypeKey,
       [NSNumber numberWithUnsignedInt:v->configWidth],(NSString *)kCVPixelBufferWidthKey,
       [NSNumber numberWithUnsignedInt:v->configHeight],(NSString *)kCVPixelBufferHeightKey,nil];
    OutputRecord cb={Output,v};
    status=v->create(NULL,v->fmt,NULL,(CFDictionaryRef)attrs,&cb,&v->session);
    if(status||!v->session){lab_diag_vt(status?status:-10002,0);return -1;}
    v->waitingIDR=0;return 0;
}
int lab_live_push(LabLiveVideo *v,const uint8_t *annexb,size_t length) {
    if(!v||!lab_live_accepts_size(v,v->width,v->height)){lab_diag_event(LAB_NODIMS,0);return -1;}
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    lab_avc_packet p;
    lab_diag_event(LAB_CONVERT,0);
    int result=lab_avc_convert(&v->config,annexb,length,v->sampleBytes,LAB_AVC_MAX_PACKET+65536,&p);
    if(result) goto done;
    if(p.config_changed||!v->configWidth||!v->configHeight){
        unsigned sw=0,sh=0;
        if(p.config_changed&&v->session){lab_diag_event(LAB_RESET,0);ResetSession(v);}
        int parsed=lab_avc_dimensions(&v->config,&sw,&sh);
        int tooLarge=!lab_live_accepts_size(v,sw,sh);
        lab_diag_sps(sw,sh,parsed,tooLarge);
        if(parsed||tooLarge){
            v->configWidth=0;v->configHeight=0;result=parsed?-11:-12;if(tooLarge&&!parsed)BlockFullHD(v);goto done;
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
    unsigned submitUs=0,waitUs=0;
    if(!status){
        lab_diag_event(LAB_DECODE,0);
        /* Legacy timing dictionary used by the on-device sequence fixture. */
        double t=(double)v->sessionFrames++/30.0;
        NSDictionary *timing=[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithDouble:t],@"VideoDisplay_TIME",
            [NSNumber numberWithDouble:t],@"VideoDisplay_DTS",
            [NSNumber numberWithDouble:t],@"VideoDisplay_PTS",nil];
        uint64_t submitStart=mach_absolute_time();
        status=v->decode(v->session,sample,0,(CFDictionaryRef)timing,0);
        submitUs=ElapsedUs(v,submitStart);
        if(!status){lab_diag_event(LAB_WAIT,0);uint64_t waitStart=mach_absolute_time();status=v->wait(v->session);waitUs=ElapsedUs(v,waitStart);}
    }
    unsigned decodeUs=ElapsedUs(v,decodeStart);
    pthread_mutex_lock(&diagnosticMutex);diagnostic.decodeUs=decodeUs;diagnostic.decodeTotalUs+=decodeUs;diagnostic.vtSubmitTotalUs+=submitUs;diagnostic.vtWaitTotalUs+=waitUs;diagnostic.decodeSamples++;pthread_mutex_unlock(&diagnosticMutex);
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
        /* Higher rates are experimental and allowed only on the direct
           GPU route. The CPU route retains all RX42 safety ceilings,
           including after automatic fallback or positive video delay. */
        OSType actual=CVPixelBufferGetPixelFormatType(v->pixel);
        pthread_mutex_lock(&diagnosticMutex);diagnostic.pixelFormat=(unsigned)actual;pthread_mutex_unlock(&diagnosticMutex);
        BOOL yuv=v->yuvTrial&&actual==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange&&CVPixelBufferGetPlaneCount(v->pixel)==2;
        if(v->yuvTrial&&!yuv){CVPixelBufferRelease(v->pixel);v->pixel=NULL;BlockFullHD(v);result=-15;goto done;}
        BOOL directGPU=[v->surface wantsGPU]&&(actual==kCVPixelFormatType_32BGRA||yuv);
        if(!directGPU){
            if(limit>18&&v->presentationFPS!=20)limit=18;
            if(v->configWidth*v->configHeight>500000&&limit>15&&v->presentationFPS!=18&&v->presentationFPS!=20)limit=15;
        }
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
                double cap=period*((v->fullHDTrial&&directGPU&&!v->catchup)?2.0:1.25);
                if(v->copyBudget>cap)v->copyBudget=cap;
            }
            v->lastCopyTick=now;
            double threshold=period*((v->fullHDTrial&&directGPU&&!v->catchup)?0.5:0.75);
            if(v->copyBudget<threshold){
                CVPixelBufferRelease(v->pixel);v->pixel=NULL;
                v->decoded++;lab_diag_event(LAB_COPY_SKIP,0);
                if(v->catchup){pthread_mutex_lock(&diagnosticMutex);diagnostic.catchupSkips++;pthread_mutex_unlock(&diagnosticMutex);}
                goto done;
            }
            v->copyBudget-=period;
        }
        if(yuv&&directGPU){
            size_t pw=CVPixelBufferGetWidth(v->pixel),ph=CVPixelBufferGetHeight(v->pixel);
            size_t yw=CVPixelBufferGetWidthOfPlane(v->pixel,0),yh=CVPixelBufferGetHeightOfPlane(v->pixel,0),cw=CVPixelBufferGetWidthOfPlane(v->pixel,1),ch=CVPixelBufferGetHeightOfPlane(v->pixel,1);
            size_t ys=CVPixelBufferGetBytesPerRowOfPlane(v->pixel,0),cs=CVPixelBufferGetBytesPerRowOfPlane(v->pixel,1);
            if(lab_live_accepts_size(v,pw,ph)&&pw==yw&&ph==yh&&cw==(pw+1)/2&&ch==(ph+1)/2&&ys>=yw&&cs>=2*cw&&ys<=8192&&cs<=8192&&[v->surface submitPixel:v->pixel inset:CGSizeZero pts:v->inputPts]){
                pthread_mutex_lock(&diagnosticMutex);diagnostic.copyBytes=0;diagnostic.sourceBytes=(unsigned)(ys*yh+cs*ch);diagnostic.copyUs=0;pthread_mutex_unlock(&diagnosticMutex);
                CVPixelBufferRelease(v->pixel);v->pixel=NULL;v->decoded++;v->pixelWidth=(unsigned)pw;v->pixelHeight=(unsigned)ph;lab_diag_event(LAB_IMAGE,0);goto done;
            }
            CVPixelBufferRelease(v->pixel);v->pixel=NULL;BlockFullHD(v);result=-16;goto done;
        }
        if([v->surface wantsGPU]&&actual==kCVPixelFormatType_32BGRA){
            size_t pw=CVPixelBufferGetWidth(v->pixel),ph=CVPixelBufferGetHeight(v->pixel),stride=CVPixelBufferGetBytesPerRow(v->pixel);
            if(lab_live_accepts_size(v,pw,ph)&&stride>=4*pw&&stride<=8192){
                /* Only lock for the existing sparse crop check; no BGRA copy. */
                if(v->cropWidth!=pw||v->cropHeight!=ph||!v->lastCropTick||
                    (v->timebase.denom&&(double)(now-v->lastCropTick)*v->timebase.numer/v->timebase.denom>=500000000.0)){
                    if(CVPixelBufferLockBaseAddress(v->pixel,kCVPixelBufferLock_ReadOnly)==kCVReturnSuccess){
                        const uint8_t *base=CVPixelBufferGetBaseAddress(v->pixel);
                        if(base)UpdateCrop(v,base,stride,(unsigned)pw,(unsigned)ph,now);
                        CVPixelBufferUnlockBaseAddress(v->pixel,kCVPixelBufferLock_ReadOnly);
                    }
                }
                if([v->surface submitPixel:v->pixel inset:CGSizeMake(v->cropState.active.x,v->cropState.active.y) pts:v->inputPts]){
                    pthread_mutex_lock(&diagnosticMutex);diagnostic.copyBytes=0;diagnostic.sourceBytes=(unsigned)(stride*ph);diagnostic.copyUs=0;pthread_mutex_unlock(&diagnosticMutex);
                    CVPixelBufferRelease(v->pixel);v->pixel=NULL;v->decoded++;v->pixelWidth=(unsigned)pw;v->pixelHeight=(unsigned)ph;lab_diag_event(LAB_IMAGE,0);goto done;
                }
            }
        }
        /* Full HD trial is GPU-only: do not allocate a large UIImage. */
        if(v->fullHDTrial){CVPixelBufferRelease(v->pixel);v->pixel=NULL;BlockFullHD(v);result=-14;goto done;}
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
    BlockFullHD(v);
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
