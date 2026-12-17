#include <assert.h>
#include <stdio.h>
#include "LabFramePace.h"
#define PTS 1000000000ULL
#define D(elapsed,age,tick,cost,prev,gap,pts,last,blocked) \
    lab_frame_pace_decision(elapsed,age,tick,cost,prev,gap,pts,last,blocked)

int main(void) {
    /* Three consecutive poor outcomes latch the guard; a normal
     * outcome before the third clears the streak. Clear resets externally. */
    unsigned strikes=0;
    assert((strikes=lab_frame_pace_strikes(strikes,0))==1);
    assert((strikes=lab_frame_pace_strikes(strikes,0))==2);
    assert((strikes=lab_frame_pace_strikes(strikes,1))==0);
    for(int i=0;i<3;i++)strikes=lab_frame_pace_strikes(strikes,0);
    assert(strikes==3);
    assert(lab_frame_pace_strikes(strikes,1)==3);
    assert(lab_frame_pace_strikes(strikes,0)==3);
    /* Preserve the old path, even with missing PTS / previous cost. */
    assert(D(6,10,16.67,13,0,0,0,0,1)==1);
    assert(D(6,10.01,16.67,13,0,0,0,0,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS+33333333,PTS,0)==2);
    assert(D(6,14,16.67,13,14,16.67,PTS+33333333,PTS,0)==2);
    assert(D(6,14.01,16.67,13,12,16.67,PTS+33333333,PTS,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS+33333333,PTS,1)==0);
    assert(D(6,13,16.67,13,19,16.67,PTS+33333333,PTS,0)==0);
    assert(D(6,13,16.67,19,12,16.67,PTS+33333333,PTS,0)==0);
    assert(D(1,13,16.67,8,4,16.67,PTS+33333333,PTS,0)==0);
    assert(D(6,13,16.67,13,12,33.34,PTS+33333333,PTS,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS+66666666,PTS,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS,PTS,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS-1,PTS,0)==0);
    assert(D(6,13,16.67,13,12,16.67,PTS,0,0)==0);
    assert(D(6,13,10,13,12,10,PTS+33333333,PTS,0)==0);
    assert(D(6,13,15,13,12,15,PTS+33333333,PTS,0)==2);
    assert(D(6,13.1,15,13,12,15,PTS+33333333,PTS,0)==0);
    assert(D(-1,5,16.67,13,12,16.67,PTS+33333333,PTS,0)==0);
    /* Exhaustive old-path equivalence for representative timing grid;
     * every added decision is adjacent, fresh, and bounded. */
    unsigned added=0, checked=0;
    for(int elapsed=0;elapsed<=40;elapsed++)
      for(int age=0;age<=25;age++)
        for(int cost=1;cost<=25;cost++)
          for(int prev=1;prev<=25;prev++) {
            double predicted=elapsed+cost,tick=1000.0/60.0;
            unsigned old=cost<=20&&age<=10&&predicted<25&&
              predicted+tick>=25&&predicted+tick<=42;
            unsigned next=D(elapsed,age,tick,cost,prev,tick,PTS+33333333,PTS,0);
            assert((next==1)==old);
            if(next==2){
                assert(!old&&age>10&&age<=14&&prev<=20);
                assert(predicted+tick>=25&&predicted+tick<42);
                assert(elapsed+prev+tick>=25&&elapsed+prev+tick<42);
                added++;
            }
            checked++;
          }
    assert(added>0);
    printf("frame pace: %u combinations passed, %u guarded extensions\n",checked,added);
    return 0;
}
