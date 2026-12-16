#ifndef LAB_AUDIO_H
#define LAB_AUDIO_H
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
/* begin/end/pump/log: main thread. Input callbacks: receiver threads.
   End is called only after receiver threads have stopped. */
void lab_audio_begin(void);
/* Main thread, once before a new receiver session starts. */
void lab_audio_set_delay_ms(unsigned ms);
void lab_audio_end(void);
void lab_audio_format(unsigned ct,unsigned spf);
void lab_audio_flush(void);
void lab_audio_receive(unsigned ct,const void *bytes,size_t len);
void lab_audio_receive_timed(unsigned ct,const void *bytes,size_t len,uint64_t pts);
typedef struct { int av,valid,feed,feedValid; unsigned generation; } LabAudioSyncReading;
LabAudioSyncReading lab_audio_sync_log(FILE *out,uint64_t videoPts,uint64_t videoTick);
void lab_audio_transport_skip(void);
void lab_audio_volume(float db);
double lab_audio_get_volume(void);
int lab_audio_request_skew_repair(unsigned generation);
void lab_audio_pump(void);
void lab_audio_log(FILE *out);
#endif
