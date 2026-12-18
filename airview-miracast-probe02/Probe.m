#define _DEFAULT_SOURCE
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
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
static int published=0, regfailed=0, browseSelf=0;
@interface AirViewProbeDelegate : NSObject <NSNetServiceDelegate,NSNetServiceBrowserDelegate>
@end
@implementation AirViewProbeDelegate
- (void)netServiceDidPublish:(NSNetService *)sender {
    published=1;
    printf("BONJOUR_REGISTERED=%s %s %s port=%ld\n",[[sender name] UTF8String],[[sender type] UTF8String],[[sender domain] UTF8String],(long)[sender port]);
}
- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary *)error {
    (void)sender;regfailed=1;
    printf("BONJOUR_PUBLISH_ERROR=%s\n",[[error description] UTF8String]);
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)moreComing {
    (void)browser;(void)moreComing;
    if([[service name] isEqualToString:@"AirView Miracast Probe"]){
        browseSelf=1;
        puts("BONJOUR_LOCAL_BROWSE_SELF=yes");
    }
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)error {
    (void)browser;printf("BONJOUR_BROWSE_ERROR=%s\n",[[error description] UTF8String]);
}
@end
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
    inspect("/usr/lib/system/libsystem_dnssd.dylib",dns);
    for(const char **p=dns;*p;p++)printf("DEFAULT_SYMBOL=%s present=%d\n",*p,dlsym(RTLD_DEFAULT,*p)!=NULL);
    printf("FOUNDATION_NSNetService=%d\n",NSClassFromString(@"NSNetService")!=Nil);
    puts("NOTE: missing symbols do not prove P2P is unsupported; presence alone does not prove support.");
}
static int private_ip(struct in_addr a){
    uint32_t x=ntohl(a.s_addr);
    return (x>>24)==10||(x>>16)==0xc0a8||(x>>20)==0xac1;
}
static int announce(struct in_addr ip){
    if(!private_ip(ip)){puts("STOP: en0 must have a private IPv4 address. Use private Wi-Fi.");return 1;}
    if(![NSNetService class]){puts("STOP: Foundation Bonjour unavailable");return 1;}
    int fd=socket(AF_INET,SOCK_STREAM,0);
    if(fd<0){perror("socket");return 1;}
    struct sockaddr_in a;memset(&a,0,sizeof(a));
#ifdef __APPLE__
    a.sin_len=sizeof(a);
#endif
    a.sin_addr=ip;a.sin_family=AF_INET;a.sin_port=htons(7250);
    if(bind(fd,(struct sockaddr*)&a,sizeof(a))||listen(fd,4)){perror("bind/listen 7250");close(fd);return 1;}
    int old=fcntl(fd,F_GETFL,0);
    if(old<0||fcntl(fd,F_SETFL,old|O_NONBLOCK)<0){perror("fcntl");close(fd);return 1;}
    AirViewProbeDelegate *delegate=[[AirViewProbeDelegate alloc] init];
    NSNetService *service=[[NSNetService alloc] initWithDomain:@"local." type:@"_display._tcp." name:@"AirView Miracast Probe" port:7250];
    NSNetServiceBrowser *browser=[[NSNetServiceBrowser alloc] init];
    if(!delegate||!service||!browser){
        puts("STOP: Bonjour setup failed");[browser release];[service release];[delegate release];close(fd);return 1;
    }
    char guid[48];
    snprintf(guid,sizeof(guid),"%08x-%04x-4%03x-8%03x-%04x%08x",arc4random(),arc4random()&0xffff,arc4random()&0xfff,arc4random()&0xfff,arc4random()&0xffff,arc4random());
    NSData *v=[[NSString stringWithUTF8String:guid] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *txt=[NSDictionary dictionaryWithObject:v forKey:@"container_id"];
    NSData *record=[NSNetService dataFromTXTRecordDictionary:txt];
    if(!record||![service setTXTRecordData:record])puts("WARN: Bonjour TXT set failed");
    [service setDelegate:delegate];
    [browser setDelegate:delegate];
    [service publishWithOptions:NSNetServiceNoAutoRename];
    [browser searchForServicesOfType:@"_display._tcp." inDomain:@"local."];
    puts("TEST 90 seconds: open Xiaomi native Cast now. Look for AirView Miracast Probe.");
    puts("Bonjour only: not Wi-Fi Direct or an actual Miracast session. Connections will be closed.");
    struct timeval start,now;gettimeofday(&start,NULL);
    unsigned hits=0;
    while(!regfailed){
        gettimeofday(&now,NULL);if(now.tv_sec-start.tv_sec>=90)break;
        NSAutoreleasePool *loopPool=[[NSAutoreleasePool alloc] init];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        [loopPool drain];
        for(int i=0;i<4;i++){
            struct sockaddr_in from;socklen_t sz=sizeof(from);
            int c=accept(fd,(struct sockaddr*)&from,&sz);
            if(c<0)break;
            hits++;printf("TCP_ATTEMPT=%u peer=%s\n",hits,inet_ntoa(from.sin_addr));close(c);
        }
    }
    [browser stop];[service stop];
    [browser setDelegate:nil];[service setDelegate:nil];
    [browser release];[service release];[delegate release];close(fd);
    printf("RESULT bonjour_registered=%d local_browse_self=%d tcp_attempts=%u\n",published,browseSelf,hits);
    return published?0:1;
}
int main(int argc,char **argv){
    setvbuf(stdout,NULL,_IONBF,0);
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    puts("AIRVIEW MIRACAST PROBE 02");
    if(argc>2||(argc==2&&strcmp(argv[1],"--advertise"))){fprintf(stderr,"Usage: %s [--advertise]\n",argv[0]);[pool drain];return 2;}
    struct in_addr ip=interfaces();
    diagnostics();
    int result=argc==2?announce(ip):0;
    [pool drain];
    return result;
}
