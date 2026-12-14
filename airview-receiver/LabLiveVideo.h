#ifndef LAB_LIVE_VIDEO_H
#define LAB_LIVE_VIDEO_H
#include <stddef.h>
#include <stdint.h>
/* Keep the original 720p-class budget; allow only the one-macroblock
 * landscape/portrait extension observed in cropped AirPlay SPS dimensions. */
static inline int lab_live_size_allowed(size_t w,size_t h) {
    if(!w||!h||w>1296||h>1296)return 0;
    if(w<=1280&&h<=1280&&(uint64_t)w*h<=1280u*720u)return 1;
    return (w>1280&&h<=720)||(h>1280&&w<=720);
}
typedef struct LabLiveVideo LabLiveVideo;
void lab_live_set_fullhd_trial(LabLiveVideo *v,int enabled);
void lab_live_set_yuv_trial(LabLiveVideo *v,int enabled);
void lab_live_set_intermediate(LabLiveVideo *v,unsigned mode);
int lab_live_accepts_size(LabLiveVideo *v,size_t w,size_t h);
/* Calls to this API must be serialized by the receiver. Never call from a
 * VideoToolbox callback. Presentation is asynchronous and bounded. */
LabLiveVideo *lab_live_create(void);
void lab_live_reset(LabLiveVideo *v,unsigned width,unsigned height);
void lab_live_set_pts(LabLiveVideo *v,uint64_t pts);
void lab_live_set_input_lag(LabLiveVideo *v,int lagMs,int valid);
int lab_live_push(LabLiveVideo *v,const uint8_t *annexb,size_t length);
typedef struct { unsigned width,height,decoded,presented,dropped,errors; } LabVideoStats;
void lab_live_flush(LabLiveVideo *v);
void lab_live_stats(LabLiveVideo *v,LabVideoStats *out);
/* Single receiver diagnostic counters, independent of decoder locks. */
typedef enum { LAB_RX, LAB_RETURN, LAB_CONVERT, LAB_SETUP, LAB_DECODE,
    LAB_WAIT, LAB_COPY, LAB_IDLE, LAB_RESET, LAB_FLUSH, LAB_KEYWAIT,
    LAB_NODIMS, LAB_PAUSE, LAB_RESUME, LAB_PRESENT, LAB_IMAGE, LAB_EMPTY,
    LAB_BAD, LAB_DIM, LAB_FEEDBACK, LAB_TIMEOUT, LAB_RENEW, LAB_TEARDOWN, LAB_CLOSED, LAB_TCPEND, LAB_VIDEORESET, LAB_CONNRESET, LAB_COPY_SKIP, LAB_AUDIO_PACKET, LAB_AUDIO_FORMAT, LAB_AUDIO_FLUSH, LAB_SETUP_VIDEO, LAB_SETUP_AUDIO, LAB_SETUP_UNKNOWN, LAB_NTP_FAIL, LAB_NTP_UPDATE, LAB_AUDIO_UDP, LAB_AUDIO_SYNC, LAB_AUDIO_SOCKET_FAIL, LAB_AUDIO_MARKER } LabDiagEvent;
typedef struct {
    unsigned rx,returned,presented,images,keywait,nodims,resets,flushes,pauses,resumes,empty,bad,dimensions;
    unsigned spsWidth,spsHeight;
    unsigned feedback,timeouts,renewals,teardowns,closed,tcpends,videoResets,connResets;
    unsigned skippedCopies,teardownAudio,teardownVideo;
    unsigned audioPackets,audioFormats,audioFlushes,audioCodec;
    unsigned setupVideo,setupAudio,setupUnknown,ntpFail,ntpUpdate;
    unsigned audioUdp,audioSync,audioSocketFail,audioMarkers;
    unsigned attemptedWidth,attemptedHeight,rejectedSize,rejectedSps,vtFailures;
    int spsResult,vtStatus,vtCallbackStatus;
    int resetType,connReason,lagMs,lagValid,workMs,peakWorkMs;
    int stage,lastResult;
    uint64_t presentPts,presentTick;
    unsigned catchup,catchupEntries,catchupSkips,copyFPS,selectedFPS;
    unsigned decodeUs,copyUs,decodeSamples,copySamples,copyBytes,sourceBytes,pixelFormat;
    uint64_t decodeTotalUs,copyTotalUs,vtSubmitTotalUs,vtWaitTotalUs;
    unsigned gpuActive,gpuFrames,gpuRenderUs,gpuRenderSamples,gpuRenderFailures;
    uint64_t gpuRenderTotalUs;
    /* RX49: monotonic callback and GPU stage totals, no media data. */
    unsigned cbSamples,cbGapSamples,cbIdleSamples,cbPtsSamples,cbOverlap;
    uint64_t cbTotalUs,cbLockTotalUs,cbPushTotalUs,cbGapTotalUs,cbIdleTotalUs,cbPtsTotalUs;
    unsigned gpuStageSamples;
    uint64_t gpuTextureTotalUs,gpuFinishTotalUs,gpuPresentTotalUs,gpuFlushTotalUs;
    int gpuRenderStatus;
    unsigned videoDelay,videoHoldMs,videoQueue,videoOverflow;
    unsigned gpuHoldQueue,gpuHoldPeak,gpuHoldOverflow,gpuHoldMs;
    unsigned fullHDTrial,fullHDBlocked,pendingReplace;
    unsigned presentDriver,presentGapMs,presentGapPeakMs,presentStutters;
    unsigned paceEnabled,paceActive,paceDefers,gapShort,gapNormal,gapLong,gapVeryLong;
} LabDiag;
void lab_diag_event(LabDiagEvent e,int result);
void lab_diag_format(unsigned w,unsigned h);
void lab_diag_work(int elapsedMs,int lagMs,int valid);
void lab_diag_cb_begin(double now,uint64_t pts);
void lab_diag_cb_end(double now,double elapsed,double lockWait,double push);
void lab_live_set_presentation_limit(LabLiveVideo *v,unsigned fps);
void lab_live_set_video_delay(LabLiveVideo *v,unsigned ms);
void lab_diag_snapshot(LabDiag *out);
void lab_diag_reset(void);
void lab_live_destroy(LabLiveVideo *v);
#endif
