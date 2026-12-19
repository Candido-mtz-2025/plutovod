#ifndef CACHE_RANGE_H
#define CACHE_RANGE_H
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>
#include <errno.h>
#define CACHE_BLOCK (1024LL*1024LL)
#define CACHE_SLOTS 64
#define MEDIA_LIMIT (64LL*1024LL*1024LL*1024LL)
typedef struct {long long first,last,total;} ByteRange;
typedef struct {long long index;unsigned long age;size_t size;} CacheSlot;
static inline int parse_number(const char *s,const char **end,long long *v){
 if(!isdigit((unsigned char)*s))return 0;char *e;errno=0;long long z=strtoll(s,&e,10);if(errno||z<0||z>MEDIA_LIMIT)return 0;*v=z;*end=e;return 1;
}
static inline int content_range(const char *s,ByteRange *r){
 if(!s||strncmp(s,"bytes ",6))return 0;const char *p=s+6;
 if(!parse_number(p,&p,&r->first)||*p++!='-'||!parse_number(p,&p,&r->last)||*p++!='/'||!parse_number(p,&p,&r->total)||*p)return 0;
 return r->total>0&&r->first<=r->last&&r->last<r->total;
}
static inline int request_range(const char *s,long long size,ByteRange *r){
 if(size<=0||size>MEDIA_LIMIT)return 0;r->total=size;r->first=0;r->last=size-1;
 if(!s||!*s)return 1;if(strncmp(s,"bytes=",6))return 0;const char *p=s+6;long long a,b;
 if(*p=='-'){p++;if(!parse_number(p,&p,&a)||*p||a==0)return 0;r->first=a>=size?0:size-a;return 1;}
 if(!parse_number(p,&p,&a)||*p++!='-'||a>=size)return 0;r->first=a;
 if(!*p)return 1;if(!parse_number(p,&p,&b)||*p||b<a)return 0;r->last=b<size?b:size-1;return 1;
}
static inline int valid_chunk(ByteRange r,long long index,long long known,size_t length){
 long long start=index*CACHE_BLOCK,end=start+CACHE_BLOCK-1;if(end>=r.total)end=r.total-1;
 return r.first==start&&r.last==end&&(known==0||known==r.total)&&length==(size_t)(r.last-r.first+1);
}
static inline int find_slot(CacheSlot *slots,long long index){
 for(int i=0;i<CACHE_SLOTS;i++)if(slots[i].size&&slots[i].index==index)return i;return -1;
}
static inline int evict_slot(CacheSlot *slots){
 int oldest=0;for(int i=0;i<CACHE_SLOTS;i++){if(!slots[i].size)return i;if(slots[i].age<slots[oldest].age)oldest=i;}return oldest;
}
#endif
