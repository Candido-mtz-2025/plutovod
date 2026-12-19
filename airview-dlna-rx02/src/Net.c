#define _DARWIN_C_SOURCE
#define _DEFAULT_SOURCE
#include "DLNA.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/select.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <ctype.h>
#define GROUP "239.255.255.250"
#define MAXREQ 65536
#ifdef __APPLE__
#define SETLEN(a) ((a).sin_len=sizeof(a))
#else
#define SETLEN(a) ((void)0)
#endif
#define UPNP "urn:schemas-upnp-org:"
typedef struct {uint32_t peer;int port;char path[512],sid[128],service[4];time_t expires;unsigned seq;int pending;} Sub;
struct DLServer {int tcp,udp,port;uint32_t ip,mask;char addr[32],uuid[64];DLControl*control;pthread_t thread;pthread_mutex_t lock;int stop;Sub subs[8];unsigned subcount;DLState last;};
static const char*types[]={"upnp:rootdevice",UPNP "device:MediaRenderer:1",UPNP "service:AVTransport:1",UPNP "service:RenderingControl:1",UPNP "service:ConnectionManager:1"};
static int stopped(DLServer*s){pthread_mutex_lock(&s->lock);int v=s->stop;pthread_mutex_unlock(&s->lock);return v;}
static int local(DLServer*s,uint32_t ip){return (ip&s->mask)==(s->ip&s->mask);}
static int nonblock(int fd){int v=fcntl(fd,F_GETFL,0);return v>=0&&fcntl(fd,F_SETFL,v|O_NONBLOCK)==0;}
static int ready(int fd,int write,int ms){if(fd<0||fd>=FD_SETSIZE)return 0;fd_set set;FD_ZERO(&set);FD_SET(fd,&set);struct timeval tv={ms/1000,(ms%1000)*1000};return select(fd+1,write?0:&set,write?&set:0,0,&tv)>0;}
static void nosig(int fd){
#ifdef SO_NOSIGPIPE
 int one=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
#else
 (void)fd;
#endif
}
static int sendall(int fd,const char*p,size_t n){while(n){if(!ready(fd,1,700))return 0;
#ifdef MSG_NOSIGNAL
 ssize_t z=send(fd,p,n,MSG_NOSIGNAL);
#else
 ssize_t z=send(fd,p,n,0);
#endif
 if(z<=0)return 0;p+=z;n-=z;}return 1;}
static int header(const char*p,const char*key,char*out,size_t n){size_t k=strlen(key);const char*v=strstr(p,"\r\n");if(!v)return 0;v+=2;while(*v&&strncmp(v,"\r\n",2)){const char*end=strstr(v,"\r\n");if(!end)return 0;if(!strncasecmp(v,key,k)&&v[k]==':'){const char*t=v+k+1;while(t<end&&isspace((unsigned char)*t))t++;while(end>t&&isspace((unsigned char)end[-1]))end--;size_t len=end-t;if(len>=n)return 0;memcpy(out,t,len);out[len]=0;return 1;}v=end+2;}return 0;}
static void multicast(DLServer*s,const char*nt,int alive){
 char b[1024];struct sockaddr_in dst={0};SETLEN(dst);dst.sin_family=AF_INET;dst.sin_port=htons(1900);dst.sin_addr.s_addr=inet_addr(GROUP);
 int z=snprintf(b,sizeof(b),"NOTIFY * HTTP/1.1\r\nHOST: " GROUP ":1900\r\nCACHE-CONTROL: max-age=180\r\nLOCATION: http://%s:%d/device.xml\r\nNT: %s\r\nNTS: ssdp:%s\r\nSERVER: iOS/5.1 UPnP/1.0 AirView/0.2\r\nUSN: %s%s%s\r\n\r\n",s->addr,s->port,nt,alive?"alive":"byebye",s->uuid,strcmp(nt,s->uuid)?"::":"",strcmp(nt,s->uuid)?nt:"");if(z>0&&(size_t)z<sizeof(b))sendto(s->udp,b,z,0,(struct sockaddr*)&dst,sizeof(dst));
}
static void announce(DLServer*s,int alive){multicast(s,s->uuid,alive);for(unsigned i=0;i<sizeof(types)/sizeof(*types);i++)multicast(s,types[i],alive);}
static void ssdp(DLServer*s){char b[4096],st[256],reply[1024];struct sockaddr_in src;socklen_t len=sizeof(src);ssize_t z=recvfrom(s->udp,b,sizeof(b)-1,0,(struct sockaddr*)&src,&len);if(z<=0||!local(s,src.sin_addr.s_addr))return;b[z]=0;if(strncasecmp(b,"M-SEARCH ",9)||!header(b,"ST",st,sizeof(st)))return;
 const char*all[6]={s->uuid,types[0],types[1],types[2],types[3],types[4]};for(int i=0;i<6;i++){if(!strcasecmp(st,"ssdp:all")||!strcasecmp(st,all[i]))if(dl_ssdp_reply(s->uuid,s->addr,all[i],s->port,reply,sizeof(reply)))sendto(s->udp,reply,strlen(reply),0,(struct sockaddr*)&src,len);}}
