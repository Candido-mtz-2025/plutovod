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
    /* The coarse scan ended at the first non-dark sample. Refine only
       the last step on each side, and retain one source pixel as a guard. */
    unsigned f=first>step?first-step:0,l=last>step?last-step:0;
    while(f<first&&lab_crop_line(p,stride,w,h,f,vertical))f++;
    while(l<last&&lab_crop_line(p,stride,w,h,n-1-l,vertical))l++;
    unsigned v=f<l?f:l;
    return v>1?v-1:0;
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
/* Verify only the region actually hidden by a previously confirmed inset.
 * A dark/ambiguous picture is not evidence that the framing changed. */
static int lab_crop_line_content(const uint8_t *p,size_t stride,unsigned w,unsigned h,unsigned at,int vertical) {
    unsigned n=vertical?h:w,bright=0;
    for(unsigned i=1;i<=15;i++){
        unsigned cross=(unsigned)((size_t)n*i/16);
        unsigned x=vertical?at:cross,y=vertical?cross:at;
        const uint8_t *q=p+(size_t)y*stride+4*x;
        if(q[0]>48||q[1]>48||q[2]>48)bright++;
    }
    return bright>=3;
}
static int lab_crop_has_content(const uint8_t *p,size_t stride,unsigned w,unsigned h,LabInset crop) {
    if(!p||w<96||h<96||stride<4*(size_t)w)return 0;
    int vertical=crop.x!=0;
    unsigned inset=vertical?crop.x:crop.y,n=vertical?w:h;
    if(!inset||inset>=n/2)return 0;
    unsigned positions[]={inset/4,inset/2,inset-1};
    for(unsigned i=0;i<3;i++){
        unsigned at=positions[i];
        if(lab_crop_line_content(p,stride,w,h,at,vertical)||
           lab_crop_line_content(p,stride,w,h,n-1-at,vertical))return 1;
    }
    return 0;
}
typedef struct { LabInset active,candidate; unsigned matches,conflicts,cooldown; } LabCropState;
static unsigned lab_crop_distance(unsigned a,unsigned b){return a>b?a-b:b-a;}
static void lab_crop_update(LabCropState *s,LabInset found,int content) {
    if(s->active.x||s->active.y){
        if(!content){s->conflicts=0;return;}
        if(++s->conflicts<2)return;
        s->active=(LabInset){0,0};s->candidate=s->active;
        s->matches=s->conflicts=0;s->cooldown=6;return;
    }
    if(s->cooldown){s->cooldown--;return;}
    if(!found.x&&!found.y){s->matches=0;s->candidate=found;return;}
    if(!s->matches||lab_crop_distance(found.x,s->candidate.x)>4||lab_crop_distance(found.y,s->candidate.y)>4){
        s->candidate=found;s->matches=1;
    }else{
        if(found.x<s->candidate.x)s->candidate.x=found.x;
        if(found.y<s->candidate.y)s->candidate.y=found.y;
        if(s->matches<3)s->matches++;
    }
    if(s->matches>=3){s->active=s->candidate;s->conflicts=0;}
}
#endif
