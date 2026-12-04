// Fixed-2x budget policy, MIT. No GPU work while refresh-limited or paused.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum { LSFG_BUDGET_READY, LSFG_BUDGET_REFRESH, LSFG_BUDGET_PAUSED };
typedef struct {
    double last, baseline, paused_until;
    uint8_t late[30];
    unsigned index, late_count;
    bool generated;
} LsfgBudget;

static inline int lsfg_budget_step(LsfgBudget *b, double now, double hz, double fallback_period) {
    double dt = b->last > 0 ? now - b->last : 0;
    b->last = now;
    if (b->baseline <= 0) b->baseline = fallback_period;
    // Learn the real game's unloaded cadence during warm-up/pauses. Generated
    // intervals never raise their own baseline and hide an overload.
    if (!b->generated && dt > 0 && dt < 0.1) b->baseline = b->baseline * 0.9 + dt * 0.1;
    if (b->generated && dt > 0 && now >= b->paused_until) {
        unsigned late = dt > b->baseline * 1.25;
        b->late_count -= b->late[b->index];
        b->late_count += late;
        b->late[b->index] = (uint8_t)late;
        b->index = (b->index + 1) % 30;
        if (b->late_count >= 3) {
            b->paused_until = now + 5;
            memset(b->late, 0, sizeof b->late);
            b->index = b->late_count = 0;
        }
    }
    b->generated = false;
    if (now < b->paused_until) return LSFG_BUDGET_PAUSED;
    if (hz <= 1 || b->baseline * hz < 1.9) return LSFG_BUDGET_REFRESH;
    return LSFG_BUDGET_READY;
}
