#include "LabVideoFit.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static void check(unsigned w,unsigned h,unsigned strip){
    size_t stride=4*w;
    uint8_t *p=calloc(h,stride);assert(p);
    for(unsigned y=0;y<h;y++)for(unsigned x=0;x<w;x++){
        uint8_t *q=p+y*stride+4*x;
        if(x<strip){q[0]=64;q[1]=36;q[2]=52;}
        else {q[0]=q[1]=q[2]=70+(x+y)%130;}
        q[3]=255;
    }
    LabEdges e;assert(lab_video_edges(p,stride,w,h,&e));
    assert(e.left>=strip-4&&e.left<=strip&&e.right==0&&e.top==0&&e.bottom==0);
    LabEdgeState s={0};for(int i=0;i<3;i++)lab_edge_update(&s,e,1);
    assert(s.active.left==e.left);
    LabRect r=lab_video_fit(1024,768,w,h,s.active,1,0);
    double scale=r.w/w;
    assert(r.x+e.left*scale>-0.01&&r.x+e.left*scale<0.01);
    assert(r.x+r.w>1023.99&&r.x+r.w<1024.01);
    assert(r.h<768&&r.y>0);
    LabRect fill=lab_video_fit(1024,768,w,h,e,1,1);assert(fill.h>=768&&fill.w>1024);
    memset(p,0,h*stride);assert(!lab_video_edges(p,stride,w,h,&e));
    lab_edge_update(&s,e,0);assert(s.active.left>0);free(p);
}
int main(void){check(848,384,48);check(1280,576,72);
    LabRect p=lab_video_fit(1024,768,576,1280,(LabEdges){0,0,0,0},1,0);
    assert(p.h==768&&p.w<1024);puts("Auto crop one-sided colored edges, fit SD/HD, manual fill, portrait: PASS");}
