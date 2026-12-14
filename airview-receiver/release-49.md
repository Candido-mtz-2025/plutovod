# RX49 — timing lab

Base RX48 dc70b5a056066b00aceb7ad3e39b448fcb2b4222. Preserve 480/30, 720/30, Full HD 15/18, GPU lifetime and safety, audio and memory policy. Avoid assigning unchanged status text. Bounded 1 MiB current + 1 MiB previous logs. No new FPS mode, no swap/Android changes.

Callback diagnostics: cbN completed callbacks, cbGapN/AvgUs entry intervals, cbIdleN/AvgUs prior return to current entry, cbPtsN/AvgUs positive local mapped PTS deltas (<=2 s), cbOverlap cumulative concurrent entries, cbAvgUs overall consume time, cbLockAvgUs wait, cbPushAvgUs decoder pipeline. Exclude invalid durations and entry gaps >2 s. Callback is downstream of TCP/decrypt; cannot isolate socket wait or sender alone. GPU successful frame stage timings: texture creation, glFinish, presentRenderbuffer, texture release/cache flush. No payload or absolute timestamp recorded. All averages are per log window, zero count means unavailable.

Validation: build ARMv7 then compare matched 5–10 minute RX48/RX49 runs, 15 and Turbo18; check delta stutters, FPS, lag, A/V validity, failures and memory. Consider opt-in YUV420 probe only after evidence; no runtime claim before device test.
