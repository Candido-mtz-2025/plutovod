#ifndef RECOVERY_H
#define RECOVERY_H
#include <math.h>
#define MAX_RETRIES 3
/* Preserve last observed playback time; avoid seeking with invalid or live durations. */
static inline double resume_point(double pos,double duration) {
 return isfinite(pos)&&isfinite(duration)&&pos>0&&duration>0&&pos<duration?fmax(0,pos-0.3):0;
}
/* An iOS 5 AVPlayer may not fill while paused; limit gate to 5s to avoid deadlock. */
static inline int buffer_gate(double buffered,double target,double elapsed,double remaining) {
 return buffered>=target||(remaining>0&&buffered>=remaining-.25)||elapsed>=5;
}
static inline int recoverable_error(long code){return code==-1001||code==-1005||code==-1009||code==-1004;}
static inline int should_retry(int requested,int legacy,int retries){return requested&&!legacy&&retries<MAX_RETRIES;}
#endif
