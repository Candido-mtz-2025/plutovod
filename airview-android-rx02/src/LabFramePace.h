#ifndef LAB_FRAME_PACE_H
#define LAB_FRAME_PACE_H
#include <stdint.h>

/* Units: monotonic milliseconds, except media PTS in nanoseconds.
 * 1 preserves RX61/62; 2 is a guarded extension for the immediately
 * following source frame, on the adjacent 60Hz tick only. */
static inline unsigned lab_frame_pace_decision(double elapsedMs, double ageMs,
    double tickMs, double costMs, double previousCostMs, double vsyncGapMs,
    uint64_t pts, uint64_t lastPts, unsigned extensionBlocked)
{
    double predicted=elapsedMs+costMs;
    if(!(elapsedMs>=0 && ageMs>=0 && costMs>0 && costMs<=20 &&
         tickMs>=10 && tickMs<=20 && predicted<25 &&
         predicted+tickMs>=25 && predicted+tickMs<=42))return 0;
    if(ageMs<=10)return 1;
    if(extensionBlocked || !(tickMs>=15 && tickMs<=19 &&
         ageMs<=14 && ageMs<=tickMs-2 &&
         vsyncGapMs>=tickMs*0.75 && vsyncGapMs<=tickMs*1.25 &&
         previousCostMs>0 && previousCostMs<=20) ||
         !lastPts || pts<=lastPts || pts-lastPts<25000000ULL ||
         pts-lastPts>=42000000ULL)return 0;
    /* Both of the two most recent render costs must predict a short
     * gap now and a normal gap if we wait one refresh. No extra queue. */
    double other=elapsedMs+previousCostMs;
    return other<25 && other+tickMs>=25 && other+tickMs<42 &&
           predicted+tickMs<42 ? 2 : 0;
}
/* Saturating session guard: success clears only an untripped streak. */
static inline unsigned lab_frame_pace_strikes(unsigned strikes, int good) {
    return strikes>=3 ? 3 : good ? 0 : strikes+1;
}
#endif
