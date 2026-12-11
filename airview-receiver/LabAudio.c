#include "LabAudio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>
#include <string.h>
#include <math.h>
#include <stdint.h>
#include <mach/mach_time.h>
enum { PACKET_MAX=2048, RING_COUNT=64, GROUP=4, SLOTS=8 };
typedef struct { unsigned size; unsigned char bytes[PACKET_MAX]; } Packet;
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static Packet ring[RING_COUNT];
static unsigned head,count,generation,format_ct,format_spf,active,received,dropped,returned;
static float volume_db=-18.0f;
/* Queue lifetime, allocation and enqueue are main-thread-only. The output
   callback only releases a buffer slot under lock. Never dispose under lock. */
static AudioQueueRef queue;
static AudioQueueBufferRef buffers[SLOTS];
static unsigned used[SLOTS];
static unsigned seen_generation,queued,started,failed,created;
static unsigned recovery_attempts,recoveries,stalls,watch_done,watch_rx;
static uint64_t watch_tick,retry_tick,last_packet_tick,query_tick;
static unsigned gaps,stopped_checks,hardware_running;
static OSStatus running_status,volume_status;
static mach_timebase_info_data_t audio_timebase;
static double elapsed_seconds(uint64_t now,uint64_t then) {
    if(!then||now<then||!audio_timebase.denom)return 0;
    return (double)(now-then)*audio_timebase.numer/audio_timebase.denom/1000000000.0;
}
static OSStatus session_status,create_status,cookie_status,enqueue_status,start_status;
static int session_initialized,session_active;
static void output_cb(void *ctx,AudioQueueRef q,AudioQueueBufferRef b) {
    unsigned i;(void)ctx;
    pthread_mutex_lock(&lock);
    if(q==queue)for(i=0;i<SLOTS;i++)if(buffers[i]==b&&used[i]){
        used[i]=0;returned++;break;
    }
    pthread_mutex_unlock(&lock);
}
static void dispose_queue(void) {
    AudioQueueRef old;
    pthread_mutex_lock(&lock);
    old=queue;queue=NULL;
    memset(buffers,0,sizeof(buffers));memset(used,0,sizeof(used));
    pthread_mutex_unlock(&lock);
    if(old){AudioQueueStop(old,1);AudioQueueDispose(old,1);}
    started=0;queued=0;
}
void lab_audio_begin(void) {
    dispose_queue();
    pthread_mutex_lock(&lock);
    active=1;head=count=received=dropped=returned=0;
    format_ct=format_spf=0;volume_db=-18.0f;generation++;
    pthread_mutex_unlock(&lock);
    seen_generation=0;failed=created=0;
    recovery_attempts=recoveries=stalls=watch_done=watch_rx=0;
    watch_tick=retry_tick=last_packet_tick=query_tick=0;mach_timebase_info(&audio_timebase);
    gaps=stopped_checks=hardware_running=0;running_status=volume_status=0;
    session_status=create_status=cookie_status=enqueue_status=start_status=0;
}
void lab_audio_end(void) {
    pthread_mutex_lock(&lock);
    active=0;head=count=0;format_ct=format_spf=0;generation++;
    pthread_mutex_unlock(&lock);
    dispose_queue();
    if(session_active){AudioSessionSetActive(0);session_active=0;}
}
void lab_audio_format(unsigned ct,unsigned spf) {
    pthread_mutex_lock(&lock);
    if(active){format_ct=ct;format_spf=spf;head=count=0;last_packet_tick=0;generation++;}
    pthread_mutex_unlock(&lock);
}
void lab_audio_flush(void) {
    pthread_mutex_lock(&lock);
    if(active){head=count=0;last_packet_tick=0;generation++;}
    pthread_mutex_unlock(&lock);
}
void lab_audio_receive(unsigned ct,const void *bytes,size_t len) {
    pthread_mutex_lock(&lock);
    if(!active||ct!=8||format_ct!=8){pthread_mutex_unlock(&lock);return;}
    received++;
    if(!bytes||!len||len>PACKET_MAX){dropped++;pthread_mutex_unlock(&lock);return;}
    uint64_t now=mach_absolute_time();
    if(last_packet_tick&&elapsed_seconds(now,last_packet_tick)>=0.75){
        dropped+=count;head=count=0;generation++;gaps++;
    }
    last_packet_tick=now;
    if(count==RING_COUNT){head=(head+1)%RING_COUNT;count--;dropped++;}
    Packet *p=&ring[(head+count)%RING_COUNT];
    p->size=(unsigned)len;memcpy(p->bytes,bytes,len);count++;
    pthread_mutex_unlock(&lock);
}
void lab_audio_volume(float db) {
    if(!isfinite(db))return;
    if(db>0)db=0;
    if(db < -144)db=-144;
    pthread_mutex_lock(&lock);volume_db=db;pthread_mutex_unlock(&lock);
}
double lab_audio_get_volume(void) {
    float db;pthread_mutex_lock(&lock);db=volume_db;pthread_mutex_unlock(&lock);return db;
}
static int open_queue(unsigned spf) {
    AudioStreamBasicDescription fmt; AudioQueueRef q=NULL; unsigned i;
    /* Upstream AAC-ELD: 44.1 kHz stereo, 480 samples per packet, ASC f8e85000. */
    if(spf!=0&&spf!=480){create_status=-10001;return 0;}
    if(!session_initialized){
        session_status=AudioSessionInitialize(NULL,NULL,NULL,NULL);
        if(session_status==0)session_initialized=1;
    }
    if(session_initialized){
        UInt32 category=kAudioSessionCategory_MediaPlayback;
        session_status=AudioSessionSetProperty(kAudioSessionProperty_AudioCategory,sizeof(category),&category);
        if(!session_status)session_status=AudioSessionSetActive(1);
        session_active=(session_status==0);
    }
    memset(&fmt,0,sizeof(fmt));
    fmt.mSampleRate=44100;fmt.mFormatID=kAudioFormatMPEG4AAC_ELD;
    fmt.mFramesPerPacket=480;fmt.mChannelsPerFrame=2;
    create_status=AudioQueueNewOutput(&fmt,output_cb,NULL,NULL,NULL,0,&q);
    if(create_status||!q)return 0;
    pthread_mutex_lock(&lock);queue=q;pthread_mutex_unlock(&lock);
    { const unsigned char asc[]={0xf8,0xe8,0x50,0x00};
      cookie_status=AudioQueueSetProperty(q,kAudioQueueProperty_MagicCookie,asc,sizeof(asc)); }
    if(cookie_status){dispose_queue();return 0;}
    for(i=0;i<SLOTS;i++){
        create_status=AudioQueueAllocateBuffer(q,GROUP*PACKET_MAX,&buffers[i]);
        if(create_status){dispose_queue();return 0;}
    }
    created++;return 1;
}
void lab_audio_pump(void) {
    unsigned g,ct,spf,n,i,j,rx,done;float db;AudioQueueRef q;
    uint64_t now=mach_absolute_time();
    pthread_mutex_lock(&lock);
    g=generation;ct=format_ct;spf=format_spf;n=count;db=volume_db;rx=received;done=returned;
    pthread_mutex_unlock(&lock);
    if(g!=seen_generation){
        dispose_queue();seen_generation=g;failed=0;
        recovery_attempts=0;retry_tick=0;watch_tick=now;watch_done=done;watch_rx=rx;
        query_tick=0;stopped_checks=hardware_running=0;running_status=volume_status=0;
        create_status=cookie_status=enqueue_status=start_status=0;
    }
    if(ct!=8)return;
    if(queue&&started&&(!query_tick||elapsed_seconds(now,query_tick)>=1.0)){
        UInt32 running=0,size=sizeof(running);
        running_status=AudioQueueGetProperty(queue,kAudioQueueProperty_IsRunning,&running,&size);
        hardware_running=running;query_tick=now;
        if(!running_status&&!running&&rx!=watch_rx)stopped_checks++;else stopped_checks=0;
        if(stopped_checks>=2&&recovery_attempts<2){
            stalls++;dispose_queue();failed=1;retry_tick=now;stopped_checks=0;
        }
    }
    /* Recover only when traffic is demonstrably continuing. Never restart
       video or the network session for an audio-only issue. */
    if(!started||done!=watch_done||!watch_tick){
        watch_tick=now;watch_done=done;watch_rx=rx;
    }else if(elapsed_seconds(now,watch_tick)>=2.0){
        if(rx-watch_rx>=GROUP*4){
            stalls++;
            if(recovery_attempts<2){
                dispose_queue();failed=1;retry_tick=now;
            }
        }
        watch_tick=now;watch_done=done;watch_rx=rx;
    }
    if(failed){
        if(recovery_attempts>=2||n<GROUP||elapsed_seconds(now,retry_tick)<1.0)return;
        recovery_attempts++;recoveries++;failed=0;
        watch_tick=now;watch_done=done;watch_rx=rx;
    }
    if(!queue){
        if(n<GROUP)return;
        if(!open_queue(spf)){failed=1;retry_tick=now;return;}
    }
    q=queue;
    volume_status=AudioQueueSetParameter(q,kAudioQueueParam_Volume,db<=-144?0.0f:powf(10.0f,db/20.0f));
    for(i=0;i<SLOTS;i++){
        AudioStreamPacketDescription desc[GROUP]; unsigned off=0;
        pthread_mutex_lock(&lock);
        if(g!=generation||count<GROUP){pthread_mutex_unlock(&lock);break;}
        if(used[i]){pthread_mutex_unlock(&lock);continue;}
        AudioQueueBufferRef b=buffers[i];
        for(j=0;j<GROUP;j++){
            Packet *p=&ring[head];desc[j].mStartOffset=off;
            desc[j].mVariableFramesInPacket=480;desc[j].mDataByteSize=p->size;
            memcpy((unsigned char *)b->mAudioData+off,p->bytes,p->size);
            off+=p->size;head=(head+1)%RING_COUNT;count--;
        }
        b->mAudioDataByteSize=off;used[i]=1;
        pthread_mutex_unlock(&lock);
        enqueue_status=AudioQueueEnqueueBuffer(q,b,GROUP,desc);
        if(enqueue_status){failed=1;retry_tick=now;dispose_queue();return;}
        queued++;
    }
    if(!started&&queued>=3){
        start_status=AudioQueueStart(q,NULL);
        if(start_status){failed=1;retry_tick=now;dispose_queue();return;}
        started=1;
    }
}
void lab_audio_log(FILE *out) {
    unsigned n,r,d,done,ct,spf,gap_count;float db;
    pthread_mutex_lock(&lock);
    n=count;r=received;d=dropped;done=returned;ct=format_ct;spf=format_spf;db=volume_db;gap_count=gaps;
    pthread_mutex_unlock(&lock);
    fprintf(out," aqCt=%u aqSpf=%u aqRx=%u aqDepth=%u aqDrop=%u aqDone=%u aqCreated=%u aqQueued=%u aqRun=%u aqFail=%u aqSession=%d aqCreate=%d aqCookie=%d aqEnqueue=%d aqStart=%d aqDb=%d aqStall=%u aqRecover=%u aqRetry=%u aqGap=%u aqHW=%u aqHWStatus=%d aqVolStatus=%d\n",
        ct,spf,r,n,d,done,created,queued,started,failed,(int)session_status,(int)create_status,(int)cookie_status,(int)enqueue_status,(int)start_status,(int)db,stalls,recoveries,recovery_attempts,gap_count,hardware_running,(int)running_status,(int)volume_status);
}
