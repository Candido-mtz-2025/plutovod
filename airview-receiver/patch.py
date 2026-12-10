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

# Fail closed on entropy failure instead of accepting upstream's fallback PIN.
p=root/"lib/raop_handlers.h"
s=p.read_text()
old='''            if (pin_4 < 0) {
                logger_log(raop->logger, LOGGER_ERR, "Failed to generate random pin");
                pin_4 = 1234;
            }'''
new='''            if (pin_4 < 0) {
                logger_log(raop->logger, LOGGER_ERR, "Failed to generate random pin");
                http_response_init(response, "RTSP/1.0", 503, "Authentication unavailable");
                return false;
            }'''
assert s.count(old)==1
p.write_text(s.replace(old,new))
print("RANDOM_PASSWORD_FAIL_CLOSED_OK")

# Defensive guards for callback slots that upstream invokes unconditionally.
p=root/"lib/raop_handlers.h"
s=p.read_text()
old="plist_new_real(raop->callbacks.audio_set_client_volume(raop->callbacks.cls))"
new="plist_new_real(raop->callbacks.audio_set_client_volume ? raop->callbacks.audio_set_client_volume(raop->callbacks.cls) : -144.0)"
assert s.count(old)==1
s=s.replace(old,new)
old="    raop->callbacks.conn_feedback(raop->callbacks.cls);"
assert s.count(old)==1
s=s.replace(old,"    if (raop->callbacks.conn_feedback) raop->callbacks.conn_feedback(raop->callbacks.cls);")
p.write_text(s)
p=root/"lib/raop_rtp_mirror.c"
s=p.read_text()
for name in ("video_pause","video_resume"):
    old=f"raop_rtp_mirror->callbacks.{name}(raop_rtp_mirror->callbacks.cls);"
    assert s.count(old)>0
    s=s.replace(old,f"if (raop_rtp_mirror->callbacks.{name}) {old}")
p.write_text(s)
print("RECEIVER_CALLBACK_GUARDS_OK")
