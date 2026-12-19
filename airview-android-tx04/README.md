# AirView TX04
Independent experimental sender for Android 10+ and the existing AirView RX03 iPad receiver.
- Original uses the TX03 direct MediaProjection -> encoder path.
- Automatic samples a 128x96 frame on an EGL framebuffer every 400 ms, detects uniform edge strips (including colored camera margins), and confirms the candidate three times before applying it. Ambiguous dark scenes retain the previous crop.
- Manual allows 0–24% of each edge, saved in local preferences. Set before starting; restart transmission to change.
- The EGL path crops the input texture and aspect-fits onto a 16:9 (landscape) or 9:16 (portrait) encoder canvas. Light 768x432/432x768, 30 FPS target, same 1.2 Mbps target as TX03. No stretch. Balanced 1024x576, HD 1280x720 (24 FPS target).
- AVX1 H.264 Annex B, PCM 48 kHz stereo, same PIN validation and saved pairing; first pairing required because TX04 is an independent development package. Android permission prompt remains.
- Rotation rebuilds encoder and capture texture without changing the AVX1 protocol.
- No access to secure/DRM-protected content. The app captures only with Android's standard MediaProjection consent.
- CI validates crop math and compiles/signs the APK. Real GPU rendering, orientation, latency and playback must be tested on the phone and iPad. Select Original if EGL fails.
