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

/* Bounded SPS RBSP parser for cropped picture dimensions. */
typedef struct { const uint8_t *p; size_t bits,pos; int bad; } sps_bits;
static unsigned sb_get(sps_bits *b,unsigned n) {
    unsigned v=0;
    if(n>32||b->pos>b->bits||n>b->bits-b->pos){b->bad=1;return 0;}
    while(n--){v=(v<<1)|((b->p[b->pos/8]>>(7-b->pos%8))&1u);b->pos++;}
    return v;
}
static unsigned sb_ue(sps_bits *b) {
    unsigned z=0;
    while(!b->bad&&!sb_get(b,1)){if(++z>30){b->bad=1;return 0;}}
    if(b->bad)return 0;
    return ((1u<<z)-1u)+sb_get(b,z);
}
static int sb_se(sps_bits *b) {
    unsigned u=sb_ue(b);return (u&1u)?(int)((u+1)/2):-(int)(u/2);
}
static void sb_scaling(sps_bits *b,unsigned n) {
    int last=8,next=8;
    for(unsigned i=0;i<n&&!b->bad;i++){
        if(next){int d=sb_se(b);if(d<-128||d>127){b->bad=1;return;}next=(last+d+256)%256;}
        if(next)last=next;
    }
}
int lab_avc_dimensions(const lab_avc_config *c,unsigned *width,unsigned *height) {
    if(!c||!width||!height||c->sps_len<5||c->sps_len>LAB_AVC_MAX_CONFIG||(c->sps[0]&31)!=7)return LAB_AVC_INVALID;
    uint8_t rbsp[LAB_AVC_MAX_CONFIG];size_t n=0;unsigned zeros=0;
    for(size_t i=1;i<c->sps_len;i++){
        uint8_t x=c->sps[i];
        if(zeros>=2&&x==3){if(i+1>=c->sps_len||c->sps[i+1]>3)return LAB_AVC_INVALID;zeros=0;continue;}
        rbsp[n++]=x;zeros=x==0?zeros+1:0;
    }
    sps_bits b={rbsp,n*8,0,0};
    unsigned profile=sb_get(&b,8);sb_get(&b,8);sb_get(&b,8);
    if(sb_ue(&b)>31)return LAB_AVC_INVALID;
    unsigned chroma=1,separate=0;
    switch(profile){
        case 100:case 110:case 122:case 244:case 44:case 83:case 86:case 118:case 128:case 138:case 139:case 134:case 135:
            chroma=sb_ue(&b);if(chroma>3)return LAB_AVC_INVALID;
            if(chroma==3)separate=sb_get(&b,1);
            if(sb_ue(&b)>6||sb_ue(&b)>6)return LAB_AVC_INVALID;
            sb_get(&b,1);
            if(sb_get(&b,1))for(unsigned i=0;i<(chroma==3?12u:8u);i++)if(sb_get(&b,1))sb_scaling(&b,i<6?16:64);
            break;
        case 66:case 77:case 88:break;
        default:return LAB_AVC_INVALID;
    }
    if(sb_ue(&b)>12)return LAB_AVC_INVALID;
    unsigned poc=sb_ue(&b);
    if(poc==0){if(sb_ue(&b)>12)return LAB_AVC_INVALID;}
    else if(poc==1){
        sb_get(&b,1);sb_se(&b);sb_se(&b);
        unsigned cycle=sb_ue(&b);if(cycle>255)return LAB_AVC_INVALID;
        for(unsigned i=0;i<cycle&&!b.bad;i++)sb_se(&b);
    }else if(poc!=2)return LAB_AVC_INVALID;
    sb_ue(&b);sb_get(&b,1);
    unsigned mbw=sb_ue(&b),mbh=sb_ue(&b);
    if(mbw>511||mbh>511)return LAB_AVC_LIMIT;
    unsigned frame=sb_get(&b,1);if(!frame)sb_get(&b,1);
    sb_get(&b,1);
    unsigned left=0,right=0,top=0,bottom=0;
    if(sb_get(&b,1)){left=sb_ue(&b);right=sb_ue(&b);top=sb_ue(&b);bottom=sb_ue(&b);}
    if(b.bad)return LAB_AVC_INVALID;
    unsigned w=(mbw+1)*16,h=(mbh+1)*16*(2-frame);
    unsigned ct=separate?0:chroma;
    unsigned cropx=(ct==1||ct==2)?2:1,cropy=(ct==1?2:1)*(2-frame);
    uint64_t dx=((uint64_t)left+right)*cropx,dy=((uint64_t)top+bottom)*cropy;
    if(dx>=w||dy>=h)return LAB_AVC_INVALID;
    *width=w-(unsigned)dx;*height=h-(unsigned)dy;return LAB_AVC_OK;
}