static void respond(int fd,int code,const char*extra,const char*body){char h[1024];const char*reason=code==200?"OK":code==404?"Not Found":code==412?"Precondition Failed":code==500?"Internal Server Error":"Bad Request";size_t n=body?strlen(body):0;int z=snprintf(h,sizeof(h),"HTTP/1.1 %d %s\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nContent-Length: %zu\r\nConnection: close\r\nServer: iOS/5.1 UPnP/1.0 AirView/0.2\r\n%s\r\n",code,reason,n,extra?extra:"");if(z>0&&(size_t)z<sizeof(h)&&sendall(fd,h,z)&&n)sendall(fd,body,n);}
static int event_path(const char*path,char type[4]){if(!strcmp(path,"/avt/event"))strcpy(type,"avt");else if(!strcmp(path,"/rc/event"))strcpy(type,"rc");else if(!strcmp(path,"/cm/event"))strcpy(type,"cm");else return 0;return 1;}
static int callback_address(const char*c,uint32_t peer,int*port,char path[512]){char ip[32];int pos=0;unsigned p=0;
 if(sscanf(c,"<http://%31[0-9.]:%u%n",ip,&p,&pos)!=2||!pos||!p||p>65535||inet_addr(ip)!=peer||c[pos]!='/')return 0;const char*end=strchr(c+pos,'>');if(!end||end-c-pos>=512)return 0;size_t len=end-(c+pos);for(size_t i=0;i<len;i++)if((unsigned char)c[pos+i]<=32)return 0;memcpy(path,c+pos,len);path[len]=0;*port=(int)p;return 1;}
