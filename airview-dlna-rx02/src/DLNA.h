#ifndef DLNA_H
#define DLNA_H
#include <stdint.h>
#include <stddef.h>
#include <pthread.h>
#define DL_URI_MAX 4096
#define DL_PORT 49202
#define DL_TYPES "http-get:*:video/mp4:*,http-get:*:video/mpeg:*,http-get:*:application/vnd.apple.mpegurl:*,http-get:*:application/x-mpegURL:*,http-get:*:audio/mpeg:*,http-get:*:audio/mp4:*"
typedef struct {char uri[DL_URI_MAX];char transport[32];char status[32];int volume,mute;double position,duration;} DLState;
typedef enum {DL_LOAD,DL_PLAY,DL_PAUSE,DL_STOP,DL_SEEK,DL_VOLUME,DL_MUTE} DLCommand;
typedef void (*DLCallback)(void*,DLCommand,const char*,double);
typedef struct {pthread_mutex_t lock;DLState state;DLCallback callback;void *opaque;uint32_t owner;} DLControl;
typedef struct DLServer DLServer;
void dl_control_init(DLControl*,DLCallback,void*);
void dl_control_destroy(DLControl*);
void dl_snapshot(DLControl*,DLState*);
void dl_report(DLControl*,const char*,const char*,double,double);
int dl_soap(DLControl*,uint32_t,const char*,const char*,const char*,char*,size_t);
int dl_device_xml(const char*,char*,size_t);
const char*dl_service_xml(const char*);
int dl_ssdp_reply(const char*,const char*,const char*,int,char*,size_t);
DLServer*dl_server_start(uint32_t ip,uint32_t mask,const char*uuid,int port,DLControl*);
void dl_server_stop(DLServer*);
int dl_server_port(DLServer*);
#endif
