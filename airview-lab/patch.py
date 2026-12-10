#!/usr/bin/env python3
from pathlib import Path
import sys
root=Path(sys.argv[1])
def change(path, pairs):
    p=root/path
    s=p.read_text()
    for old,new in pairs:
        assert s.count(old)==1, (path,old)
        s=s.replace(old,new,1)
    p.write_text(s)
change("Classes/AirPlayController.m", [
    ('@"0x7", @"features",','@"0x1", @"features",\n\t\t\t@"1.0", @"protovers",\n\t\t\t@"101.10", @"srcvers",'),
    ('//\t\t[httpServer setPort:7000];','\t\t[httpServer setPort:7000];')
])
change("Classes/AirViewAppDelegate.m", [
    ('- (void)applicationDidBecomeActive:(UIApplication *)application {','- (void)applicationDidBecomeActive:(UIApplication *)application {\n\tapplication.idleTimerDisabled = YES;'),
    ('- (void)applicationWillResignActive:(UIApplication *)application {','- (void)applicationWillResignActive:(UIApplication *)application {\n\tapplication.idleTimerDisabled = NO;')
])
p=root/"Classes/AirPlayHTTPConnection.m"
s=p.read_text().replace('#import "AirPlayHTTPConnection.h"','#import "AirPlayHTTPConnection.h"\n#import "DeviceInfo.h"',1)
start=s.index('  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/server-info"])')
anchor='NSData *response = [str dataUsingEncoding:NSUTF8StringEncoding];'
stop=s.index(anchor,start)
assert '<key>deviceid</key>' in s[start:stop]
s=s[:start]+'''  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/server-info"])
  {
    NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
      [DeviceInfo deviceId], @"deviceid",
      [NSNumber numberWithInt:1], @"features",
      [DeviceInfo platform], @"model",
      @"1.0", @"protovers",
      @"101.10", @"srcvers", nil];
    NSData *response = [NSPropertyListSerialization dataFromPropertyList:info
      format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];'''+s[stop+len(anchor):]
p.write_text(s)
print("PATCH_OK")

# Linux filesystems are case sensitive; normalize the legacy framework spelling.
for p in root.rglob("*"):
    if p.suffix in (".h", ".m", ".pch") and p.is_file():
        s = p.read_text(encoding="utf-8", errors="surrogateescape")
        updated = s.replace("<UiKit/", "<UIKit/").replace("<UIkit/", "<UIKit/")
        if updated != s:
            p.write_text(updated, encoding="utf-8", errors="surrogateescape")
print("FRAMEWORK_CASE_OK")

# Revision 02: runtime capability report, no changes to advertised AirPlay features.
p = root/"Classes/AirPlayHTTPConnection.m"
s = p.read_text()
def replace_once(old,new):
    global s
    assert s.count(old)==1, old
    s=s.replace(old,new,1)
replace_once('#import "DeviceInfo.h"', '#import "DeviceInfo.h"\n#include <dlfcn.h>')
replace_once('@implementation AirPlayHTTPConnection', r'''
static NSDictionary *LabDecoderCapabilities(void)
{
    static NSDictionary *report = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *results = [NSMutableDictionary dictionary];
        NSArray *libraries = [NSArray arrayWithObjects:
            @"/System/Library/PrivateFrameworks/VideoToolbox.framework/VideoToolbox",
            @"/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox",
            @"/System/Library/Frameworks/CoreMedia.framework/CoreMedia",
            @"/System/Library/Frameworks/CoreVideo.framework/CoreVideo",
            @"/System/Library/Frameworks/AVFoundation.framework/AVFoundation", nil];
        NSMutableArray *handles = [NSMutableArray array];
        NSMutableDictionary *loaded = [NSMutableDictionary dictionary];
        for (NSString *path in libraries) {
            void *h = dlopen([path UTF8String], RTLD_LAZY | RTLD_LOCAL);
            [loaded setObject:[NSNumber numberWithBool:h != NULL] forKey:path];
            if (h) [handles addObject:[NSValue valueWithPointer:h]];
        }
        NSArray *symbols = [NSArray arrayWithObjects:
            @"VTDecompressionSessionCreate", @"VTDecompressionSessionDecodeFrame",
            @"VTDecompressionSessionInvalidate", @"VTDecompressionSessionWaitForAsynchronousFrames",
            @"VTDecompressionSessionFinishDelayedFrames", @"VTSessionSetProperty",
            @"CMVideoFormatDescriptionCreateFromH264ParameterSets",
            @"CMVideoFormatDescriptionCreate", @"CMSampleBufferCreate",
            @"CMBlockBufferCreateWithMemoryBlock", @"CMBlockBufferReplaceDataBytes",
            @"CVPixelBufferLockBaseAddress", @"CVPixelBufferGetBaseAddress",
            @"CVPixelBufferUnlockBaseAddress", nil];
        NSMutableDictionary *available = [NSMutableDictionary dictionary];
        for (NSString *name in symbols) {
            void *addr = dlsym(RTLD_DEFAULT, [name UTF8String]);
            for (NSValue *h in handles) {
                if (addr) break;
                addr = dlsym([h pointerValue], [name UTF8String]);
            }
            [available setObject:[NSNumber numberWithBool:addr != NULL] forKey:name];
        }
        [results setObject:loaded forKey:@"libraries"];
        [results setObject:available forKey:@"symbols"];
        [results setObject:[NSNumber numberWithBool:NSClassFromString(@"AVSampleBufferDisplayLayer") != Nil] forKey:@"AVSampleBufferDisplayLayer"];
        [results setObject:@"02" forKey:@"revision"];
        [results setObject:@"Symbol presence only; decoding and hardware acceleration not tested." forKey:@"scope"];
        report = [results copy];
        // Keep opened libraries resident to avoid invalidating runtime registrations.
    });
    return report;
}

@implementation AirPlayHTTPConnection''')
replace_once('if ([path isEqualToString:@"/server-info"])\n', 'if ([path isEqualToString:@"/lab/decoder"])\n            return YES;\n\n    if ([path isEqualToString:@"/server-info"])\n')
replace_once('  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/server-info"])', r'''
  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/decoder"])
  {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:LabDecoderCapabilities()
      format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    HTTPDataResponse *res = [[HTTPDataResponse alloc] initWithData:data];
    [res setHttpHeaderValue:@"text/x-apple-plist+xml" forKey:@"Content-Type"];
    return [res autorelease];
  }

  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/server-info"])''')
