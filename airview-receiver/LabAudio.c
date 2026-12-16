#include "LabAudio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>
#include <string.h>
#include <math.h>
#include <stdint.h>
#include <mach/mach_time.h>
enum { PACKET_MAX=2048, RING_COUNT=64, GROUP=4, SLOTS=8 };
typedef struct { unsigned size; uint64_t pts,arrival; unsigned char bytes[PACKET_MAX]; } Packet;
/* Diagnostic-only mapping of enqueued sample positions to sender timestamps. */
enum { MAP_COUNT=64, GROUP_FRAMES=GROUP*480 };
typedef struct { uint64_t group,pts; double start; unsigned valid; } ClockMap;
static ClockMap clockMap[MAP_COUNT];
static unsigned timedMaps,timedMissing,timedFallback,timedDisabled;
static OSStatus timedStatus;
static double lastActualStart;
static unsigned lastActualFlags;
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static Packet ring[RING_COUNT];
static unsigned head,count,generation,format_ct,format_spf,active,received,dropped,returned;
static float volume_db=-18.0f;
/* Queue lifetime, allocation and enqueue are main-thread-only. The output
   callback only releases a buffer slot under lock. Never dispose under lock. */
static AudioQueueRef queue;
static AudioQueueTimelineRef timeline;
static OSStatus timeline_status;
static uint64_t lastEnqueuedPts;
static AudioQueueBufferRef buffers[SLOTS];
static unsigned used[SLOTS];
static unsigned seen_generation,queued,started,failed,created;
static unsigned delay_ms,delay_waits;
static unsigned recovery_attempts,recoveries,stalls,watch_done,watch_rx;
static uint64_t watch_tick,retry_tick,last_packet_tick,query_tick;
static unsigned gaps,stopped_checks,hardware_running,transportSkips,idleResets;
/* RX59: audio-only recovery when the playback clock runs beyond the
   last actually enqueued sample range, despite incoming packets. */
