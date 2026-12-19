package com.medialite.airviewsender.tx04;

import android.app.*;
import android.content.*;
import android.content.pm.ServiceInfo;
import android.graphics.Point;
import android.hardware.display.*;
import android.media.*;
import android.media.projection.*;
import android.os.*;
import android.view.*;
import java.io.*;
import java.net.*;
import java.nio.*;
import java.util.concurrent.atomic.AtomicBoolean;

public class CastService extends Service {
    static volatile String status="Pronto para conectar";
    static volatile boolean running=false;
    private final AtomicBoolean active=new AtomicBoolean(false);
    private volatile Socket socket;
    private volatile MediaProjection projection;
    private volatile AudioRecord recorder;
    private final Object wire=new Object();
    private DataOutputStream out;
    private Handler main;
    private static final int PORT=48970, MAX=2*1024*1024;
    private static final int PCM_BYTES=3840; // 20 ms, 48 kHz stereo
    @Override public IBinder onBind(Intent i){return null;}
    @Override public void onCreate(){super.onCreate();main=new Handler(getMainLooper());}
    @Override public int onStartCommand(Intent i,int flags,int startId){
        if(i==null){stopSelf();return START_NOT_STICKY;}
        if("stop".equals(i.getAction())){stopSelf();return START_NOT_STICKY;}
        if(!active.compareAndSet(false,true))return START_NOT_STICKY;
        running=true;status="Conectando...";
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel("cast","AirView transmissão",NotificationManager.IMPORTANCE_LOW));
        Intent end=new Intent(this,CastService.class).setAction("stop");
        PendingIntent pi=PendingIntent.getService(this,1,end,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n=new Notification.Builder(this,"cast").setSmallIcon(android.R.drawable.ic_menu_slideshow).setContentTitle("AirView TX").setContentText("Transmitindo tela e som").addAction(new Notification.Action.Builder(null,"Parar",pi).build()).setOngoing(true).build();
        startForeground(11,n,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
        try{
            Intent consent=i.getParcelableExtra("consent");
            projection=getSystemService(MediaProjectionManager.class).getMediaProjection(i.getIntExtra("result",0),consent);
            if(projection==null)throw new IOException("Captura não autorizada");
            projection.registerCallback(new MediaProjection.Callback(){@Override public void onStop(){finishCast("Captura encerrada");}},main);
            new Thread(()->cast(i),"AirView-video").start();
        }catch(Exception e){finishCast("Falha ao iniciar: "+e.getMessage());}
        return START_NOT_STICKY;
    }
    private void finishCast(String why){if(active.getAndSet(false)){status=why;Socket s=socket;if(s!=null)try{s.close();}catch(Exception ignored){}main.post(()->stopSelf());}}
    @Override public void onDestroy(){active.set(false);running=false;Socket s=socket;if(s!=null)try{s.close();}catch(Exception ignored){}
        MediaProjection p=projection;if(p!=null)try{p.stop();}catch(Exception ignored){}
        AudioRecord r=recorder;if(r!=null)try{r.stop();}catch(Exception ignored){}
        if(status.equals("Transmitindo imagem e som")||status.equals("Conectando..."))status="Transmissão encerrada";
        super.onDestroy();
    }
    private void packet(int type,long pts,byte[] bytes)throws IOException{
        if(bytes.length<=0||bytes.length>MAX)throw new IOException("Pacote inválido");
        synchronized(wire){out.writeInt(type);out.writeInt(bytes.length);out.writeLong(Math.max(1,pts));out.write(bytes);out.flush();}
    }
    // Android MediaCodec AVC output is Annex B on many devices; also accept 4-byte AVCC lengths.
    static byte[] annex(byte[] b)throws IOException{
        if(b.length>=4&&b[0]==0&&b[1]==0&&(b[2]==1||(b[2]==0&&b[3]==1)))return b;
        ByteBuffer in=ByteBuffer.wrap(b);ByteArrayOutputStream dst=new ByteArrayOutputStream();
        while(in.remaining()>=4){int n=in.getInt();if(n<1||n>in.remaining())throw new IOException("AVC inválido");dst.write(new byte[]{0,0,0,1});byte[] a=new byte[n];in.get(a);dst.write(a);}
        if(in.hasRemaining()||dst.size()==0)throw new IOException("AVC incompleto");return dst.toByteArray();
    }
    private byte[] csd(MediaFormat f)throws IOException{
        ByteArrayOutputStream b=new ByteArrayOutputStream();
        for(String k:new String[]{"csd-0","csd-1"}){ByteBuffer buf=f.getByteBuffer(k);if(buf==null)continue;buf=buf.duplicate();byte[] a=new byte[buf.remaining()];buf.get(a);b.write(annex(a));}
        return b.toByteArray();
    }
    private Point encodeSize(WindowManager wm,int side){
        Point size=new Point();wm.getDefaultDisplay().getRealSize(size);
        double scale=Math.min(1.0,Math.min(side/(double)Math.max(size.x,size.y),720.0/Math.min(size.x,size.y)));
        return new Point(Math.max(16,(int)(size.x*scale)/16*16),Math.max(16,(int)(size.y*scale)/16*16));
    }
    private MediaCodec newEncoder(int w,int h,int side)throws IOException{
        int fps=side<=854?30:24;
        MediaFormat fmt=MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC,w,h);
        fmt.setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        fmt.setInteger(MediaFormat.KEY_BIT_RATE,side<=854?1200000:side<=1024?1800000:2400000);
        fmt.setInteger(MediaFormat.KEY_FRAME_RATE,fps);
        fmt.setFloat("max-fps-to-encoder",fps);
        fmt.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1);
        fmt.setInteger(MediaFormat.KEY_PROFILE,MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline);
        MediaCodec c=MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
        try{c.configure(fmt,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE);return c;}
        catch(RuntimeException e){c.release();throw e;}
    }
    private void cast(Intent i){
        MediaCodec codec=null;Surface surface=null;VirtualDisplay display=null;Thread audio=null;CropRenderer cropper=null;
        try{
            WindowManager wm=(WindowManager)getSystemService(WINDOW_SERVICE);int side=i.getIntExtra("side",854);
            int mode=i.getIntExtra("cropMode",CropMath.AUTO);
            if(mode<0||mode>2)mode=CropMath.OFF;
            int[] percentages=i.getIntArrayExtra("cropEdges");if(percentages==null||percentages.length!=4)percentages=new int[4];
            CropMath.Edges manual=new CropMath.Edges(percentages[0]/100f,percentages[1]/100f,percentages[2]/100f,percentages[3]/100f);
            Point dimensions=encodeSize(wm,side);int sw=dimensions.x,sh=dimensions.y;
            int[] output=CropMath.output(sw,sh,side,mode);int w=output[0],h=output[1];
            Socket s=new Socket();socket=s;s.connect(new InetSocketAddress(i.getStringExtra("host"),PORT),5000);s.setTcpNoDelay(true);s.setSoTimeout(5000);
            out=new DataOutputStream(new BufferedOutputStream(s.getOutputStream(),32768));
            out.writeBytes("AVX1");out.writeBytes(i.getStringExtra("code"));out.writeInt(w);out.writeInt(h);out.flush();
            if(s.getInputStream().read()!=1)throw new IOException("Código recusado ou receptor incompatível");
            getSharedPreferences("pairing",0).edit().putString("ip",i.getStringExtra("host")).putString("pin",i.getStringExtra("code")).apply();
            codec=newEncoder(w,h,side);surface=codec.createInputSurface();codec.start();
            if(mode!=CropMath.OFF)cropper=new CropRenderer(surface,sw,sh,w,h,mode,manual,side<=854?30:24,main);
            display=projection.createVirtualDisplay("AirView",sw,sh,getResources().getDisplayMetrics().densityDpi,DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,cropper==null?surface:cropper.surface(),null,null);
            AudioPlaybackCaptureConfiguration cfg=new AudioPlaybackCaptureConfiguration.Builder(projection).addMatchingUsage(AudioAttributes.USAGE_MEDIA).addMatchingUsage(AudioAttributes.USAGE_GAME).addMatchingUsage(AudioAttributes.USAGE_UNKNOWN).build();
            AudioFormat af=new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_IN_STEREO).build();
            int min=AudioRecord.getMinBufferSize(48000,AudioFormat.CHANNEL_IN_STEREO,AudioFormat.ENCODING_PCM_16BIT);
            if(min<=0)throw new IOException("Áudio interno indisponível");
            AudioRecord r=new AudioRecord.Builder().setAudioFormat(af).setBufferSizeInBytes(Math.max(min*2,PCM_BYTES*4)).setAudioPlaybackCaptureConfig(cfg).build();recorder=r;
            r.startRecording();if(r.getRecordingState()!=AudioRecord.RECORDSTATE_RECORDING)throw new IOException("Não foi possível capturar som");
            audio=new Thread(()->captureAudio(r),"AirView-audio");audio.start();
            status="Transmitindo imagem e som";
            MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();byte[] config=new byte[0];
            long nextSizeCheck=0;
            while(active.get()){
                long now=SystemClock.elapsedRealtime();
                if(now>=nextSizeCheck){
                    nextSizeCheck=now+500;
                    Point changed=encodeSize(wm,side);
                    if(changed.x!=sw||changed.y!=sh){
                        display.setSurface(null);
                        if(cropper!=null){cropper.close();cropper=null;}
                        codec.stop();codec.release();codec=null;surface.release();surface=null;
                        sw=changed.x;sh=changed.y;output=CropMath.output(sw,sh,side,mode);w=output[0];h=output[1];
                        codec=newEncoder(w,h,side);surface=codec.createInputSurface();codec.start();
                        if(mode!=CropMath.OFF)cropper=new CropRenderer(surface,sw,sh,w,h,mode,manual,side<=854?30:24,main);
                        display.resize(sw,sh,getResources().getDisplayMetrics().densityDpi);
                        display.setSurface(cropper==null?surface:cropper.surface());config=new byte[0];
                    }
                }
                if(cropper!=null)cropper.renderIfAvailable();
                int n=codec.dequeueOutputBuffer(info,10000);
                if(n==MediaCodec.INFO_OUTPUT_FORMAT_CHANGED){config=csd(codec.getOutputFormat());if(config.length>0)packet(1,1,config);continue;}
                if(n<0)continue;
                try{
                    if(info.size>0){ByteBuffer b=codec.getOutputBuffer(n);b.position(info.offset);b.limit(info.offset+info.size);byte[] payload=new byte[info.size];b.get(payload);payload=annex(payload);
                    if((info.flags&MediaCodec.BUFFER_FLAG_CODEC_CONFIG)!=0){config=payload;packet(1,1,config);}
                    else {if((info.flags&MediaCodec.BUFFER_FLAG_KEY_FRAME)!=0&&config.length>0)packet(1,1,config);packet(1,info.presentationTimeUs,payload);}}
                }finally{codec.releaseOutputBuffer(n,false);}
                if((info.flags&MediaCodec.BUFFER_FLAG_END_OF_STREAM)!=0)break;
            }
        }catch(Exception e){finishCast("Transmissão interrompida: "+e.getMessage());}
        finally{
            finishCast("Transmissão encerrada");
            AudioRecord r=recorder;if(r!=null){try{r.stop();}catch(Exception ignored){}if(audio!=null)try{audio.join(1500);}catch(InterruptedException ignored){}try{r.release();}catch(Exception ignored){}recorder=null;}
            if(display!=null)display.release();
            if(cropper!=null)cropper.close();
            if(codec!=null){try{codec.stop();}catch(Exception ignored){}codec.release();}
            if(surface!=null)surface.release();
        }
    }
    private void captureAudio(AudioRecord r){try{
        byte[] pcm=new byte[PCM_BYTES];int pos=0;
        while(active.get()){
            int n=r.read(pcm,pos,pcm.length-pos,AudioRecord.READ_BLOCKING);if(n<=0)throw new IOException("Falha na captura do áudio");pos+=n;
            if(pos==pcm.length){packet(2,System.nanoTime()/1000-20000,pcm);pos=0;}
        }
    }catch(Exception e){finishCast("Áudio interrompido: "+e.getMessage());}}
}
