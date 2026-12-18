#define _DEFAULT_SOURCE
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#endif

/* Passive diagnostics by default. No private functions are invoked.
 * --advertise runs an isolated, bounded DNS-SD discovery test on en0.
 * This is NOT a Miracast receiver, Wi-Fi P2P implementation or protocol handshake. */
typedef struct _DNSServiceRef_t *DNSRef;
typedef void (*RegisterReply)(DNSRef,uint32_t,int32_t,const char*,const char*,const char*,void*);
typedef int32_t (*RegisterFn)(DNSRef*,uint32_t,uint32_t,const char*,const char*,const char*,const char*,uint16_t,uint16_t,const void*,RegisterReply,void*);
typedef int (*SockFDFn)(DNSRef);
typedef int32_t (*ProcessFn)(DNSRef);
typedef void (*DeallocFn)(DNSRef);
static int published=0, regfailed=0;
static void registered(DNSRef r,uint32_t flags,int32_t err,const char *name,const char *type,const char *domain,void *ctx){
    (void)r;(void)flags;(void)ctx;
    if(err){printf("MDNS_ERROR=%d\n",(int)err);regfailed=1;return;}
    published=1;
    printf("MDNS_REGISTERED=%s.%s%s\n",name,type,domain);
}
static const char *families(int f){
    if(f==AF_INET)return "IPv4";
    if(f==AF_INET6)return "IPv6";
    return "link/other";
}
static struct in_addr interfaces(void){
    struct in_addr addr;addr.s_addr=0;
    struct ifaddrs *all=NULL;
    if(getifaddrs(&all)!=0){printf("INTERFACES_ERROR=%d\n",errno);return addr;}
    for(struct ifaddrs *p=all;p;p=p->ifa_next){
        if(!p->ifa_addr)continue;
        printf("IF=%s family=%s up=%d running=%d\n",p->ifa_name,families(p->ifa_addr->sa_family),!!(p->ifa_flags&IFF_UP),!!(p->ifa_flags&IFF_RUNNING));
        if(!strcmp(p->ifa_name,"en0")&&p->ifa_addr->sa_family==AF_INET&&(p->ifa_flags&IFF_UP)){
            addr=((struct sockaddr_in*)p->ifa_addr)->sin_addr;
        }
    }
    freeifaddrs(all);
    if(addr.s_addr)printf("EN0_IPV4=%s\n",inet_ntoa(addr));
    else puts("EN0_IPV4=unavailable");
    return addr;
}
static void inspect(const char *path,const char *const *symbols){
    void *h=dlopen(path,RTLD_LAZY|RTLD_LOCAL);
    printf("LIB=%s load=%s\n",path,h?"yes":"no");
    if(!h)return;
    for(;*symbols;symbols++)printf(" SYMBOL=%s present=%d\n",*symbols,dlsym(h,*symbols)!=NULL);
    dlclose(h);
}
static void diagnostics(void){
#ifdef __APPLE__
    char machine[64]={0},version[64]={0};size_t n=sizeof(machine);
    if(!sysctlbyname("hw.machine",machine,&n,NULL,0))printf("HW=%s\n",machine);
    n=sizeof(version);
    if(!sysctlbyname("kern.osversion",version,&n,NULL,0))printf("OS_BUILD=%s\n",version);
#endif
    const char *mobile[]={"WiFiManagerClientCreate","WiFiManagerClientCopyDevices","WiFiDeviceClientScanAsync","WiFiDeviceClientGetProperty","WiFiDeviceClientCopyProperty","WiFiDeviceClientStartP2P","WiFiDeviceClientStopP2P","WiFiDeviceClientSetP2PEnabled","WiFiManagerClientSetP2PEnabled",NULL};
    const char *airport[]={"Apple80211Open","Apple80211BindToInterface","Apple80211Get","Apple80211Set","Apple80211Scan","Apple80211Close",NULL};
    const char *dns[]={"DNSServiceRegister","DNSServiceRefSockFD","DNSServiceProcessResult","DNSServiceRefDeallocate",NULL};
    inspect("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi",mobile);
    inspect("/System/Library/PrivateFrameworks/Apple80211.framework/Apple80211",airport);
    inspect("/System/Library/SystemConfiguration/IPConfiguration.bundle/IPConfiguration",airport);
    inspect("/System/Library/SystemConfiguration/WiFiManager.bundle/WiFiManager",airport);
    inspect("/usr/lib/libdns_sd.dylib",dns);
    puts("NOTE: missing symbols do not prove P2P is unsupported; presence alone does not prove support.");
}
static int private_ip(struct in_addr a){
    uint32_t x=ntohl(a.s_addr);
    return (x>>24)==10||(x>>16)==0xc0a8||(x>>20)==0xac1;
}
static int announce(struct in_addr ip){
    if(!private_ip(ip)){puts("STOP: en0 must have a private IPv4 address. Use private Wi-Fi.");return 1;}
    unsigned int ifidx=if_nametoindex("en0");
    if(!ifidx){puts("STOP: no en0 interface index");return 1;}
    void *lib=dlopen("/usr/lib/libdns_sd.dylib",RTLD_LAZY|RTLD_LOCAL);
    if(!lib){puts("STOP: DNS-SD library unavailable");return 1;}
    RegisterFn reg=(RegisterFn)dlsym(lib,"DNSServiceRegister");
    SockFDFn dnsfd=(SockFDFn)dlsym(lib,"DNSServiceRefSockFD");
    ProcessFn proc=(ProcessFn)dlsym(lib,"DNSServiceProcessResult");
    DeallocFn dealloc=(DeallocFn)dlsym(lib,"DNSServiceRefDeallocate");
    if(!reg||!dnsfd||!proc||!dealloc){puts("STOP: incomplete DNS-SD library");dlclose(lib);return 1;}
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if(fd<0){perror("socket");dlclose(lib);return 1;}
    struct sockaddr_in a;memset(&a,0,sizeof(a));
#ifdef __APPLE__
    a.sin_len=sizeof(a);
#endif
    a.sin_addr=ip;a.sin_family=AF_INET;a.sin_port=htons(7250);
    if(bind(fd,(struct sockaddr*)&a,sizeof(a))||listen(fd,4)){perror("bind/listen 7250");close(fd);dlclose(lib);return 1;}
    char value[96];unsigned char txt[96];
    snprintf(value,sizeof(value),"container_id=%08x-%04x-4%03x-8%03x-%04x%08x",arc4random(),arc4random()&0xffff,arc4random()&0xfff,arc4random()&0xfff,arc4random()&0xffff,arc4random());
    size_t len=strlen(value);txt[0]=(unsigned char)len;memcpy(txt+1,value,len);
    DNSRef ref=NULL;
    int32_t e=reg(&ref,0,ifidx,"AirView Miracast Probe","_display._tcp","local.",NULL,htons(7250),(uint16_t)(len+1),txt,registered,NULL);
    if(e||!ref){printf("MDNS_START_ERROR=%d\n",(int)e);close(fd);dlclose(lib);return 1;}
    int mfd=dnsfd(ref);
    if(mfd<0||mfd>=FD_SETSIZE||fd>=FD_SETSIZE){puts("STOP: invalid select fd");dealloc(ref);close(fd);dlclose(lib);return 1;}
    puts("TEST 90 seconds: open Xiaomi native Cast now. Look for AirView Miracast Probe.");
    puts("DNS-SD only; no P2P negotiation, A/V or actual session. Connections will be closed.");
    struct timeval start,now;gettimeofday(&start,NULL);
    unsigned hits=0;
    while(!regfailed){
        gettimeofday(&now,NULL);if(now.tv_sec-start.tv_sec>=90)break;
        fd_set set;FD_ZERO(&set);FD_SET(fd,&set);FD_SET(mfd,&set);
        struct timeval wait={1,0};int n=select((fd>mfd?fd:mfd)+1,&set,NULL,NULL,&wait);
        if(n<0){if(errno==EINTR)continue;perror("select");break;}
        if(!n)continue;
        if(FD_ISSET(mfd,&set)){e=proc(ref);if(e){printf("MDNS_PROCESS_ERROR=%d\n",(int)e);break;}}
        if(FD_ISSET(fd,&set)){struct sockaddr_in from;socklen_t sz=sizeof(from);int c=accept(fd,(struct sockaddr*)&from,&sz);if(c>=0){hits++;printf("TCP_ATTEMPT=%u peer=%s\n",hits,inet_ntoa(from.sin_addr));close(c);}}
    }
    dealloc(ref);close(fd);dlclose(lib);
    printf("RESULT mdns_registered=%d tcp_attempts=%u\n",published,hits);
    return published?0:1;
}
int main(int argc,char **argv){
    setvbuf(stdout,NULL,_IONBF,0);
    puts("AIRVIEW MIRACAST PROBE 01");
    if(argc>2||(argc==2&&strcmp(argv[1],"--advertise"))){fprintf(stderr,"Usage: %s [--advertise]\n",argv[0]);return 2;}
    struct in_addr ip=interfaces();
    diagnostics();
    return argc==2?announce(ip):0;
}
