#include "avc_bridge.h"
#include <string.h>
static size_t prefix(const uint8_t *p,size_t n) {
    if(n>=4 && p[0]==0 && p[1]==0 && p[2]==0 && p[3]==1) return 4;
    if(n>=3 && p[0]==0 && p[1]==0 && p[2]==1) return 3;
    return 0;
}
static void length4(uint8_t *p,size_t n) {
    p[0]=(uint8_t)(n>>24);p[1]=(uint8_t)(n>>16);p[2]=(uint8_t)(n>>8);p[3]=(uint8_t)n;
}
int lab_avc_convert(lab_avc_config *config,const uint8_t *input,size_t len,uint8_t *output,size_t capacity,lab_avc_packet *packet) {
    if(!config || !input || !output || !packet || !len) return LAB_AVC_INVALID;
    memset(packet,0,sizeof(*packet));
    if(len>LAB_AVC_MAX_PACKET || config->sps_len>LAB_AVC_MAX_CONFIG || config->pps_len>LAB_AVC_MAX_CONFIG) return LAB_AVC_LIMIT;
    lab_avc_config next=*config;
    lab_avc_packet result={0};
    size_t pos=0;
    while(pos<len) {
        size_t pre=prefix(input+pos,len-pos);
        if(!pre) return LAB_AVC_INVALID;
        size_t start=pos+pre,end=start;
        while(end<len && !prefix(input+end,len-end)) end++;
        pos=end;
        while(end>start && input[end-1]==0) end--;
        size_t n=end-start;
        if(!n || (input[start]&0x80)) return LAB_AVC_INVALID;
        unsigned type=input[start]&31u;
        if(type==0 || type>=24) return LAB_AVC_INVALID;
        if(type==7 || type==8) {
            if(n>LAB_AVC_MAX_CONFIG || (type==7 && n<4) || (type==8 && n<2)) return LAB_AVC_LIMIT;
            uint8_t *dst=type==7?next.sps:next.pps;
            size_t *sz=type==7?&next.sps_len:&next.pps_len;
            if(*sz!=n || memcmp(dst,input+start,n)) result.config_changed=1;
            memcpy(dst,input+start,n); *sz=n;
            continue;
        }
        if(type>=1 && type<=5) {result.has_vcl=1;if(type==5) result.keyframe=1;}
        if(type==9 || type==12) continue;
        if(result.sample_len>capacity || capacity-result.sample_len<4 || n>capacity-result.sample_len-4) return LAB_AVC_LIMIT;
        length4(output+result.sample_len,n);
        memcpy(output+result.sample_len+4,input+start,n);
        result.sample_len+=4+n; result.nal_count++;
    }
    *config=next;
    *packet=result;
    return LAB_AVC_OK;
}
int lab_avc_make_config(const lab_avc_config *c,uint8_t *o,size_t cap,size_t *len) {
    if(!c||!o||!len) return LAB_AVC_INVALID;
    *len=0;
    if(c->sps_len<4||c->pps_len<2) return LAB_AVC_NO_CONFIG;
    if(c->sps_len>LAB_AVC_MAX_CONFIG||c->pps_len>LAB_AVC_MAX_CONFIG) return LAB_AVC_LIMIT;
    size_t n=11+c->sps_len+c->pps_len;
    if(cap<n) return LAB_AVC_LIMIT;
    size_t p=0;
    o[p++]=1;o[p++]=c->sps[1];o[p++]=c->sps[2];o[p++]=c->sps[3];o[p++]=255;o[p++]=225;
    o[p++]=(uint8_t)(c->sps_len>>8);o[p++]=(uint8_t)c->sps_len;
    memcpy(o+p,c->sps,c->sps_len);p+=c->sps_len;
    o[p++]=1;o[p++]=(uint8_t)(c->pps_len>>8);o[p++]=(uint8_t)c->pps_len;
    memcpy(o+p,c->pps,c->pps_len);p+=c->pps_len;*len=p;return LAB_AVC_OK;
}
