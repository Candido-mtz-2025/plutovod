#ifndef LAB_AUDIO_FIFO_H
#define LAB_AUDIO_FIFO_H
#include <stdint.h>
#include <stddef.h>
#define LAB_AUDIO_SLOTS 32
#define LAB_AUDIO_PACKET_MAX 4096
typedef struct { uint64_t timestamp; size_t len; unsigned char data[LAB_AUDIO_PACKET_MAX]; } LabAudioPacket;
typedef struct { LabAudioPacket slots[LAB_AUDIO_SLOTS]; unsigned read,count; uint64_t dropped; } LabAudioFifo;
/* Caller serializes all operations. No allocation or blocking inside FIFO. */
void lab_audio_fifo_reset(LabAudioFifo *q);
int lab_audio_fifo_push(LabAudioFifo *q,const void *data,size_t len,uint64_t timestamp);
int lab_audio_fifo_pop(LabAudioFifo *q,LabAudioPacket *out);
#endif
