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