p.write_text(s)
print("DECODER_DIAGNOSTICS_OK")

# Revision 03: fixed local H264 test, no protocol or feature changes.
import shutil
shutil.copyfile(Path(__file__).with_name("LabFrameTest.m"), root/"Classes/LabFrameTest.m")
p=root/"Classes/AirPlayHTTPConnection.m"
s=p.read_text()
replace_once('#include <dlfcn.h>', '#include <dlfcn.h>\nextern NSDictionary *LabFrameSelfTest(void);')
replace_once('if ([path isEqualToString:@"/lab/decoder"])\n', 'if ([path isEqualToString:@"/lab/frame-test"])\n            return YES;\n\n    if ([path isEqualToString:@"/lab/decoder"])\n')
replace_once('  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/decoder"])', r'''
  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/frame-test"])
  {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:LabFrameSelfTest()
      format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    HTTPDataResponse *res = [[HTTPDataResponse alloc] initWithData:data];
    [res setHttpHeaderValue:@"text/x-apple-plist+xml" forKey:@"Content-Type"];
    return [res autorelease];
  }

  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/decoder"])''')
replace_once('[results setObject:@"02" forKey:@"revision"];', '[results setObject:@"03" forKey:@"revision"];')
p.write_text(s)
print("FRAME_SELFTEST_OK")

# Revision 04: separate sequence test, retain all previously validated endpoints.
shutil.copyfile(Path(__file__).with_name("LabSequenceTest.m"), root/"Classes/LabSequenceTest.m")
p=root/"Classes/AirPlayHTTPConnection.m"
s=p.read_text()
replace_once('extern NSDictionary *LabFrameSelfTest(void);', 'extern NSDictionary *LabFrameSelfTest(void);\nextern NSDictionary *LabSequenceSelfTest(void);')
replace_once('if ([path isEqualToString:@"/lab/frame-test"])\n', 'if ([path isEqualToString:@"/lab/sequence-test"])\n            return YES;\n\n    if ([path isEqualToString:@"/lab/frame-test"])\n')
replace_once('  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/frame-test"])', r'''
  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/sequence-test"])
  {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:LabSequenceSelfTest()
      format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    HTTPDataResponse *res = [[HTTPDataResponse alloc] initWithData:data];
    [res setHttpHeaderValue:@"text/x-apple-plist+xml" forKey:@"Content-Type"];
    return [res autorelease];
  }

  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/frame-test"])''')
replace_once('[results setObject:@"03" forKey:@"revision"];', '[results setObject:@"04" forKey:@"revision"];')
p.write_text(s)
print("SEQUENCE_SELFTEST_OK")

# Revision 05: display fixed sequence locally at paced 30 fps, no AirPlay advertising change.
p=root/"Classes/AirPlayHTTPConnection.m"
s=p.read_text()
replace_once('extern NSDictionary *LabSequenceSelfTest(void);', 'extern NSDictionary *LabSequenceSelfTest(void);\nextern NSDictionary *LabDisplaySelfTest(void);')
replace_once('if ([path isEqualToString:@"/lab/sequence-test"])\n', 'if ([path isEqualToString:@"/lab/display-test"])\n            return YES;\n\n    if ([path isEqualToString:@"/lab/sequence-test"])\n')
replace_once('  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/sequence-test"])', r'''
  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/display-test"])
  {
    NSData *data = [NSPropertyListSerialization dataFromPropertyList:LabDisplaySelfTest()
      format:NSPropertyListXMLFormat_v1_0 errorDescription:NULL];
    HTTPDataResponse *res = [[HTTPDataResponse alloc] initWithData:data];
    [res setHttpHeaderValue:@"text/x-apple-plist+xml" forKey:@"Content-Type"];
    return [res autorelease];
  }

  if ([method isEqualToString:@"GET"] && [path isEqualToString:@"/lab/sequence-test"])''')
replace_once('[results setObject:@"04" forKey:@"revision"];', '[results setObject:@"05" forKey:@"revision"];')
p.write_text(s)
print("DISPLAY_SELFTEST_OK")
