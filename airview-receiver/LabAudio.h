#ifndef LAB_AUDIO_H
#define LAB_AUDIO_H
#include <stddef.h>
#include <stdio.h>
/* begin/end/pump/log: main thread. Input callbacks: receiver threads.
   End is called only after receiver threads have stopped. */
void lab_audio_begin(void);
void lab_audio_end(void);
void lab_audio_format(unsigned ct,unsigned spf);
void lab_audio_flush(void);
void lab_audio_receive(unsigned ct,const void *bytes,size_t len);
void lab_audio_volume(float db);
double lab_audio_get_volume(void);
void lab_audio_pump(void);
void lab_audio_log(FILE *out);
#endif
