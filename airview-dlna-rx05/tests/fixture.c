#include "DLNA.h"
#include <stdio.h>
#include <assert.h>
#include <arpa/inet.h>
int main(void){
 DLControl c;dl_control_init(&c,0,0);
 DLServer*s=dl_server_start(inet_addr("127.0.0.1"),inet_addr("255.0.0.0"),"uuid:11111111-2222-3333-4444-555555555555",0,&c);
 assert(s);printf("%d\n",dl_server_port(s));fflush(stdout);getchar();dl_server_stop(s);dl_control_destroy(&c);
}
