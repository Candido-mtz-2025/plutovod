#ifndef LAB_VIDEO_FIT_H
#define LAB_VIDEO_FIT_H
#include <stdint.h>
#include <stddef.h>
typedef struct { unsigned left,right,top,bottom; } LabEdges;
typedef struct { double x,y,w,h; } LabRect;
static inline LabRect lab_video_fit(double vw,double vh,double w,double h,LabEdges e,double zoom,int fill){
    if(vw<=0||vh<=0||w<=0||h<=0)return (LabRect){0,0,vw,vh};
    if(e.left+e.right>=w||e.top+e.bottom>=h)e=(LabEdges){0,0,0,0};
    double cw=w-e.left-e.right,ch=h-e.top-e.bottom;
    double sx=vw/cw,sy=vh/ch,s=(fill?(sx>sy?sx:sy):(sx<sy?sx:sy))*zoom;
    return (LabRect){(vw-cw*s)/2-e.left*s,(vh-ch*s)/2-e.top*s,w*s,h*s};
}
static inline unsigned lab_diff(unsigned a,unsigned b){return a>b?a-b:b-a;}
static inline const uint8_t *lab_edge_pixel(const uint8_t *p,size_t stride,unsigned w,unsigned h,unsigned at,unsigned sample,int edge){
    unsigned x,y;
    if(edge<2){x=edge==0?at:w-1-at;y=h*sample/16;}
    else {x=w*sample/16;y=edge==2?at:h-1-at;}
    return p+(size_t)y*stride+4*x;
}
/* Flat dark OR colored padding, including a one-sided Android camera cutout.
 * Compare each line against its outside color, not against a moving scene.
 * Do not crop on an all-dark/flat frame or when a strip reaches 1/4 of the axis. */
static inline int lab_flat_line(const uint8_t *p,size_t stride,unsigned w,unsigned h,unsigned at,int edge,const uint8_t *color){
    unsigned same=0;
    for(unsigned i=3;i<=13;i++){
        const uint8_t *q=lab_edge_pixel(p,stride,w,h,at,i,edge);
        same+=lab_diff(q[0],color[0])<=16&&lab_diff(q[1],color[1])<=16&&lab_diff(q[2],color[2])<=16;
    }
    return same>=10;
}
static inline unsigned lab_flat_edge(const uint8_t *p,size_t stride,unsigned w,unsigned h,int edge){
    unsigned n=edge<2?w:h,step=n/160;if(step<2)step=2;
    unsigned max=n/4,at=0;
    const uint8_t *color=lab_edge_pixel(p,stride,w,h,0,8,edge);
    while(at<max&&lab_flat_line(p,stride,w,h,at,edge,color))at+=step;
    if(at>=max||at<n/50)return 0;
    unsigned first=at>step?at-step:0;
    while(first<at&&lab_flat_line(p,stride,w,h,first,edge,color))first++;
    /* Guard two pixels of the padding; never crop into the moving image. */
    return first>2?first-2:0;
}
static inline int lab_video_edges(const uint8_t *p,size_t stride,unsigned w,unsigned h,LabEdges *out){
    *out=(LabEdges){0,0,0,0};
    if(!p||w<96||h<96||stride<4*(size_t)w)return 0;
    unsigned bright=0,lo=765,hi=0;
    for(unsigned y=3;y<=7;y++)for(unsigned x=3;x<=7;x++){
        const uint8_t *q=p+(size_t)(h*y/10)*stride+4*(w*x/10);
        unsigned v=q[0]+q[1]+q[2];if(v>144)bright++;
        if(v<lo)lo=v;
        if(v>hi)hi=v;
    }
    if(bright<8||hi-lo<32)return 0;
    out->left=lab_flat_edge(p,stride,w,h,0);out->right=lab_flat_edge(p,stride,w,h,1);
    out->top=lab_flat_edge(p,stride,w,h,2);out->bottom=lab_flat_edge(p,stride,w,h,3);
    return 1;
}
typedef struct {LabEdges active,candidate;unsigned matches;} LabEdgeState;
static inline int lab_edges_near(LabEdges a,LabEdges b){
    return lab_diff(a.left,b.left)<=4&&lab_diff(a.right,b.right)<=4&&lab_diff(a.top,b.top)<=4&&lab_diff(a.bottom,b.bottom)<=4;
}
static inline void lab_edge_update(LabEdgeState *s,LabEdges e,int valid){
    if(!valid)return;
    if(!s->matches||!lab_edges_near(s->candidate,e)){s->candidate=e;s->matches=1;}
    else if(s->matches<3)s->matches++;
    if(s->matches>=3)s->active=s->candidate;
}
#endif
