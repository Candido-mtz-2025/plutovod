#ifndef AVX_SERVER_H
#define AVX_SERVER_H
#include "AVXWire.h"
#include <stdint.h>
typedef struct AVXServer AVXServer;
enum { AVX_WAITING=0, AVX_CONNECTED=1, AVX_ENDED=2, AVX_REJECTED=3, AVX_ERROR=4 };
typedef struct {
    int (*begin)(void *ctx,const AVXHello *hello);
    int (*packet)(void *ctx,const AVXPacket *packet,const uint8_t *bytes);
    void (*end)(void *ctx);
} AVXCallbacks;
/* Bind a single private IPv4 interface, host-order address/netmask.
 * Only one authenticated session per start; stop joins the worker.
 * Callback payload lifetime ends when callback returns. */
AVXServer *avx_server_start(uint32_t address,uint32_t netmask,uint16_t port,const char pin[6],AVXCallbacks cb,void *ctx);
int avx_server_state(AVXServer *s);
void avx_server_stop(AVXServer *s);
#endif
