#include "fifo.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static LabAudioFifo q;
int main(void){
    LabAudioPacket out;unsigned char data[LAB_AUDIO_PACKET_MAX+1];memset(data,42,sizeof(data));
    lab_audio_fifo_reset(&q);
    assert(!lab_audio_fifo_pop(&q,&out));
    assert(!lab_audio_fifo_push(&q,data,0,0));
    assert(!lab_audio_fifo_push(&q,data,sizeof(data),0));
    assert(!lab_audio_fifo_push(&q,NULL,1,0));
    for(unsigned i=0;i<LAB_AUDIO_SLOTS+7;i++){data[0]=(unsigned char)i;assert(lab_audio_fifo_push(&q,data,LAB_AUDIO_PACKET_MAX,i));}
    assert(q.count==LAB_AUDIO_SLOTS&&q.dropped==7);
    for(unsigned i=7;i<LAB_AUDIO_SLOTS+7;i++){assert(lab_audio_fifo_pop(&q,&out));assert(out.timestamp==i&&out.len==LAB_AUDIO_PACKET_MAX&&out.data[0]==i&&out.data[1]==42);}
    assert(!lab_audio_fifo_pop(&q,&out));
    for(unsigned i=0;i<1000;i++){assert(lab_audio_fifo_push(&q,data,1,i));assert(lab_audio_fifo_pop(&q,&out));assert(out.timestamp==i);}
    assert(lab_audio_fifo_push(&q,data,1,9));lab_audio_fifo_reset(&q);assert(!lab_audio_fifo_pop(&q,&out)&&q.dropped==0);
    puts("AUDIO_FIFO_TEST_OK");return 0;
}