static void subscribe(DLServer*s,int fd,uint32_t peer,const char*method,const char*path,const char*req){
 char service[4],sid[128],callback[1024],extra[256];if(!event_path(path,service)){respond(fd,404,0,0);return;}
 int have=header(req,"SID",sid,sizeof(sid));Sub*q=0;time_t now=time(0);
 if(have){for(int j=0;j<8;j++)if(s->subs[j].expires>now&&s->subs[j].peer==peer&&!strcmp(s->subs[j].sid,sid)&&!strcmp(s->subs[j].service,service)){q=&s->subs[j];break;}}
 if(!strcmp(method,"UNSUBSCRIBE")){if(!q){respond(fd,412,0,0);return;}q->expires=0;respond(fd,200,0,0);return;}
 if(have&&!q){respond(fd,412,0,0);return;}
 if(!have){int port;char p[512];if(!header(req,"CALLBACK",callback,sizeof(callback))||!callback_address(callback,peer,&port,p)){respond(fd,412,0,0);return;}for(int j=0;j<8;j++)if(s->subs[j].expires<=now){q=&s->subs[j];break;}if(!q){respond(fd,412,0,0);return;}memset(q,0,sizeof(*q));q->peer=peer;q->port=port;strcpy(q->path,p);strcpy(q->service,service);snprintf(q->sid,sizeof(q->sid),"%s-%u",s->uuid,++s->subcount);q->pending=1;}
 q->expires=now+300;snprintf(extra,sizeof(extra),"SID: %s\r\nTIMEOUT: Second-300\r\n",q->sid);respond(fd,200,extra,0);
}
static void notify_one(Sub*q,const DLState*s){
 char b[2048];if(!strcmp(q->service,"cm"))snprintf(b,sizeof(b),"<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\"><e:property><SourceProtocolInfo></SourceProtocolInfo></e:property><e:property><SinkProtocolInfo>" DL_TYPES "</SinkProtocolInfo></e:property><e:property><CurrentConnectionIDs>0</CurrentConnectionIDs></e:property></e:propertyset>");
 else if(!strcmp(q->service,"avt"))snprintf(b,sizeof(b),"<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\"><e:property><LastChange>&lt;Event xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/AVT/&quot;&gt;&lt;InstanceID val=&quot;0&quot;&gt;&lt;TransportState val=&quot;%s&quot;/&gt;&lt;TransportStatus val=&quot;%s&quot;/&gt;&lt;/InstanceID&gt;&lt;/Event&gt;</LastChange></e:property></e:propertyset>",s->transport,s->status);
 else snprintf(b,sizeof(b),"<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\"><e:property><LastChange>&lt;Event xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/RCS/&quot;&gt;&lt;InstanceID val=&quot;0&quot;&gt;&lt;Volume channel=&quot;Master&quot; val=&quot;%d&quot;/&gt;&lt;Mute channel=&quot;Master&quot; val=&quot;%d&quot;/&gt;&lt;/InstanceID&gt;&lt;/Event&gt;</LastChange></e:property></e:propertyset>",s->volume,s->mute);
 int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return;nosig(fd);if(!nonblock(fd)){close(fd);return;}struct sockaddr_in a={0};SETLEN(a);a.sin_family=AF_INET;a.sin_port=htons(q->port);a.sin_addr.s_addr=q->peer;int rc=connect(fd,(struct sockaddr*)&a,sizeof(a));if(rc<0&&(errno!=EINPROGRESS||!ready(fd,1,300))){close(fd);return;}int err=0;socklen_t size=sizeof(err);if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&size)||err){close(fd);return;}
 char ip[32],h[1024];inet_ntop(AF_INET,&a.sin_addr,ip,sizeof(ip));int z=snprintf(h,sizeof(h),"NOTIFY %s HTTP/1.1\r\nHOST: %s:%d\r\nCONTENT-TYPE: text/xml; charset=\"utf-8\"\r\nNT: upnp:event\r\nNTS: upnp:propchange\r\nSID: %s\r\nSEQ: %u\r\nCONTENT-LENGTH: %zu\r\nConnection: close\r\n\r\n",q->path,ip,q->port,q->sid,q->seq++,strlen(b));if(z>0&&(size_t)z<sizeof(h)&&sendall(fd,h,z))sendall(fd,b,strlen(b));close(fd);
}
static void events(DLServer*s){DLState st;dl_snapshot(s->control,&st);int av=strcmp(st.transport,s->last.transport)||strcmp(st.status,s->last.status);int rc=st.volume!=s->last.volume||st.mute!=s->last.mute;time_t now=time(0);
 for(int i=0;i<8;i++){Sub*q=&s->subs[i];if(q->expires<=now)continue;if(q->pending||(av&&!strcmp(q->service,"avt"))||(rc&&!strcmp(q->service,"rc"))){q->pending=0;notify_one(q,&st);}}s->last=st;}
