/* Offline codec capability probe. Does not open network or audio output. */
#include <AudioToolbox/AudioToolbox.h>
#include <stdio.h>
#include <string.h>
static void probe(const char *name,AudioFormatID codec,UInt32 frames,
                  const unsigned char *cookie,UInt32 cookieLen) {
    AudioStreamBasicDescription src,dst;
    memset(&src,0,sizeof(src));memset(&dst,0,sizeof(dst));
    src.mSampleRate=44100;src.mFormatID=codec;src.mFramesPerPacket=frames;
    src.mChannelsPerFrame=2;
    if(codec==kAudioFormatAppleLossless)src.mFormatFlags=kAppleLosslessFormatFlag_16BitSourceData;
    dst.mSampleRate=44100;dst.mFormatID=kAudioFormatLinearPCM;
    dst.mFormatFlags=kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked;
    dst.mFramesPerPacket=1;dst.mChannelsPerFrame=2;dst.mBitsPerChannel=16;
    dst.mBytesPerFrame=4;dst.mBytesPerPacket=4;
    AudioConverterRef converter=NULL;
    OSStatus create=AudioConverterNew(&src,&dst,&converter);
    if(create||!converter){printf("%s create=%ld\n",name,(long)create);return;}
    OSStatus set=AudioConverterSetProperty(converter,kAudioConverterDecompressionMagicCookie,cookieLen,cookie);
    UInt32 maxPacket=0,size=sizeof(maxPacket);
    OSStatus info=AudioConverterGetProperty(converter,kAudioConverterPropertyMaximumOutputPacketSize,&size,&maxPacket);
    printf("%s create=%ld cookie=%ld info=%ld maxOutputPacket=%lu\n",
           name,(long)create,(long)set,(long)info,(unsigned long)maxPacket);
    AudioConverterDispose(converter);
}
int main(void) {
    const unsigned char eld[]={0xf8,0xe8,0x50,0x00};
    const unsigned char lc[]={0x12,0x10};
    const unsigned char alac[]={0,0,0,0x24,0x61,0x6c,0x61,0x63,0,0,0,0,0,0,1,0x60,0,0x10,0x28,0x0a,0x0e,2,0,0xff,0,0,0,0,0,0,0,0,0,0,0xac,0x44};
    probe("AAC-ELD",kAudioFormatMPEG4AAC_ELD,480,eld,sizeof(eld));
    probe("AAC-LC",kAudioFormatMPEG4AAC,1024,lc,sizeof(lc));
    probe("ALAC",kAudioFormatAppleLossless,352,alac,sizeof(alac));
    puts("Capability probe only: no packet decoded or audio played.");
    return 0;
}
