#include "fifo.h"
#include <string.h>
void lab_audio_fifo_reset(LabAudioFifo *q) { if(q) memset(q,0,sizeof(*q)); }
int lab_audio_fifo_push(LabAudioFifo *q,const void *data,size_t len,uint64_t timestamp) {
    if(!q||!data||!len||len>LAB_AUDIO_PACKET_MAX)return 0;
    if(q->count==LAB_AUDIO_SLOTS){q->read=(q->read+1)%LAB_AUDIO_SLOTS;q->count--;q->dropped++;}
    LabAudioPacket *p=&q->slots[(q->read+q->count)%LAB_AUDIO_SLOTS];
    p->timestamp=timestamp;p->len=len;memcpy(p->data,data,len);q->count++;return 1;
}
int lab_audio_fifo_pop(LabAudioFifo *q,LabAudioPacket *out) {
    if(!q||!out||!q->count)return 0;
    LabAudioPacket *p=&q->slots[q->read];
    out->timestamp=p->timestamp;out->len=p->len;memcpy(out->data,p->data,p->len);
    q->read=(q->read+1)%LAB_AUDIO_SLOTS;q->count--;return 1;
}
