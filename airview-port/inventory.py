import pathlib,re,sys
root,sdk=map(pathlib.Path,sys.argv[1:])
headers=set()
for p in (root/"lib").rglob("*"):
    if p.suffix in (".c",".h"):
        headers.update(re.findall(r'^\s*#\s*include\s*<([^>]+)>',p.read_text(errors="replace"),re.M))
print("UxPlay core: pinned source; inventory only, not linked or executed.")
for h in sorted(headers):
    if (sdk/"usr/include"/h).exists(): status="SDK"
    elif h.startswith(("openssl/","plist/")): status="EXTERNAL LIBRARY"
    else: status="CHECK PLATFORM GUARDS / DEPENDENCY"
    print(f"{status:38} {h}")
print("No AirPlay receiver is installed or advertised by this build.")
