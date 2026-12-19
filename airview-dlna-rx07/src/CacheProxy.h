#import <Foundation/Foundation.h>
#import "CacheRange.h"
@interface CacheProxy : NSObject {
 NSURL *source,*local;NSString *directory,*path;NSLock *stateLock;
 int listener,active;BOOL stopped;long long total,downloaded,cached;unsigned long clock;CacheSlot slots[CACHE_SLOTS];NSString *errorText;
}
-(id)initWithURL:(NSURL*)url;
-(NSURL*)localURL;
-(NSString*)statusLine;
-(void)stop;
@end
