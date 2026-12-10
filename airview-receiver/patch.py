from pathlib import Path
import sys
root=Path(sys.argv[1])
p=root/"lib/byteutils.c"
s=p.read_text()
old="#  ifndef htonll\n#   ifdef SYS_ENDIAN_H"
new="#  if defined(__APPLE__) && defined(__arm__)\n#   ifndef htonll\n#    define htonll(x) __builtin_bswap64((uint64_t)(x))\n#   endif\n#   ifndef ntohll\n#    define ntohll(x) __builtin_bswap64((uint64_t)(x))\n#   endif\n#  elif !defined(htonll)\n#   ifdef SYS_ENDIAN_H"
assert s.count(old)==1
p.write_text(s.replace(old,new))
p=root/"lib/raop_rtp_mirror.c"
s=p.read_text()
old="/* OpenBSD does not have these options.  */\n#ifndef __OpenBSD__"
new="/* Optional keepalive controls are not in the iOS 5 SDK. */\n#if defined(TCP_KEEPINTVL) && defined(TCP_KEEPCNT)"
assert s.count(old)==1
s=s.replace(old,new).replace("#endif /* !__OpenBSD__ */","#endif /* optional keepalive controls */")
p.write_text(s)
print("LEGACY_SOCKET_PATCH_OK")
