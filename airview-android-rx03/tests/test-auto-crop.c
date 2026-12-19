#include "LabAutoCrop.h"
#include <assert.h>
#include <string.h>
int main(void){
    LabCropState s={0};
    LabInset bars={0,40},zero={0,0};
    for(int i=0;i<3;i++)lab_crop_update(&s,bars,0);
    assert(s.active.y==40);
    for(int i=0;i<20;i++)lab_crop_update(&s,zero,0);
    assert(s.active.y==40);
    lab_crop_update(&s,zero,1);assert(s.active.y==40);
    lab_crop_update(&s,zero,0);assert(s.active.y==40);
    lab_crop_update(&s,zero,1);lab_crop_update(&s,zero,1);
    assert(!s.active.y&&s.cooldown==6);
    for(int i=0;i<6;i++)lab_crop_update(&s,bars,0);
    assert(!s.active.y);
    for(int i=0;i<3;i++)lab_crop_update(&s,bars,0);
    assert(s.active.y==40);
    static uint8_t pixels[320*240*4];
    memset(pixels,0,sizeof(pixels));
    for(unsigned y=40;y<200;y++)memset(pixels+y*320*4,100,320*4);
    LabInset found=lab_crop_detect(pixels,320*4,320,240);
    assert(found.y>0&&!found.x);
    assert(!lab_crop_has_content(pixels,320*4,320,240,found));
    memset(pixels,100,sizeof(pixels));
    assert(lab_crop_has_content(pixels,320*4,320,240,found));
    return 0;
}