static void handle(DLServer*s,int fd,uint32_t peer){
 char *req=malloc(MAXREQ+1),*out=malloc(MAXREQ);if(!req||!out)goto done;size_t len=0,want=0;char*body=0;time_t until=time(0)+5;
 while(len<MAXREQ&&!stopped(s)&&time(0)<until){if(!ready(fd,0,200))continue;ssize_t n=recv(fd,req+len,MAXREQ-len,0);if(n<=0)goto done;len+=n;req[len]=0;
 if(!body){char*end=strstr(req,"\r\n\r\n");if(end){body=end+4;char value[32];if(header(req,"Transfer-Encoding",value,sizeof(value))){respond(fd,400,0,0);goto done;}long content=0;if(header(req,"Content-Length",value,sizeof(value))){char*e;content=strtol(value,&e,10);if(*e||content<0||content>MAXREQ/2){respond(fd,400,0,0);goto done;}}want=(size_t)(body-req)+content;if(want>MAXREQ){respond(fd,400,0,0);goto done;}}}if(body&&len>=want)break;}
 if(!body||len<want)goto done;req[want]=0;char method[16],path[256];if(sscanf(req,"%15s %255s",method,path)!=2)goto done;
 if(!strcmp(method,"GET")){const char*xml=dl_service_xml(path);if(!strcmp(path,"/device.xml")){dl_device_xml(s->uuid,out,MAXREQ);xml=out;}respond(fd,xml?200:404,0,xml);}
 else if(!strcmp(method,"SUBSCRIBE")||!strcmp(method,"UNSUBSCRIBE"))subscribe(s,fd,peer,method,path,req);
 else if(!strcmp(method,"POST")){char sa[512],svc[4]="";if(!strcmp(path,"/avt/control"))strcpy(svc,"avt");else if(!strcmp(path,"/rc/control"))strcpy(svc,"rc");else if(!strcmp(path,"/cm/control"))strcpy(svc,"cm");if(!svc[0]||!header(req,"SOAPACTION",sa,sizeof(sa))){respond(fd,400,0,0);goto done;}char*a=strrchr(sa,'#');if(!a){respond(fd,400,0,0);goto done;}a++;char*e=strchr(a,'"');if(e)*e=0;if(!*a||strspn(a,"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")!=strlen(a)){respond(fd,400,0,0);goto done;}int code=dl_soap(s->control,peer,svc,a,body,out,MAXREQ);respond(fd,code,0,out);}
 else respond(fd,400,0,0);
done:free(req);free(out);
}
static void*worker(void*p){DLServer*s=p;time_t next=0;while(!stopped(s)){time_t now=time(0);if(now>=next){announce(s,1);next=now+90;}fd_set f;FD_ZERO(&f);FD_SET(s->tcp,&f);FD_SET(s->udp,&f);int max=s->tcp>s->udp?s->tcp:s->udp;struct timeval tv={0,200000};int z=select(max+1,&f,0,0,&tv);if(z>0){if(FD_ISSET(s->udp,&f))ssdp(s);if(FD_ISSET(s->tcp,&f)){struct sockaddr_in a;socklen_t len=sizeof(a);int fd=accept(s->tcp,(struct sockaddr*)&a,&len);if(fd>=0){nosig(fd);if(local(s,a.sin_addr.s_addr)&&nonblock(fd))handle(s,fd,a.sin_addr.s_addr);close(fd);}}}events(s);}announce(s,0);return 0;}
DLServer*dl_server_start(uint32_t ip,uint32_t mask,const char*uuid,int port,DLControl*c){DLServer*s=calloc(1,sizeof(*s));if(!s)return 0;s->tcp=s->udp=-1;s->ip=ip;s->mask=mask;s->control=c;snprintf(s->uuid,sizeof(s->uuid),"%s",uuid);inet_ntop(AF_INET,&ip,s->addr,sizeof(s->addr));pthread_mutex_init(&s->lock,0);
 s->tcp=socket(AF_INET,SOCK_STREAM,0);s->udp=socket(AF_INET,SOCK_DGRAM,0);if(s->tcp<0||s->udp<0||s->tcp>=FD_SETSIZE||s->udp>=FD_SETSIZE)goto fail;int one=1;setsockopt(s->tcp,SOL_SOCKET,SO_REUSEADDR,&one,sizeof(one));setsockopt(s->udp,SOL_SOCKET,SO_REUSEADDR,&one,sizeof(one));
#ifdef SO_REUSEPORT
 setsockopt(s->udp,SOL_SOCKET,SO_REUSEPORT,&one,sizeof(one));
#endif
 struct sockaddr_in a={0};SETLEN(a);a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=ip;
 if(bind(s->tcp,(struct sockaddr*)&a,sizeof(a))||listen(s->tcp,8)||!nonblock(s->tcp))goto fail;socklen_t alen=sizeof(a);getsockname(s->tcp,(struct sockaddr*)&a,&alen);s->port=ntohs(a.sin_port);
 a.sin_port=htons(1900);a.sin_addr.s_addr=htonl(INADDR_ANY);if(bind(s->udp,(struct sockaddr*)&a,sizeof(a))||!nonblock(s->udp))goto fail;
 struct ip_mreq m;m.imr_multiaddr.s_addr=inet_addr(GROUP);m.imr_interface.s_addr=ip;if(setsockopt(s->udp,IPPROTO_IP,IP_ADD_MEMBERSHIP,&m,sizeof(m)))goto fail;
 struct in_addr iface={ip};setsockopt(s->udp,IPPROTO_IP,IP_MULTICAST_IF,&iface,sizeof(iface));unsigned char ttl=1;setsockopt(s->udp,IPPROTO_IP,IP_MULTICAST_TTL,&ttl,sizeof(ttl));
 if(pthread_create(&s->thread,0,worker,s))goto fail;return s;
fail:if(s->tcp>=0)close(s->tcp);if(s->udp>=0)close(s->udp);pthread_mutex_destroy(&s->lock);free(s);return 0;}
void dl_server_stop(DLServer*s){if(!s)return;pthread_mutex_lock(&s->lock);s->stop=1;pthread_mutex_unlock(&s->lock);pthread_join(s->thread,0);close(s->tcp);close(s->udp);pthread_mutex_destroy(&s->lock);free(s);}
int dl_server_port(DLServer*s){return s?s->port:0;}
