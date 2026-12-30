#ifndef CC_SHAKE_H
#define CC_SHAKE_H

#include <math.h>
#include <stdbool.h>

// Motion is in screen points. Keep only the excursion from a turning
// point, never a history of mouse positions or a list of input events.
typedef struct {
    double excursion, lastStroke;
    int direction, strokes;
} CCShakeAxis;

typedef struct {
    CCShakeAxis x, y;
    double lastMove, start, startLevel, holdUntil;
    bool reducedMotion;
} CCShake;

static inline bool cc_shake_stroke(CCShakeAxis *axis, double delta, double now) {
    axis->excursion += delta;
    // Extending a stroke moves the extreme. Only reversing counts again.
    if (axis->excursion * axis->direction > 0) axis->excursion = 0;
    if (fabs(axis->excursion) < 24) return false;
    axis->direction = axis->excursion > 0 ? 1 : -1;
    axis->excursion = 0;
    if (now - axis->lastStroke > 0.16) axis->strokes = 0;
    axis->lastStroke = now;
    if (axis->strokes < 4) axis->strokes++;
    return axis->strokes == 4;
}

static inline bool cc_shake_move(CCShake *s, double dx, double dy, double now) {
    bool jump = fabs(dx) > 512 || fabs(dy) > 512;
    if (jump || now - s->lastMove > 0.16 || now < s->lastMove)
        s->x = s->y = (CCShakeAxis){0};
    s->lastMove = now;
    if (jump) return false;
    bool x = cc_shake_stroke(&s->x, dx, now);
    bool y = cc_shake_stroke(&s->y, dy, now);
    return x || y;
}

static inline double cc_shake_ease(double t) {
    t = fmax(0, fmin(1, t));
    return t*t*(3-2*t);
}

static inline double cc_shake_level(const CCShake *s, double now) {
    if (!s->holdUntil) return 0;
    if (s->reducedMotion) return now < s->holdUntil ? 1 : 0;
    if (now >= s->holdUntil) return 1 - cc_shake_ease((now-s->holdUntil)/0.24);
    return s->startLevel + (1-s->startLevel)*cc_shake_ease((now-s->start)/0.095);
}

static inline void cc_shake_trigger(CCShake *s, double now, bool reducedMotion) {
    if (!s->holdUntil || now >= s->holdUntil) {
        s->startLevel = cc_shake_level(s, now);
        s->start = now;
    }
    s->reducedMotion = reducedMotion;
    s->holdUntil = now + 0.42;
}

#endif
