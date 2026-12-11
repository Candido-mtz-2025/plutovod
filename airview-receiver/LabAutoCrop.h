#ifndef LAB_AUTO_CROP_H
#define LAB_AUTO_CROP_H
#include <stddef.h>
#include <stdint.h>
typedef struct { unsigned x,y; } LabInset;
static int lab_crop_dark(const uint8_t *p) { return p[0]<=18&&p[1]<=18&&p[2]<=18; }
static int lab_crop_line(const uint8_t *p,size_t stride,unsigned w,unsigned h,unsigned at,int vertical) {
    unsigned n=vertical?h:w, dark=0;
    for(unsigned i=1;i<=15;i++){
        unsigned cross=(unsigned)((size_t)n*i/16);
        unsigned x=vertical?at:cross,y=vertical?cross:at;
        dark+=lab_crop_dark(p+(size_t)y*stride+4*x);
    }
    return dark>=14;
}
static unsigned lab_crop_edge(const uint8_t *p,size_t stride,unsigned w,unsigned h,int vertical) {
    unsigned n=vertical?w:h,step=n/160;if(step<2)step=2;
    unsigned first=0,last=0,max=n/3;
    while(first<max&&lab_crop_line(p,stride,w,h,first,vertical))first+=step;
    while(last<max&&lab_crop_line(p,stride,w,h,n-1-last,vertical))last+=step;
    if(first>=max||last>=max||first<n/32||last<n/32)return 0;
    if(first>last+2*step||last>first+2*step)return 0;
    unsigned v=first<last?first:last;
    return v>2*step?v-2*step:0;
}
static LabInset lab_crop_detect(const uint8_t *p,size_t stride,unsigned w,unsigned h) {
    LabInset r={0,0};
    if(!p||w<96||h<96||stride<4*(size_t)w)return r;
    unsigned bright=0;
    for(unsigned y=1;y<=5;y++)for(unsigned x=1;x<=5;x++){
        const uint8_t *q=p+(size_t)(h*(y+2)/10)*stride+4*(w*(x+2)/10);
        if(q[0]>48||q[1]>48||q[2]>48)bright++;
    }
    if(bright<12)return r;
    r.x=lab_crop_edge(p,stride,w,h,1);r.y=lab_crop_edge(p,stride,w,h,0);
    if(r.x&&r.y){r.x=0;r.y=0;}
    return r;
}
#endif