static unsigned clockBadStreak,clockBadWindow,clockWatchRx,clockWatchDone,clockRepairPending;
static float appliedVolume;
static unsigned appliedVolumeValid;
static unsigned clockRepairs,clockWindowRepairs;
static uint64_t clockLastRepair,clockWindowTick;
static int clockAheadMs;
/* RX62: one bounded, evidence-gated A/V rebase per receiver session. */
static unsigned skewPending,skewGeneration,skewRequests,skewRepairs,skewCancels;
static uint64_t skewTick;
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
    if(old){if(timeline)AudioQueueDisposeTimeline(old,timeline);AudioQueueStop(old,1);AudioQueueDispose(old,1);}
    timeline=NULL;timeline_status=0;lastEnqueuedPts=0;
    started=0;queued=0;memset(clockMap,0,sizeof(clockMap));
    lastActualStart=-1;lastActualFlags=0;
    clockBadStreak=clockBadWindow=clockWatchRx=clockWatchDone=clockRepairPending=0;
    appliedVolumeValid=0;
    if(skewPending){skewPending=0;skewCancels++;}
    clockAheadMs=0;
}
void lab_audio_begin(void) {
    dispose_queue();
    pthread_mutex_lock(&lock);
    active=1;head=count=received=dropped=returned=transportSkips=0;
    format_ct=format_spf=0;volume_db=-18.0f;generation++;
    pthread_mutex_unlock(&lock);
    seen_generation=0;failed=created=0;delay_ms=delay_waits=0;
    timedMaps=timedMissing=timedFallback=timedDisabled=0;timedStatus=0;
    recovery_attempts=recoveries=stalls=watch_done=watch_rx=0;
    watch_tick=retry_tick=last_packet_tick=query_tick=0;mach_timebase_info(&audio_timebase);
    gaps=stopped_checks=hardware_running=idleResets=0;running_status=volume_status=0;
    clockRepairs=clockWindowRepairs=0;clockLastRepair=clockWindowTick=0;
    skewPending=skewGeneration=skewRequests=skewRepairs=skewCancels=0;skewTick=0;
    session_status=create_status=cookie_status=enqueue_status=start_status=0;
}
void lab_audio_set_delay_ms(unsigned ms) { if(!queue)delay_ms=(ms==40||ms==80)?ms:0; }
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
void lab_audio_receive(unsigned ct,const void *bytes,size_t len) { lab_audio_receive_timed(ct,bytes,len,0); }
void lab_audio_receive_timed(unsigned ct,const void *bytes,size_t len,uint64_t pts) {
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
    p->size=(unsigned)len;p->pts=pts;p->arrival=now;memcpy(p->bytes,bytes,len);count++;
    pthread_mutex_unlock(&lock);
}
void lab_audio_transport_skip(void) {
    pthread_mutex_lock(&lock);if(active)transportSkips++;pthread_mutex_unlock(&lock);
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
    timeline_status=AudioQueueCreateTimeline(q,&timeline);
    if(timeline_status)timeline=NULL;
    created++;return 1;
}
int lab_audio_request_skew_repair(unsigned gen) {
    /* Main-thread call after a sustained valid clock/PTS measurement.
       Never try to fix sender lateness with a queue restart. */
    if(skewRequests||!queue||!started||failed||clockRepairPending||clockAheadMs||gen!=seen_generation)return 0;
    uint64_t now=mach_absolute_time();
    unsigned busy=0,ready;
    pthread_mutex_lock(&lock);
    for(unsigned k=0;k<SLOTS;k++)busy+=used[k]!=0;
    ready=active&&format_ct==8&&gen==generation&&!busy&&last_packet_tick&&
        now>=last_packet_tick&&elapsed_seconds(now,last_packet_tick)<0.08;
    pthread_mutex_unlock(&lock);
    if(!ready)return 0;
    skewRequests++;skewGeneration=gen;skewTick=now;skewPending=1;
    return 1;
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
    /* RX60: a silent or paused sender is not a failed decoder. Close a
       drained queue after 350ms without valid packets; wait for fresh
       prefill instead of letting its clock run indefinitely. */
    if(queue&&started){
        unsigned idle=0;
        pthread_mutex_lock(&lock);
        if(g==generation&&last_packet_tick&&elapsed_seconds(now,last_packet_tick)>=0.35){
            unsigned busy=0;
            for(i=0;i<SLOTS;i++)busy+=used[i]!=0;
            if(!busy&&count<GROUP){
                dropped+=count;head=count=0;last_packet_tick=0;idle=1;
            }
        }
        pthread_mutex_unlock(&lock);
        if(idle){
            idleResets++;dispose_queue();failed=0;retry_tick=0;
            query_tick=0;stopped_checks=hardware_running=0;
            watch_tick=now;watch_rx=rx;watch_done=done;
            return;
        }
    }
    /* Preserve the proven 12-packet startup reserve. While the mapped
       old queue has >=180ms of lead over playback (verified by caller),
       collect a fresh group reserve for at most 200ms. No network or
       video reset. Abort on silence, generation change or clock failure.
       The current queue continues playing while reserve is collected. */
    if(skewPending){
        unsigned fresh=0,busy=0,currentGeneration;
        pthread_mutex_lock(&lock);
        currentGeneration=generation;n=count;
        for(i=0;i<SLOTS;i++)busy+=used[i]!=0;
        fresh=last_packet_tick&&now>=last_packet_tick&&
            elapsed_seconds(now,last_packet_tick)<0.08;
        pthread_mutex_unlock(&lock);
        if(!queue||!started||failed||clockRepairPending||!fresh||
           g!=currentGeneration||g!=skewGeneration||elapsed_seconds(now,skewTick)>=0.20){
            skewPending=0;skewCancels++;
        }else if(!busy){
            if(n<GROUP*3)return;
            /* Rebase only after the replacement reserve is already here.
               Do not discard the ring or manufacture timestamps. */
            skewPending=0;skewRepairs++;
            dispose_queue();
            watch_tick=now;watch_rx=rx;watch_done=done;
            query_tick=0;stopped_checks=hardware_running=0;
        }
    }
    /* Only the main-thread pump owns queue disposal. Do not flush the
       packet ring, reconnect AirPlay, or touch the video session. */
    if(clockRepairPending){
        clockRepairPending=0;
        unsigned busy=0,currentGeneration;
        pthread_mutex_lock(&lock);
        for(i=0;i<SLOTS;i++)busy+=used[i]!=0;
        currentGeneration=generation;
        pthread_mutex_unlock(&lock);
        if(queue&&started&&!failed&&!busy&&g==currentGeneration&&g==seen_generation){
            if(!clockWindowTick||elapsed_seconds(now,clockWindowTick)>=60.0){
                clockWindowTick=now;clockWindowRepairs=0;
            }
            if(clockWindowRepairs<2&&(!clockLastRepair||elapsed_seconds(now,clockLastRepair)>=20.0)){
                clockRepairs++;clockWindowRepairs++;clockLastRepair=now;
                dispose_queue();
                watch_tick=now;watch_done=done;watch_rx=rx;
                query_tick=0;stopped_checks=hardware_running=0;
                /* Existing prefill/start path below rebuilds the clock;
                   no one-second failure backoff for a healthy API. */
            }
        }
    }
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
        /* Prefill three complete groups before opening the hardware queue. */
        if(n<GROUP*3)return;
        if(!open_queue(spf)){failed=1;retry_tick=now;return;}
    }
    q=queue;
    if(!appliedVolumeValid||db!=appliedVolume){
        volume_status=AudioQueueSetParameter(q,kAudioQueueParam_Volume,db<=-144?0.0f:powf(10.0f,db/20.0f));
        if(!volume_status){appliedVolume=db;appliedVolumeValid=1;}
    }
    for(i=0;i<SLOTS;i++){
        AudioStreamPacketDescription desc[GROUP]; unsigned off=0;
        uint64_t firstPts=0;unsigned mapValid=1;
        pthread_mutex_lock(&lock);
        if(g!=generation||count<GROUP){pthread_mutex_unlock(&lock);break;}
        /* Optional bounded residence time in the existing packet ring.
           Do not reorder/drop packets, retimestamp, or alter AAC/queue startup. */
        if(delay_ms&&elapsed_seconds(mach_absolute_time(),ring[(head+GROUP-1)%RING_COUNT].arrival)<(double)delay_ms/1000.0){
            delay_waits++;pthread_mutex_unlock(&lock);break;
        }
        if(used[i]){pthread_mutex_unlock(&lock);continue;}
        AudioQueueBufferRef b=buffers[i];
        for(j=0;j<GROUP;j++){
            Packet *p=&ring[head];desc[j].mStartOffset=off;
            if(j==0)firstPts=p->pts;
            if(!p->pts||!firstPts)mapValid=0;
            else { double err=(double)p->pts-(double)firstPts-(double)j*480.0*1e9/44100.0;if(fabs(err)>5000000.0)mapValid=0; }
            desc[j].mVariableFramesInPacket=480;desc[j].mDataByteSize=p->size;
            memcpy((unsigned char *)b->mAudioData+off,p->bytes,p->size);
            off+=p->size;head=(head+1)%RING_COUNT;count--;
        }
        b->mAudioDataByteSize=off;used[i]=1;
        pthread_mutex_unlock(&lock);
        /* Request the actual playback sample position without specifying a
           start time, trimming frames, or changing queue parameters. */
        AudioTimeStamp actual;memset(&actual,0,sizeof(actual));
        if(!timedDisabled){
            timedStatus=AudioQueueEnqueueBufferWithParameters(q,b,GROUP,desc,0,0,0,NULL,NULL,&actual);
            enqueue_status=timedStatus;
            if(timedStatus){
                /* Do not retry the same buffer: recover via existing path
                   and use the original enqueue API for this session. */
                timedDisabled=1;timedFallback++;
            }
        }else enqueue_status=AudioQueueEnqueueBuffer(q,b,GROUP,desc);
        if(enqueue_status){failed=1;retry_tick=now;dispose_queue();return;}
        lastActualFlags=(unsigned)actual.mFlags;
        unsigned actualValid=!timedDisabled&&(actual.mFlags&kAudioTimeStampSampleTimeValid)&&
            isfinite(actual.mSampleTime)&&actual.mSampleTime>=0;
        lastActualStart=actualValid?actual.mSampleTime:-1;
        if(actualValid)timedMaps++;else timedMissing++;
        clockMap[queued%MAP_COUNT]=(ClockMap){queued,firstPts,lastActualStart,mapValid&&actualValid};
        lastEnqueuedPts=mapValid?firstPts+(uint64_t)((GROUP-1)*480.0*1e9/44100.0):0;
        queued++;
    }
    if(!started&&queued>=3){
        start_status=AudioQueueStart(q,NULL);
        if(start_status){failed=1;retry_tick=now;dispose_queue();return;}
        started=1;
    }
}
LabAudioSyncReading lab_audio_sync_log(FILE *out,uint64_t videoPts,uint64_t videoTick) {
    unsigned busy=0,i,gen,depth,rx,done;
    pthread_mutex_lock(&lock);
    for(i=0;i<SLOTS;i++)busy+=used[i]!=0;
    gen=generation;depth=count;rx=received;done=returned;
    pthread_mutex_unlock(&lock);
    AudioTimeStamp stamp;memset(&stamp,0,sizeof(stamp));Boolean discontinuity=0;
    OSStatus status=-1;int valid=0,av=0,feed=0,feedValid=0;double sample=-1;
    unsigned mapValid=0;uint64_t clockGroup=0;
    double age=elapsed_seconds(mach_absolute_time(),videoTick);
    if(queue&&started&&gen==seen_generation){
        status=AudioQueueGetCurrentTime(queue,timeline,&stamp,&discontinuity);
        if(!status&&(stamp.mFlags&kAudioTimeStampSampleTimeValid)&&isfinite(stamp.mSampleTime))sample=stamp.mSampleTime;
        if(discontinuity)memset(clockMap,0,sizeof(clockMap));
        if(!status&&!discontinuity&&sample>=0){
            ClockMap match={0,0,0,0};unsigned matches=0;
            unsigned available=queued<MAP_COUNT?queued:MAP_COUNT;
            for(unsigned k=0;k<available;k++){
                uint64_t g=(uint64_t)queued-1-k;
                ClockMap m=clockMap[g%MAP_COUNT];
                if(m.valid&&m.group==g&&sample>=m.start&&sample<m.start+GROUP_FRAMES){
                    match=m;matches++;
                }
            }
            /* No extrapolation through gaps, invalid starts or overlapping
               ranges. An unmatched clock is not evidence of zero delay. */
            mapValid=matches==1;
            if(mapValid){clockGroup=match.group;
                if(videoPts&&videoTick&&age<0.2){
                    double audioPts=(double)match.pts+(sample-match.start)*1e9/44100.0;
                    double diff=(audioPts-(double)videoPts)/1e6;
                    if(fabs(diff)<2000){av=(int)diff;valid=1;}
                }
            }
        }
    }
    if(queue&&started&&gen==seen_generation&&lastEnqueuedPts&&videoPts&&videoTick&&age<0.2){
        double d=((double)lastEnqueuedPts-(double)videoPts)/1e6;
        if(fabs(d)<2000){feed=(int)d;feedValid=1;}
    }
    /* A missing PTS map alone is not a failure. Require a valid sample
       clock, a real enqueue position, an empty buffer queue, incoming
       audio and progressing callbacks. A bounded rolling window avoids
       restarting on an isolated timestamp spike.
       This is independent of the optional A/V skew repair. */
    clockAheadMs=0;
    if(queue&&started&&gen==seen_generation&&!status&&!discontinuity&&sample>=0&&lastActualStart>=0){
        double ahead=(sample-lastActualStart-GROUP_FRAMES)*1000.0/44100.0;
        if(ahead>0&&ahead<60000.0)clockAheadMs=(int)ahead;
    }
    /* RX60: persistent underrun can alternate above/below a hard cutoff.
       Four of six valid traffic samples outside the enqueued range,
       with a current bad sample, are needed. Reset history on silence. */
    unsigned flowing=queue&&started&&gen==seen_generation&&!status&&!discontinuity&&sample>=0&&lastActualStart>=0&&clockWatchRx&&rx-clockWatchRx>=GROUP*4&&done!=clockWatchDone;
    unsigned clockBad=flowing&&!busy&&clockAheadMs>=40;
    if(flowing)clockBadWindow=((clockBadWindow<<1)|(clockBad?1u:0u))&0x3fu;
    else clockBadWindow=0;
    clockBadStreak=0;for(unsigned bit=0;bit<6;bit++)clockBadStreak+=(clockBadWindow>>bit)&1u;
    clockWatchRx=rx;clockWatchDone=done;
    if(clockBad&&clockBadStreak>=4)clockRepairPending=1;
    if(out){
    /* 0 valid; 1 no active queue; 2 generation mismatch; 3 clock error
       or discontinuity; 4 invalid sample; 5 missing/ambiguous map;
       6 stale/missing video; 7 timestamp difference outside range. */
    unsigned invalidReason=valid?0:(!queue||!started)?1:gen!=seen_generation?2:(status||discontinuity)?3:sample<0?4:!mapValid?5:(!videoPts||!videoTick||age>=0.2)?6:7;
    fprintf(out," avInvalidReason=%u aqClockAheadMs=%d aqClockBad=%u aqClockRepairs=%u",invalidReason,clockAheadMs,clockBadStreak,clockRepairs);
    fprintf(out," syncDelay=%u syncWaits=%u aqActualMaps=%u aqActualMissing=%u aqActualFallback=%u aqActualStatus=%d aqActualFlags=%u aqActualStart=%.0f aqNominalEnd=%.0f",delay_ms,delay_waits,timedMaps,timedMissing,timedFallback,(int)timedStatus,lastActualFlags,lastActualStart,(double)queued*GROUP_FRAMES);
    fprintf(out," avMs=%d avValid=%d avVideoAgeMs=%d aqBusy=%u aqClockStatus=%d aqClockDiscont=%u aqSample=%.0f aqFlags=%u aqTimeline=%d aqMapValid=%u aqClockGroup=%llu avFeedMs=%d avFeedValid=%d aqAppMs=%u",
        av,valid,videoTick?(int)(age<1000?age*1000:1000000):-1,busy,(int)status,(unsigned)discontinuity,sample,(unsigned)stamp.mFlags,(int)timeline_status,mapValid,(unsigned long long)clockGroup,feed,feedValid,(unsigned)((depth+busy*GROUP)*480.0*1000/44100.0));
    }
    return (LabAudioSyncReading){av,valid,feed,feedValid,gen};
}
void lab_audio_log(FILE *out) {
    unsigned n,r,d,done,ct,spf,gap_count,rtp_skips;float db;
    pthread_mutex_lock(&lock);
    n=count;r=received;d=dropped;done=returned;ct=format_ct;spf=format_spf;db=volume_db;gap_count=gaps;rtp_skips=transportSkips;
    pthread_mutex_unlock(&lock);
    fprintf(out," aqIdleResets=%u aqRtpSkips=%u aqSkewRequests=%u aqSkewRepairs=%u aqSkewCancels=%u aqSkewPending=%u",idleResets,rtp_skips,skewRequests,skewRepairs,skewCancels,skewPending);
    fprintf(out," aqCt=%u aqSpf=%u aqRx=%u aqDepth=%u aqDrop=%u aqDone=%u aqCreated=%u aqQueued=%u aqRun=%u aqFail=%u aqSession=%d aqCreate=%d aqCookie=%d aqEnqueue=%d aqStart=%d aqDb=%d aqStall=%u aqRecover=%u aqRetry=%u aqGap=%u aqHW=%u aqHWStatus=%d aqVolStatus=%d\n",
        ct,spf,r,n,d,done,created,queued,started,failed,(int)session_status,(int)create_status,(int)cookie_status,(int)enqueue_status,(int)start_status,(int)db,stalls,recoveries,recovery_attempts,gap_count,hardware_running,(int)running_status,(int)volume_status);
}
