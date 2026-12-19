#ifndef MEDIA_CONTROLS_H
#define MEDIA_CONTROLS_H
#include <math.h>
static inline double safe_seek(double target,double duration) {
 if(!isfinite(target)||!isfinite(duration)||duration<=0)return -1;
 if(target<0)return 0;if(target>duration)return duration;return target;
}
static inline int safe_volume(double v){
 if(!isfinite(v))return 0;if(v<0)return 0;if(v>100)return 100;return (int)(v+.5);
}
#endif
