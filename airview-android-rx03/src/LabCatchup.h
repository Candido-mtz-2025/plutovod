#ifndef LAB_CATCHUP_H
#define LAB_CATCHUP_H
/* RX64: a bounded presentation-only backlog controller. All compressed
 * reference pictures are still decoded. Counters are consecutive decoded
 * pictures, not wall-clock time. Lower/upper bands provide hysteresis. */
typedef struct {
    unsigned cap, late, healthy, moderate, severe, emergency, improve, settle;
} LabCatchupState;

static inline unsigned lab_catchup_count(unsigned old, int sample, unsigned max) {
    return sample ? (old < max ? old + 1 : max) : 0;
}

static inline unsigned lab_catchup_step(LabCatchupState *s, int advanced,
                                       int valid, int lag) {
    unsigned old = s->cap;
    s->late = lab_catchup_count(s->late, valid && lag > 200, 30);
    s->healthy = lab_catchup_count(s->healthy, !valid || lag < 80, 6);
    if (!advanced) {
        /* Preserve the legacy CPU and non-advanced GPU safety policy. */
        if (s->healthy >= 6) s->cap = 0;
        else if (s->cap || s->late >= 3) s->cap = 8;
        s->moderate = s->severe = s->emergency = s->improve = s->settle = 0;
        return s->cap;
    }

    s->moderate = lab_catchup_count(s->moderate, valid && lag >= 350, 12);
    s->severe = lab_catchup_count(s->severe, valid && lag >= 600, 12);
    s->emergency = lab_catchup_count(s->emergency, valid && lag >= 1000, 3);
    s->settle = lab_catchup_count(s->settle, valid && lag < 150, 30);

    /* A hard emergency cap remains available even without entering 20
     * first. Moderate lag alone never forces 8 fps merely by persisting. */
    if (s->healthy >= 6 || s->settle >= 30) s->cap = 0;
    else if (s->emergency >= 3 || s->severe >= 12) s->cap = 8;
    else if (!old && s->late >= 3) s->cap = 20;
    else if (old == 20 && s->moderate >= 12) s->cap = 15;
    else if (old == 8 || old == 15) {
        int threshold = old == 8 ? 500 : 300;
        s->improve = lab_catchup_count(s->improve, valid && lag < threshold, 12);
        if (s->improve >= 12) s->cap = old == 8 ? 15 : 20;
    } else s->improve = 0;

    if (s->cap != old) s->improve = 0;
    return s->cap;
}
#endif
