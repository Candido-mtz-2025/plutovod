#include "CacheRange.h"
#include <assert.h>
int main(void){
 ByteRange r;assert(content_range("bytes 0-1048575/100000000",&r));assert(valid_chunk(r,0,0,1048576));assert(!valid_chunk(r,1,0,1048576));assert(!valid_chunk(r,0,100,1048576));
 assert(content_range("bytes 1048576-1048599/1048600",&r));assert(valid_chunk(r,1,1048600,24));assert(!content_range("bytes 0-9/*",&r));
 assert(request_range("bytes=3-7",10,&r)&&r.first==3&&r.last==7);assert(request_range("bytes=8-",10,&r)&&r.first==8&&r.last==9);
 assert(request_range("bytes=-4",10,&r)&&r.first==6&&r.last==9);assert(request_range(NULL,10,&r)&&r.first==0&&r.last==9);
 assert(!request_range("bytes=0-1,5-6",10,&r));assert(!request_range("bytes=12-",10,&r));assert(!request_range("bytes=5-4",10,&r));
 CacheSlot slots[CACHE_SLOTS]={0};for(int i=0;i<CACHE_SLOTS;i++){assert(evict_slot(slots)==i);slots[i].size=CACHE_BLOCK;slots[i].age=i+1;slots[i].index=i;}
 assert(evict_slot(slots)==0);slots[0].age=100;assert(evict_slot(slots)==1);assert(find_slot(slots,44)==44);assert(find_slot(slots,64)==-1);
 assert(CACHE_BLOCK*CACHE_SLOTS==64LL*1024*1024);return 0;
}
