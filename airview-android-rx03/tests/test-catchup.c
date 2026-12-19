#include "LabCatchup.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>

static unsigned repeat(LabCatchupState *s,int adv,int valid,int lag,unsigned n) {
    while(n--) lab_catchup_step(s,adv,valid,lag);
    return s->cap;
}

/* Original non-advanced branch: compare all transitions, including
 * invalid timestamps and threshold boundaries. */
typedef struct {unsigned cap,late,early;} Legacy;
static unsigned legacy(Legacy *s,int valid,int lag) {
    if(valid&&lag>200) {
        s->early=0;
        if(s->late<30)s->late++;
        if(s->late>=3&&!s->cap)s->cap=8;
    } else if(!valid||lag<80) {
        s->late=0;
        if(s->early<6)s->early++;
        if(s->early>=6&&s->cap)s->cap=0;
    } else s->late=s->early=0;
    return s->cap;
}
int main(void) {
    LabCatchupState s={0};
    assert(repeat(&s,1,1,-85,300)==0);
    assert(repeat(&s,1,1,226,2)==0);
    assert(repeat(&s,1,1,226,1)==20);
    assert(repeat(&s,1,1,267,300)==20);
    assert(repeat(&s,1,1,350,11)==20);
    assert(repeat(&s,1,1,350,1)==15);
    assert(repeat(&s,1,1,479,300)==15);
    assert(repeat(&s,1,1,599,30)==15);
    assert(repeat(&s,1,1,600,11)==15);
    assert(repeat(&s,1,1,600,1)==8);
    assert(repeat(&s,1,1,500,30)==8);
    assert(repeat(&s,1,1,499,11)==8);
    assert(repeat(&s,1,1,499,1)==15);
    assert(repeat(&s,1,1,300,30)==15);
    assert(repeat(&s,1,1,299,11)==15);
    assert(repeat(&s,1,1,299,1)==20);
    assert(repeat(&s,1,1,150,30)==20);
    assert(repeat(&s,1,1,149,29)==20);
    assert(repeat(&s,1,1,149,1)==0);
    assert(repeat(&s,1,1,1000,2)==0);
    assert(repeat(&s,1,1,1000,1)==8);
    assert(repeat(&s,1,1,79,5)==8);
    assert(repeat(&s,1,1,79,1)==0);
    assert(repeat(&s,1,1,220,3)==20);
    assert(repeat(&s,0,1,220,1)==8);
    assert(repeat(&s,0,0,0,6)==0);

    /* RX63 sampled input lag: approximate one sample by 30 frames.
     * This tests the policy, not actual GPU performance or peaks between samples. */
    int trace[]={194,226,267,332,382,393,462,371,415,479,378,220,119,-40};
    memset(&s,0,sizeof(s));
    for(unsigned i=0;i<sizeof(trace)/sizeof(trace[0]);i++){
        unsigned cap=repeat(&s,1,1,trace[i],30);
        assert(cap!=8);
        if(i==1||i==2||i==3)assert(cap==20);
        if(i>=4&&i<=10)assert(cap==15);
        if(i==11)assert(cap==20);
        if(i>=12)assert(cap==0);
    }
    memset(&s,0,sizeof(s));Legacy l={0};
    uint32_t rng=1;
    const int vals[]={-300,79,80,149,150,200,201,299,300,349,350,499,500,599,600,999,1000};
    for(unsigned i=0;i<250000;i++){
        rng=rng*1664525u+1013904223u;
        int lag=vals[(rng>>8)%17],valid=(rng&15)!=0;
        assert(lab_catchup_step(&s,0,valid,lag)==legacy(&l,valid,lag));
    }
    puts("RX64 catchup tests passed: thresholds, hysteresis, sampled trace, legacy equivalence (250000 frames)");
    return 0;
}
