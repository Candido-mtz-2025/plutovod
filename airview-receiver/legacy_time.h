#ifndef AIRVIEW_LEGACY_TIME_H
#define AIRVIEW_LEGACY_TIME_H
#include <time.h>
#include <sys/time.h>
#include <mach/mach_time.h>
#include <errno.h>
/* iOS 5 has gettimeofday and mach_absolute_time but not POSIX clock_gettime.
 * Use explicit lab names so no new system-symbol dependency is introduced. */
#ifndef CLOCK_REALTIME
#define CLOCK_REALTIME 0
#endif
#ifndef CLOCK_MONOTONIC
#define CLOCK_MONOTONIC 6
#endif
static inline int lab_clock_gettime(int which,struct timespec *out) {
    if (!out) { errno=EINVAL; return -1; }
    if (which==CLOCK_REALTIME) {
        struct timeval t;
        if (gettimeofday(&t,0)) return -1;
        out->tv_sec=t.tv_sec; out->tv_nsec=t.tv_usec*1000L; return 0;
    }
    if (which==CLOCK_MONOTONIC) {
        mach_timebase_info_data_t tb;
        if (mach_timebase_info(&tb)!=0 || !tb.denom) {errno=EIO;return -1;}
        uint64_t tick=mach_absolute_time();
        long double ns=(long double)tick*tb.numer/tb.denom;
        out->tv_sec=(time_t)(ns/1000000000.0L);
        out->tv_nsec=(long)(ns-(long double)out->tv_sec*1000000000.0L);
        return 0;
    }
    errno=EINVAL; return -1;
}
#define clock_gettime lab_clock_gettime
#endif
