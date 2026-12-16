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


# Refresh only the actual control connection owning an actively delivering
# mirror. Keep the upstream 60-second idle policy for all other connections.
def edit_once(name,old,new):
    p=root/"lib"/name
    s=p.read_text()
    assert s.count(old)==1, (name,old)
    p.write_text(s.replace(old,new))
edit_once("raop_rtp_mirror.h","void raop_rtp_mirror_destroy(", "int raop_rtp_mirror_recent_activity(raop_rtp_mirror_t *mirror);\nvoid raop_rtp_mirror_destroy(")
edit_once("raop_rtp_mirror.c",'#include "raop.h"','#include <time.h>\n#include "raop.h"')
edit_once("raop_rtp_mirror.c","    int joined;\n","    int joined;\n    time_t last_delivered_video;\n")
edit_once("raop_rtp_mirror.c","                free(payload_out);\n                break;",'''                if (valid_data) {
                    MUTEX_LOCK(raop_rtp_mirror->run_mutex);
                    raop_rtp_mirror->last_delivered_video = time(NULL);
                    MUTEX_UNLOCK(raop_rtp_mirror->run_mutex);
                }
                free(payload_out);
                break;''')
edit_once("raop_rtp_mirror.c","    raop_rtp_mirror->running = 1;\n    raop_rtp_mirror->joined = 0;",'''    raop_rtp_mirror->last_delivered_video = 0;
    raop_rtp_mirror->running = 1;
    raop_rtp_mirror->joined = 0;''')
edit_once("raop_rtp_mirror.c","void raop_rtp_mirror_stop(raop_rtp_mirror_t *raop_rtp_mirror) {",'''int raop_rtp_mirror_recent_activity(raop_rtp_mirror_t *mirror) {
    if (!mirror) return 0;
    time_t now = time(NULL);
    MUTEX_LOCK(mirror->run_mutex);
    int active = mirror->running && mirror->last_delivered_video > 0 &&
        now >= mirror->last_delivered_video &&
        difftime(now, mirror->last_delivered_video) <= 15.0;
    MUTEX_UNLOCK(mirror->run_mutex);
    return active;
}

void raop_rtp_mirror_stop(raop_rtp_mirror_t *raop_rtp_mirror) {''')
edit_once("httpd.h","    void  (*conn_destroy)(void *ptr);","    void  (*conn_destroy)(void *ptr);\n    int (*conn_recent_media)(void *ptr);")
edit_once("httpd.c","            if (now - connection->last_active > timeout_limit) {",'''            if (now - connection->last_active > timeout_limit &&
                httpd->callbacks.conn_recent_media && connection->user_data &&
                httpd->callbacks.conn_recent_media(connection->user_data)) {
                connection->last_active = now;
                logger_log(httpd->logger, LOGGER_INFO, "LAB_CONTROL_RENEWED_BY_VIDEO");
            }
            if (now - connection->last_active > timeout_limit) {''')
edit_once("raop.c","static void\nconn_destroy(void *ptr) {",'''static int
conn_recent_media(void *ptr) {
    raop_conn_t *conn = ptr;
    return conn && conn->raop_rtp_mirror &&
        raop_rtp_mirror_recent_activity(conn->raop_rtp_mirror);
}

static void
conn_destroy(void *ptr) {''')
edit_once("raop.c","    httpd_cbs.conn_destroy = &conn_destroy;","    httpd_cbs.conn_destroy = &conn_destroy;\n    httpd_cbs.conn_recent_media = &conn_recent_media;")
# Destruction of an unrelated HTTP/event socket must not flush the global
# decoder. Only the connection owning a mirror is allowed to flush it.
edit_once("raop.c","    logger_log(raop->logger, LOGGER_DEBUG, \"Destroying connection\");","    int owned_mirror = conn->raop_rtp_mirror != NULL;\n    logger_log(raop->logger, LOGGER_DEBUG, \"Destroying connection\");")
edit_once("raop.c","    if (raop->callbacks.video_flush) {\n        raop->callbacks.video_flush(raop->callbacks.cls);\n    }","    if (owned_mirror && raop->callbacks.video_flush) {\n        raop->callbacks.video_flush(raop->callbacks.cls);\n    }")
print("ACTIVE_MIRROR_CONTROL_TIMEOUT_PATCH_OK")


# Numeric diagnostics only, no raw packets. Preserve the signed return
# value when examining a recv error through the upstream unsigned packetlen.
edit_once("raop_rtp.c","            if (packetlen < 12)  {",'''            if ((int)packetlen < 0) continue;
            if (packetlen >= 12)
                logger_log(raop_rtp->logger, LOGGER_DEBUG, "LAB_AUDIO_UDP");
            if (packetlen < 12)  {''')
edit_once("raop_rtp.c","            } else if (type_c == 0x54 && packetlen >= 20) {",'''            } else if (type_c == 0x54 && packetlen >= 20) {
                logger_log(raop_rtp->logger, LOGGER_DEBUG, "LAB_AUDIO_SYNC");''')
edit_once("raop_rtp.c","                    if (payload_size == 4 && memcmp(payload, no_data_marker, 4) == 0) {",'''                    if (payload_size == 4 && memcmp(payload, no_data_marker, 4) == 0) {
                        logger_log(raop_rtp->logger, LOGGER_DEBUG, "LAB_AUDIO_MARKER");''')
print("AUDIO_TRANSPORT_DIAGNOSTICS_OK")

# RX60: bound RTP head-of-line wait while preserving filled entries.
edit_once("raop_buffer.c","    } else if (!entry->filled) {\n        /* Check how much we have space left in the buffer */\n        if (entry_count < RAOP_BUFFER_LENGTH) {\n            /* Return nothing and hope resend gets on time */\n            return NULL;\n        }\n        /* Risk of buffer overrun, return empty buffer */\n    }","    } else {\n        while (!entry->filled && entry_count >= 12) {\n            logger_log(raop_buffer->logger, LOGGER_DEBUG, \"LAB_AUDIO_RTP_SKIP\");\n            raop_buffer->first_seqnum += 1;\n            entry_count--;\n            entry = &raop_buffer->entries[raop_buffer->first_seqnum % RAOP_BUFFER_LENGTH];\n        }\n        if (!entry->filled) return NULL;\n    }")
print("RX60_BOUNDED_AUDIO_REORDER_OK")
