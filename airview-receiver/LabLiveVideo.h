#ifndef LAB_LIVE_VIDEO_H
#define LAB_LIVE_VIDEO_H
#include <stddef.h>
#include <stdint.h>
typedef struct LabLiveVideo LabLiveVideo;
/* Calls to this API must be serialized by the receiver. Never call from a
 * VideoToolbox callback. Presentation is asynchronous and bounded. */
LabLiveVideo *lab_live_create(void);
void lab_live_reset(LabLiveVideo *v,unsigned width,unsigned height);
int lab_live_push(LabLiveVideo *v,const uint8_t *annexb,size_t length);
typedef struct { unsigned width,height,decoded,presented,dropped,errors; } LabVideoStats;
void lab_live_flush(LabLiveVideo *v);
void lab_live_stats(LabLiveVideo *v,LabVideoStats *out);
void lab_live_destroy(LabLiveVideo *v);
#endif
