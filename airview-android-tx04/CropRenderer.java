package com.medialite.airviewsender.tx04;

import android.graphics.SurfaceTexture;
import android.opengl.*;
import android.os.Handler;
import android.view.Surface;
import java.nio.*;
import java.util.concurrent.atomic.AtomicBoolean;

/** VirtualDisplay -> external texture -> GPU crop/fit -> MediaCodec surface. */
final class CropRenderer implements AutoCloseable {
    private static final int SAMPLE_W=128,SAMPLE_H=96;
    private EGLDisplay display=EGL14.EGL_NO_DISPLAY;
    private EGLContext context=EGL14.EGL_NO_CONTEXT;
    private EGLSurface eglSurface=EGL14.EGL_NO_SURFACE;
    private SurfaceTexture texture;
    private Surface capture;
    private int ext,program,fbo,mini,pos,region,matrix,sampler;
    private final int sw,sh,dw,dh,mode,fps;
    private final AtomicBoolean pending=new AtomicBoolean();
    private final float[] transform=new float[16];
    private final FloatBuffer vertices=ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder()).asFloatBuffer();
    private final ByteBuffer sample=ByteBuffer.allocateDirect(SAMPLE_W*SAMPLE_H*4).order(ByteOrder.nativeOrder());
    private final CropMath.Stable stable=new CropMath.Stable();
    private CropMath.Edges edges;
    private long lastFrame=0,lastAnalysis=0,lastPts=0;
    CropRenderer(Surface encoder,int sw,int sh,int dw,int dh,int mode,CropMath.Edges manual,int fps,Handler callback){
        this.sw=sw;this.sh=sh;this.dw=dw;this.dh=dh;this.mode=mode;this.fps=fps;edges=mode==CropMath.MANUAL?manual:CropMath.NONE;
        vertices.put(new float[]{-1,-1,1,-1,-1,1,1,1}).position(0);
        try{init(encoder,callback);}catch(RuntimeException ex){close();throw ex;}
    }
    Surface surface(){return capture;}
    private void init(Surface encoder,Handler callback){
        display=EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
        if(display==EGL14.EGL_NO_DISPLAY||!EGL14.eglInitialize(display,new int[2],0,new int[2],0))throw new IllegalStateException("EGL indisponível");
        int[] attrs={EGL14.EGL_RED_SIZE,8,EGL14.EGL_GREEN_SIZE,8,EGL14.EGL_BLUE_SIZE,8,EGL14.EGL_ALPHA_SIZE,8,EGL14.EGL_RENDERABLE_TYPE,EGL14.EGL_OPENGL_ES2_BIT,EGL14.EGL_SURFACE_TYPE,EGL14.EGL_WINDOW_BIT,0x3142,1,EGL14.EGL_NONE};
        EGLConfig[] cfg=new EGLConfig[1];int[] count=new int[1];
        if(!EGL14.eglChooseConfig(display,attrs,0,cfg,0,1,count,0)||count[0]==0)throw new IllegalStateException("EGL gravável indisponível");
        context=EGL14.eglCreateContext(display,cfg[0],EGL14.EGL_NO_CONTEXT,new int[]{EGL14.EGL_CONTEXT_CLIENT_VERSION,2,EGL14.EGL_NONE},0);
        eglSurface=EGL14.eglCreateWindowSurface(display,cfg[0],encoder,new int[]{EGL14.EGL_NONE},0);
        if(context==EGL14.EGL_NO_CONTEXT||eglSurface==EGL14.EGL_NO_SURFACE||!EGL14.eglMakeCurrent(display,eglSurface,eglSurface,context))throw new IllegalStateException("Falha ao abrir GPU");
        EGL14.eglSwapInterval(display,0);
        int vs=shader(GLES20.GL_VERTEX_SHADER,"attribute vec2 p; uniform vec4 crop; uniform mat4 texMatrix; varying vec2 uv; void main(){ gl_Position=vec4(p,0.0,1.0); vec2 q=crop.xy+(p*0.5+0.5)*crop.zw; uv=(texMatrix*vec4(q,0.0,1.0)).xy; }");
        int fs=shader(GLES20.GL_FRAGMENT_SHADER,"#extension GL_OES_EGL_image_external : require\nprecision mediump float; uniform samplerExternalOES tex; varying vec2 uv; void main(){gl_FragColor=texture2D(tex,uv);}");
        program=GLES20.glCreateProgram();GLES20.glAttachShader(program,vs);GLES20.glAttachShader(program,fs);GLES20.glLinkProgram(program);int[] ok=new int[1];GLES20.glGetProgramiv(program,GLES20.GL_LINK_STATUS,ok,0);GLES20.glDeleteShader(vs);GLES20.glDeleteShader(fs);
        if(ok[0]==0)throw new IllegalStateException("Shader: "+GLES20.glGetProgramInfoLog(program));
        pos=GLES20.glGetAttribLocation(program,"p");region=GLES20.glGetUniformLocation(program,"crop");matrix=GLES20.glGetUniformLocation(program,"texMatrix");sampler=GLES20.glGetUniformLocation(program,"tex");
        int[] ids=new int[1];GLES20.glGenTextures(1,ids,0);ext=ids[0];GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,ext);params(GLES11Ext.GL_TEXTURE_EXTERNAL_OES);
        texture=new SurfaceTexture(ext);texture.setDefaultBufferSize(sw,sh);texture.setOnFrameAvailableListener(t->pending.set(true),callback);capture=new Surface(texture);
        if(mode==CropMath.AUTO){
            GLES20.glGenTextures(1,ids,0);mini=ids[0];GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,mini);params(GLES20.GL_TEXTURE_2D);
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D,0,GLES20.GL_RGBA,SAMPLE_W,SAMPLE_H,0,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,null);
            GLES20.glGenFramebuffers(1,ids,0);fbo=ids[0];GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER,fbo);
            GLES20.glFramebufferTexture2D(GLES20.GL_FRAMEBUFFER,GLES20.GL_COLOR_ATTACHMENT0,GLES20.GL_TEXTURE_2D,mini,0);
            if(GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER)!=GLES20.GL_FRAMEBUFFER_COMPLETE)throw new IllegalStateException("Falha no filtro de recorte");
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER,0);
        }
    }
    private static int shader(int type,String source){
        int s=GLES20.glCreateShader(type);GLES20.glShaderSource(s,source);GLES20.glCompileShader(s);int[] ok=new int[1];GLES20.glGetShaderiv(s,GLES20.GL_COMPILE_STATUS,ok,0);
        if(ok[0]==0){String log=GLES20.glGetShaderInfoLog(s);GLES20.glDeleteShader(s);throw new IllegalStateException(log);}return s;
    }
    private static void params(int target){
        GLES20.glTexParameteri(target,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR);GLES20.glTexParameteri(target,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR);
        GLES20.glTexParameteri(target,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE);GLES20.glTexParameteri(target,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE);
    }
    private void draw(CropMath.Edges e){
        GLES20.glUseProgram(program);GLES20.glActiveTexture(GLES20.GL_TEXTURE0);GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES,ext);
        GLES20.glUniform1i(sampler,0);GLES20.glUniform4f(region,e.left,e.bottom,1-e.left-e.right,1-e.top-e.bottom);GLES20.glUniformMatrix4fv(matrix,1,false,transform,0);
        vertices.position(0);GLES20.glVertexAttribPointer(pos,2,GLES20.GL_FLOAT,false,0,vertices);GLES20.glEnableVertexAttribArray(pos);GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP,0,4);GLES20.glDisableVertexAttribArray(pos);
    }
    void renderIfAvailable(){
        long now=System.nanoTime();
        // Keep draining the latest texture at encoder cadence; bound latency and frame rate.
        if(now-lastFrame<1000000000L/fps||!pending.getAndSet(false))return;
        texture.updateTexImage();texture.getTransformMatrix(transform);lastFrame=now;
        if(mode==CropMath.AUTO&&now-lastAnalysis>=400000000L){
            lastAnalysis=now;GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER,fbo);GLES20.glViewport(0,0,SAMPLE_W,SAMPLE_H);draw(CropMath.NONE);
            sample.position(0);GLES20.glReadPixels(0,0,SAMPLE_W,SAMPLE_H,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,sample);
            if(GLES20.glGetError()==GLES20.GL_NO_ERROR)edges=stable.update(CropMath.detect(sample,SAMPLE_W,SAMPLE_H));
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER,0);
        }
        GLES20.glViewport(0,0,dw,dh);GLES20.glClearColor(0,0,0,1);GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
        int[] fit=CropMath.fit(sw,sh,dw,dh,edges);GLES20.glViewport(fit[0],fit[1],fit[2],fit[3]);draw(edges);
        // Use the capture clock where possible, monotonically increasing across frames.
        long ts=texture.getTimestamp();if(ts<=0)ts=now;lastPts=Math.max(lastPts+1000,ts);
        EGLExt.eglPresentationTimeANDROID(display,eglSurface,lastPts);
        if(!EGL14.eglSwapBuffers(display,eglSurface))throw new IllegalStateException("Falha ao enviar quadro da GPU");
    }
    public void close(){
        if(capture!=null){capture.release();capture=null;}
        if(texture!=null){texture.setOnFrameAvailableListener(null);texture.release();texture=null;}
        if(display!=EGL14.EGL_NO_DISPLAY){
            if(context!=EGL14.EGL_NO_CONTEXT&&eglSurface!=EGL14.EGL_NO_SURFACE&&EGL14.eglMakeCurrent(display,eglSurface,eglSurface,context)){
                if(program!=0)GLES20.glDeleteProgram(program);
                GLES20.glDeleteTextures(2,new int[]{ext,mini},0);if(fbo!=0)GLES20.glDeleteFramebuffers(1,new int[]{fbo},0);
            }
            EGL14.eglMakeCurrent(display,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_CONTEXT);
            if(eglSurface!=EGL14.EGL_NO_SURFACE)EGL14.eglDestroySurface(display,eglSurface);
            if(context!=EGL14.EGL_NO_CONTEXT)EGL14.eglDestroyContext(display,context);
            EGL14.eglReleaseThread();EGL14.eglTerminate(display);
            display=EGL14.EGL_NO_DISPLAY;
        }
    }
}
