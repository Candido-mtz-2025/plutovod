#import "CacheProxy.h"
#include <sys/socket.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <stdio.h>
#include <strings.h>
#include <errno.h>

@interface RangeFetch : NSObject {
 NSMutableData *data; NSURLConnection *connection; BOOL done,ok; ByteRange range;
 long long index,known; NSInteger errorCode;
}
-(NSData*)fetch:(NSURL*)url index:(long long)i known:(long long)k range:(ByteRange*)r error:(NSInteger*)e;
@end
@implementation RangeFetch
-(NSData*)fetch:(NSURL*)url index:(long long)i known:(long long)k range:(ByteRange*)r error:(NSInteger*)e {
 index=i;known=k;long long a=i*CACHE_BLOCK,b=a+CACHE_BLOCK-1;if(k&&b>=k)b=k-1;
 NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
 [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld",a,b] forHTTPHeaderField:@"Range"];
 [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
 [request setHTTPShouldHandleCookies:NO];
 data=[[NSMutableData alloc] initWithCapacity:65536];connection=[[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
 if(!connection){[data release];data=nil;*e=-1;return nil;}
 [connection scheduleInRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];[connection start];
 NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:15];while(!done&&[deadline timeIntervalSinceNow]>0)[[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.15]];
 if(!done){errorCode=-1001;ok=NO;}[connection cancel];[connection release];connection=nil;
 NSData *result=nil;if(ok&&valid_chunk(range,i,k,[data length])){*r=range;result=[NSData dataWithData:data];}else if(!errorCode)errorCode=-2;
 *e=errorCode;[data release];data=nil;return result;
}
-(void)connection:(NSURLConnection*)c didReceiveResponse:(NSURLResponse*)response {
 if(![response isKindOfClass:[NSHTTPURLResponse class]]){errorCode=-3;done=YES;[c cancel];return;}
 NSHTTPURLResponse *http=(NSHTTPURLResponse*)response;NSDictionary *headers=[http allHeaderFields];NSString *value=nil;
 for(NSString *key in headers)if([key caseInsensitiveCompare:@"Content-Range"]==NSOrderedSame){value=[[headers objectForKey:key] description];break;}
 if(http.statusCode!=206||!content_range([value UTF8String],&range)||!valid_chunk(range,index,known,(size_t)(range.last-range.first+1))){errorCode=http.statusCode==206?-4:http.statusCode;done=YES;[c cancel];return;}
 [data setLength:0];ok=YES;
}
-(void)connection:(NSURLConnection*)c didReceiveData:(NSData*)d {
 if(!ok||[data length]+[d length]>(NSUInteger)CACHE_BLOCK){ok=NO;errorCode=-5;done=YES;[c cancel];return;}[data appendData:d];
}
-(void)connectionDidFinishLoading:(NSURLConnection*)c {done=YES;}
-(void)connection:(NSURLConnection*)c didFailWithError:(NSError*)e {ok=NO;done=YES;errorCode=e.code;}
@end

static BOOL sendAll(int fd,const void*data,size_t length) {
 const char *p=data;while(length){ssize_t n=send(fd,p,length,0);if(n<=0){if(n<0&&errno==EINTR)continue;return NO;}p+=n;length-=n;}return YES;
}
static BOOL sendText(int fd,NSString *s){const char*p=[s UTF8String];return sendAll(fd,p,strlen(p));}
static int header(const char *buf,const char *name,char *out,size_t cap){
 const char *p=strstr(buf,"\r\n");if(!p)return 0;p+=2;size_t n=strlen(name);
 while(*p&&strncmp(p,"\r\n",2)){const char *e=strstr(p,"\r\n");if(!e)return 0;if(!strncasecmp(p,name,n)&&p[n]==':'){const char *v=p+n+1;while(v<e&&(*v==' '||*v=='\t'))v++;size_t z=e-v;if(z>=cap)return -1;memcpy(out,v,z);out[z]=0;return 1;}p=e+2;}return 0;
}
@implementation CacheProxy
-(BOOL)isStopped{[stateLock lock];BOOL v=stopped;[stateLock unlock];return v;}
-(void)stop {[stateLock lock];stopped=YES;[stateLock unlock];}
-(NSURL*)localURL{return local;}
-(NSString*)statusLine {
 [stateLock lock];NSString *s=[NSString stringWithFormat:@"Cache %.1f/64 MB • recebido %.1f MB%@",cached/1048576.0,downloaded/1048576.0,errorText?[NSString stringWithFormat:@" • %@",errorText]:@""];[stateLock unlock];return s;
}
-(void)setCacheError:(NSInteger)e {
 [stateLock lock];[errorText release];errorText=e?[[NSString alloc] initWithFormat:@"rede %ld",(long)e]:nil;[stateLock unlock];
}
-(id)initWithURL:(NSURL*)url {
 if(!(self=[super init]))return nil;listener=-1;stateLock=[[NSLock alloc] init];source=[url retain];
 CFUUIDRef uuid=CFUUIDCreate(NULL);NSString *uid=(NSString*)CFUUIDCreateString(NULL,uuid);CFRelease(uuid);
 directory=[[NSTemporaryDirectory() stringByAppendingPathComponent:[@"airview-cache-" stringByAppendingString:uid]] retain];
 path=[[NSString stringWithFormat:@"/%@.mp4",uid] retain];[uid release];
 if(![[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil]){[self release];return nil;}
 listener=socket(AF_INET,SOCK_STREAM,0);if(listener<0||listener>=FD_SETSIZE){[self release];return nil;}
 struct sockaddr_in a={0};a.sin_len=sizeof(a);a.sin_family=AF_INET;a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
 if(bind(listener,(struct sockaddr*)&a,sizeof(a))||listen(listener,6)){[self release];return nil;}
 socklen_t len=sizeof(a);if(getsockname(listener,(struct sockaddr*)&a,&len)){[self release];return nil;}
 local=[[NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%u%@",ntohs(a.sin_port),path]] retain];
 [NSThread detachNewThreadSelector:@selector(acceptLoop:) toTarget:self withObject:nil];
 [NSThread detachNewThreadSelector:@selector(warm:) toTarget:self withObject:nil];return self;
}
-(NSString*)slotPath:(int)i{return [directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.block",i]];}
-(NSData*)block:(long long)index {
 @synchronized(self){
  if([self isStopped]||index<0||index>MEDIA_LIMIT/CACHE_BLOCK||(total&&index*CACHE_BLOCK>=total))return nil;
  int slot=find_slot(slots,index);if(slot>=0){NSData *d=[NSData dataWithContentsOfFile:[self slotPath:slot]];if([d length]==slots[slot].size){slots[slot].age=++clock;return d;}[stateLock lock];cached-=slots[slot].size;[stateLock unlock];slots[slot].size=0;}
  ByteRange r;NSInteger error=0;NSData *d=nil;
  for(int attempt=0;attempt<2&&![self isStopped];attempt++){RangeFetch *fetch=[[[RangeFetch alloc]init]autorelease];d=[fetch fetch:source index:index known:total range:&r error:&error];if(d)break;}
  if(!d||[self isStopped]){[self setCacheError:error?error:-6];return nil;}
  total=r.total;slot=evict_slot(slots);size_t old=slots[slot].size;NSString *file=[self slotPath:slot];
  [[NSFileManager defaultManager] removeItemAtPath:file error:nil];slots[slot].size=0;
  BOOL saved=[d writeToFile:file atomically:NO];
  if(saved){slots[slot].index=index;slots[slot].age=++clock;slots[slot].size=[d length];}else [[NSFileManager defaultManager] removeItemAtPath:file error:nil];
  [stateLock lock];downloaded+=[d length];cached-=old;if(saved)cached+=[d length];[stateLock unlock];[self setCacheError:saved?0:-7];return d;
 }
}
-(long long)size{ @synchronized(self){return total;} }
-(void)warm:(id)unused {
 NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
 for(int i=0;i<8&&![self isStopped];i++){
  [stateLock lock];int clients=active;[stateLock unlock];if(clients)break;
  NSAutoreleasePool *chunk=[[NSAutoreleasePool alloc] init];BOOL got=[self block:i]!=nil;[chunk drain];if(!got)break;[NSThread sleepForTimeInterval:.08];
 }[pool drain];
}
-(void)serve:(NSNumber*)num {
 NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];int fd=[num intValue];
 char req[16384],method[16],target[256],range[128]="";size_t len=0;BOOL head=NO;
 while(len<sizeof(req)-1&&![self isStopped]){ssize_t z=recv(fd,req+len,sizeof(req)-len-1,0);if(z<=0)goto done;len+=z;req[len]=0;if(strstr(req,"\r\n\r\n"))break;}
 if(!len||!strstr(req,"\r\n\r\n")||sscanf(req,"%15s %255s",method,target)!=2)goto done;
 if(strcmp(target,[path UTF8String])|| (strcmp(method,"GET")&&strcmp(method,"HEAD"))){sendText(fd,@"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");goto done;}
 head=!strcmp(method,"HEAD");int haveRange=header(req,"Range",range,sizeof(range));long long size=[self size];if(!size){if(![self block:0]){sendText(fd,@"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");goto done;}size=[self size];}
 ByteRange r;if(haveRange<0||!request_range(haveRange?range:NULL,size,&r)){
 sendText(fd,[NSString stringWithFormat:@"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */%lld\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",size]);goto done;}
 NSString *extra=haveRange?[NSString stringWithFormat:@"Content-Range: bytes %lld-%lld/%lld\r\n",r.first,r.last,size]:@"";
 if(!sendText(fd,[NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: %lld\r\n%@Connection: close\r\n\r\n",haveRange?@"206 Partial Content":@"200 OK",r.last-r.first+1,extra])||head)goto done;
 for(long long p=r.first;p<=r.last&&![self isStopped];){
  NSAutoreleasePool *chunk=[[NSAutoreleasePool alloc] init];NSData *d=[self block:p/CACHE_BLOCK];size_t offset=(size_t)(p%CACHE_BLOCK);
  if(!d||offset>=[d length]){[chunk drain];break;}size_t n=[d length]-offset;long long rem=r.last-p+1;if((long long)n>rem)n=(size_t)rem;
  BOOL ok=sendAll(fd,(const char*)[d bytes]+offset,n);[chunk drain];if(!ok)break;p+=n;
 }
done:
 close(fd);[stateLock lock];active--;[stateLock unlock];[pool drain];
}
-(void)acceptLoop:(id)unused {
 NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
 while(![self isStopped]){
  fd_set set;FD_ZERO(&set);FD_SET(listener,&set);struct timeval tv={0,250000};if(select(listener+1,&set,NULL,NULL,&tv)<=0)continue;
  int fd=accept(listener,NULL,NULL);if(fd<0)continue;int one=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));struct timeval timeout={10,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
  [stateLock lock];BOOL allow=active<4&&!stopped;if(allow)active++;[stateLock unlock];if(!allow){close(fd);continue;}
  NSAutoreleasePool *p=[[NSAutoreleasePool alloc] init];[NSThread detachNewThreadSelector:@selector(serve:) toTarget:self withObject:[NSNumber numberWithInt:fd]];[p drain];
 }
 close(listener);listener=-1;[pool drain];
}
-(void)dealloc{
 if(listener>=0)close(listener);if(directory)[[NSFileManager defaultManager] removeItemAtPath:directory error:nil];
 [source release];[local release];[path release];[directory release];[errorText release];[stateLock release];[super dealloc];
}
@end
