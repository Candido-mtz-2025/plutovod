#ifndef AVX_WIRE_H
#define AVX_WIRE_H
#include <stdint.h>
#include <stddef.h>
#define AVX_PORT 48970
#define AVX_HELLO_SIZE 18
#define AVX_HEADER_SIZE 16
#define AVX_MAX_VIDEO (2u*1024u*1024u)
#define AVX_PCM_BYTES 3840u
#define AVX_VIDEO 1u
#define AVX_AUDIO 2u
typedef struct {uint32_t width,height;} AVXHello;
typedef struct {uint32_t type,length; uint64_t pts_us;} AVXPacket;
int avx_private_ipv4(uint32_t host_order);
int avx_hello(const uint8_t *bytes,size_t count,const char pin[6],AVXHello *out);
int avx_header(const uint8_t *bytes,size_t count,AVXPacket *out);
/* Session-relative sender time in ns: no local-vs-remote clock subtraction. */
typedef struct {uint64_t first,last;} AVXClock;
uint64_t avx_video_pts(AVXClock *clock,uint64_t pts_us);
#endif
