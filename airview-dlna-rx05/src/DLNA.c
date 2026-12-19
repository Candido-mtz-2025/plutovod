#define _POSIX_C_SOURCE 200809L
#include "DLNA.h"
#include "Services.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdarg.h>
#include <ctype.h>
#include <math.h>
#define UPNP "urn:schemas-upnp-org:"
static int put(char *out,size_t n,const char *fmt,...){va_list a;va_start(a,fmt);int z=vsnprintf(out,n,fmt,a);va_end(a);return z>=0&&(size_t)z<n;}
static void copy(char*d,size_t n,const char*s){snprintf(d,n,"%s",s?s:"");}
void dl_control_init(DLControl*c,DLCallback cb,void*p){memset(c,0,sizeof(*c));pthread_mutex_init(&c->lock,0);c->callback=cb;c->opaque=p;c->state.volume=80;copy(c->state.transport,32,"NO_MEDIA_PRESENT");copy(c->state.status,32,"OK");}
void dl_control_destroy(DLControl*c){pthread_mutex_destroy(&c->lock);}
void dl_snapshot(DLControl*c,DLState*s){pthread_mutex_lock(&c->lock);*s=c->state;pthread_mutex_unlock(&c->lock);}
void dl_report(DLControl*c,const char*state,const char*status,double pos,double dur){
 pthread_mutex_lock(&c->lock);if(state)copy(c->state.transport,32,state);if(status)copy(c->state.status,32,status);c->state.position=pos;c->state.duration=dur;pthread_mutex_unlock(&c->lock);
}
static int xml_escape(const char*s,char*out,size_t n){
 size_t i=0;for(;*s;s++){const char *r=0;switch(*s){case '&':r="&amp;";break;case '<':r="&lt;";break;case '>':r="&gt;";break;case '"':r="&quot;";break;case '\'':r="&apos;";break;}
 if(r){size_t l=strlen(r);if(i+l>=n)return 0;memcpy(out+i,r,l);i+=l;}else{if(i+1>=n)return 0;out[i++]=*s;}}out[i]=0;return 1;
}
static int xml_read(const char*body,const char*tag,char*out,size_t n){
 // Accept qualified tags, attributes and the five XML entities. Reject markup in values.
 const char*p=body;size_t k=strlen(tag);
 while((p=strchr(p,'<'))){p++;if(*p=='/'||*p=='!'||*p=='?')continue;const char*e=p;while(*e&&(isalnum((unsigned char)*e)||*e==':'||*e=='_'||*e=='-'||*e=='.'))e++;
 const char*local=p;for(const char*q=p;q<e;q++)if(*q==':')local=q+1;
 if((size_t)(e-local)!=k||strncmp(local,tag,k)){p=e;continue;}
 const char*v=strchr(e,'>');if(!v)return 0;v++;size_t i=0;
 while(*v&&*v!='<'){char ch=*v++;if(ch=='&'){const char*end=strchr(v,';');if(!end||end-v>10)return 0;size_t len=end-v;
 if(len==3&&!strncmp(v,"amp",3))ch='&';else if(len==2&&!strncmp(v,"lt",2))ch='<';else if(len==2&&!strncmp(v,"gt",2))ch='>';else if(len==4&&!strncmp(v,"quot",4))ch='"';else if(len==4&&!strncmp(v,"apos",4))ch='\'';else if(*v=='#'){
 char tmp[12];memcpy(tmp,v+1,len-1);tmp[len-1]=0;char*z;long value=strtol(tmp+(tmp[0]=='x'),&z,tmp[0]=='x'?16:10);if(*z||value<32||value>126)return 0;ch=(char)value;
 }else return 0;v=end+1;}
 if(i+1>=n)return 0;out[i++]=ch;}
 if(*v!='<'||v[1]!='/')return 0;out[i]=0;return 1;}return 0;
}
static void clocktext(double t,char out[32]){if(!isfinite(t)||t<0)t=0;if(t>3600000)t=3600000;int s=(int)t;snprintf(out,32,"%02d:%02d:%02d",s/3600,s/60%60,s%60);}
static int fault(char*out,size_t n,int code,const char*desc){put(out,n,"<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>%d</errorCode><errorDescription>%s</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>",code,desc);return 500;}
static int uri_ok(const char*s){const char*p=!strncmp(s,"http://",7)?s+7:!strncmp(s,"https://",8)?s+8:0;if(!p||!*p||*p=='/'||*p=='?')return 0;for(;*p;p++)if((unsigned char)*p<=32||(unsigned char)*p==127)return 0;return 1;}
int dl_soap(DLControl*c,uint32_t peer,const char*service,const char*action,const char*body,char*out,size_t n){
 const char *kind=0;if(!strcmp(service,"avt"))kind="AVTransport";else if(!strcmp(service,"rc"))kind="RenderingControl";else if(!strcmp(service,"cm"))kind="ConnectionManager";else return fault(out,n,401,"Invalid Action");
 char args[24576]="",arg[DL_URI_MAX]="",uri[DL_URI_MAX]="",u[DL_URI_MAX*6+1],a[32],b[32];DLState s;dl_snapshot(c,&s);clocktext(s.position,a);clocktext(s.duration,b);
 int cmd=-1;double value=0;int ok=1;
 if(!strcmp(kind,"AVTransport")){
 if(!strcmp(action,"SetAVTransportURI")){if(!xml_read(body,"CurrentURI",uri,sizeof(uri))||!uri_ok(uri))return fault(out,n,716,"Resource not found");cmd=DL_LOAD;}
 else if(!strcmp(action,"Play"))cmd=DL_PLAY;
 else if(!strcmp(action,"Pause"))cmd=DL_PAUSE;
 else if(!strcmp(action,"Stop"))cmd=DL_STOP;
 else if(!strcmp(action,"Seek")){int hh,mm,ss;if(!xml_read(body,"Target",arg,sizeof(arg))||sscanf(arg,"%d:%d:%d",&hh,&mm,&ss)!=3||hh<0||hh>999||mm<0||mm>59||ss<0||ss>59)return fault(out,n,711,"Illegal seek target");cmd=DL_SEEK;value=hh*3600.+mm*60+ss;}
 else if(!strcmp(action,"GetTransportInfo"))ok=put(args,sizeof(args),"<CurrentTransportState>%s</CurrentTransportState><CurrentTransportStatus>%s</CurrentTransportStatus><CurrentSpeed>1</CurrentSpeed>",s.transport,s.status);
 else if(!strcmp(action,"GetPositionInfo")){if(!xml_escape(s.uri,u,sizeof(u)))return fault(out,n,501,"Action Failed");ok=put(args,sizeof(args),"<Track>1</Track><TrackDuration>%s</TrackDuration><TrackMetaData></TrackMetaData><TrackURI>%s</TrackURI><RelTime>%s</RelTime><AbsTime>%s</AbsTime><RelCount>2147483647</RelCount><AbsCount>2147483647</AbsCount>",b,u,a,a);}
 else if(!strcmp(action,"GetMediaInfo")){if(!xml_escape(s.uri,u,sizeof(u)))return fault(out,n,501,"Action Failed");ok=put(args,sizeof(args),"<NrTracks>%d</NrTracks><MediaDuration>%s</MediaDuration><CurrentURI>%s</CurrentURI><CurrentURIMetaData></CurrentURIMetaData><NextURI></NextURI><NextURIMetaData></NextURIMetaData><PlayMedium>NETWORK</PlayMedium><RecordMedium>NOT_IMPLEMENTED</RecordMedium><WriteStatus>NOT_IMPLEMENTED</WriteStatus>",s.uri[0]?1:0,b,u);}
 else if(!strcmp(action,"GetTransportSettings"))copy(args,sizeof(args),"<PlayMode>NORMAL</PlayMode><RecQualityMode>NOT_IMPLEMENTED</RecQualityMode>");
 else if(!strcmp(action,"GetDeviceCapabilities"))copy(args,sizeof(args),"<PlayMedia>NETWORK</PlayMedia><RecMedia>NOT_IMPLEMENTED</RecMedia><RecQualityModes>NOT_IMPLEMENTED</RecQualityModes>");
 else if(!strcmp(action,"GetCurrentTransportActions"))ok=put(args,sizeof(args),"<Actions>%s</Actions>",s.uri[0]?"Play,Pause,Stop,Seek":"");
 else return fault(out,n,401,"Invalid Action");
 }else if(!strcmp(kind,"RenderingControl")){
 if(!strcmp(action,"GetVolume"))ok=put(args,sizeof(args),"<CurrentVolume>%d</CurrentVolume>",s.volume);
 else if(!strcmp(action,"GetMute"))ok=put(args,sizeof(args),"<CurrentMute>%d</CurrentMute>",s.mute);
 else if(!strcmp(action,"SetVolume")||!strcmp(action,"SetMute")){int vol=!strcmp(action,"SetVolume");if(!xml_read(body,vol?"DesiredVolume":"DesiredMute",arg,sizeof(arg)))return fault(out,n,402,"Invalid Args");char*end;long v=strtol(arg,&end,10);if(*end||v<0||v>(vol?100:1))return fault(out,n,402,"Invalid Args");cmd=vol?DL_VOLUME:DL_MUTE;value=v;}
 else if(!strcmp(action,"ListPresets"))copy(args,sizeof(args),"<CurrentPresetNameList>FactoryDefaults</CurrentPresetNameList>");
 else return fault(out,n,401,"Invalid Action");
 }else{
 if(!strcmp(action,"GetProtocolInfo"))copy(args,sizeof(args),"<Source></Source><Sink>" DL_TYPES "</Sink>");
 else if(!strcmp(action,"GetCurrentConnectionIDs"))copy(args,sizeof(args),"<ConnectionIDs>0</ConnectionIDs>");
 else if(!strcmp(action,"GetCurrentConnectionInfo"))copy(args,sizeof(args),"<RcsID>0</RcsID><AVTransportID>0</AVTransportID><ProtocolInfo>http-get:*:*:*</ProtocolInfo><PeerConnectionManager></PeerConnectionManager><PeerConnectionID>-1</PeerConnectionID><Direction>Input</Direction><Status>OK</Status>");
 else return fault(out,n,401,"Invalid Action");
 }
 if(cmd>=0){
 pthread_mutex_lock(&c->lock);
 if(c->owner&&peer!=c->owner){pthread_mutex_unlock(&c->lock);return fault(out,n,606,"Action not authorized");}
 if(cmd==DL_LOAD){c->owner=peer;copy(c->state.uri,sizeof(c->state.uri),uri);copy(c->state.transport,32,"STOPPED");copy(c->state.status,32,"OK");c->state.position=c->state.duration=0;}
 else if(cmd==DL_PLAY){if(!c->state.uri[0]){pthread_mutex_unlock(&c->lock);return fault(out,n,701,"Transition not available");}copy(c->state.transport,32,"TRANSITIONING");}
 else if(cmd==DL_PAUSE)copy(c->state.transport,32,"PAUSED_PLAYBACK");
 else if(cmd==DL_STOP){copy(c->state.transport,32,"STOPPED");c->state.position=0;}
 else if(cmd==DL_VOLUME)c->state.volume=(int)value;else if(cmd==DL_MUTE)c->state.mute=(int)value;
 else if(cmd==DL_SEEK)c->state.position=value;
 pthread_mutex_unlock(&c->lock);if(c->callback)c->callback(c->opaque,(DLCommand)cmd,uri,value);
 }
 if(!ok||!put(out,n,"<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:%sResponse xmlns:u=\"" UPNP "service:%s:1\">%s</u:%sResponse></s:Body></s:Envelope>",action,kind,args,action))return fault(out,n,501,"Action Failed");
 return 200;
}
int dl_device_xml(const char*uuid,char*out,size_t n){return put(out,n,"<?xml version=\"1.0\"?><root xmlns=\"urn:schemas-upnp-org:device-1-0\"><specVersion><major>1</major><minor>0</minor></specVersion><device><deviceType>" UPNP "device:MediaRenderer:1</deviceType><friendlyName>AirView DLNA RX05 - iPad</friendlyName><manufacturer>AirView</manufacturer><modelName>AirView DLNA RX05</modelName><UDN>%s</UDN><serviceList>"
 "<service><serviceType>" UPNP "service:AVTransport:1</serviceType><serviceId>urn:upnp-org:serviceId:AVTransport</serviceId><SCPDURL>/avt.xml</SCPDURL><controlURL>/avt/control</controlURL><eventSubURL>/avt/event</eventSubURL></service>"
 "<service><serviceType>" UPNP "service:RenderingControl:1</serviceType><serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId><SCPDURL>/rc.xml</SCPDURL><controlURL>/rc/control</controlURL><eventSubURL>/rc/event</eventSubURL></service>"
 "<service><serviceType>" UPNP "service:ConnectionManager:1</serviceType><serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId><SCPDURL>/cm.xml</SCPDURL><controlURL>/cm/control</controlURL><eventSubURL>/cm/event</eventSubURL></service></serviceList></device></root>",uuid);}
const char*dl_service_xml(const char*p){if(!strcmp(p,"/avt.xml"))return AVT_XML;if(!strcmp(p,"/rc.xml"))return RC_XML;if(!strcmp(p,"/cm.xml"))return CM_XML;return 0;}
int dl_ssdp_reply(const char*uuid,const char*ip,const char*st,int port,char*out,size_t n){return put(out,n,"HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=180\r\nEXT:\r\nLOCATION: http://%s:%d/device.xml\r\nSERVER: iOS/5.1 UPnP/1.0 AirView/0.1\r\nST: %s\r\nUSN: %s%s%s\r\n\r\n",ip,port,st,uuid,!strcmp(uuid,st)?"":"::",!strcmp(uuid,st)?"":st);}
