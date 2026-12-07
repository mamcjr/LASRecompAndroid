// Frame pacing: the game's speed doesn't depend on the frame rate.
// The game advances its world each frame by its frame period (16.67 ms) times the swap interval its frame timer
// (f_700000c910) reads from the system object - normally 1. When a frame takes longer than a vsync (GPU-bound at
// 32:9, a hitch), the next frame starts a vsync later but still advanced only 16.67 ms: slow motion (30 fps = half
// speed). tools/patches.py FRAME_STEPS_SITE routes that read here: we return how many vsyncs really passed since
// the last frame, so the world advances by the time that passed. The game's own waiting is unaffected (it reads
// the interval nowhere else). Shared by the macOS and Windows builds.
// FINDING (2026-10-09): forcing 2 steps did NOT change Link's walking speed - gameplay is a true fixed step per
// frame; this timer feeds something else. Kept for research, off by default.
//   LARECOMP_FRAMEPACE=1     hand the timer the vsyncs elapsed (default: the game's own value)
//   LARECOMP_FRAME_STEPS_MAX maximum steps per frame (default 4: after a long stall the game doesn't jump ahead)
//   LARECOMP_FORCE_STEPS=<n> (test) always n
#include <stdlib.h>

#include "../hle.h"

extern volatile uint64_t g_vsync_count;  // runtime/hle/vi.c
uint64_t g_frame_steps_late;             // (stats) frames that advanced more than one step

#ifdef __ANDROID__
#include <stdio.h>

#include "../settings.h"

// ---- thermal cap (Video > "30 fps when the phone overheats", g_settings.thermal_cap; from my other ports): at 60 fps
// a phone heats until Android lowers its clocks, and the frame rate then jumps between 60 and ~40; held at 30 it runs
// steady, cooler and on less power. Android's own reading, once a second (platform/android.c, from LASRecompActivity.
// reportDeviceStats): thermal status SEVERE (3) or worse, or the headroom forecast 10 s ahead at 1.0 or more
// (throttling ahead) -> 30 fps; back after 30 readings in a row below both (status under SEVERE, headroom under 0.9),
// a gap of over 2 s between readings starting the count again. Only the fixed 60: Auto and 30 drop to 30 already.
// LARECOMP_THERMAL_CAP=1 / 0 over the setting; LARECOMP_THERMAL_TEST=<from>,<to> (a test): the readings between those
// seconds of the run say SEVERE.
static volatile int g_thermal_hot;  // (1: too hot now)
static int thermal_cap_on(void) {
    static int env = -2;
    if (env == -2) env = getenv("LARECOMP_THERMAL_CAP") ? atoi(getenv("LARECOMP_THERMAL_CAP")) != 0 : -1;
    return env >= 0 ? env : g_settings.thermal_cap;
}
void framepace_thermal_sample(int thermal, float headroom) {
    static uint64_t last_ns, t0;
    static int cool;  // readings in a row below both lines
    static double from = -2, to;
    uint64_t now = plat_now_ns();
    bool gap = last_ns && now - last_ns > 2000000000ull;
    last_ns = now;
    if (from == -2) {
        from = -1;
        const char *e = getenv("LARECOMP_THERMAL_TEST");
        if (e && sscanf(e, "%lf,%lf", &from, &to) != 2) from = -1;
    }
    if (!t0) t0 = now;
    double s = (now - t0) / 1e9;
    if (from >= 0 && s >= from && s < to) thermal = 3;
    bool hot = thermal >= 3 || headroom >= 1.0f;
    bool cold = thermal >= 0 && thermal < 3 && headroom < 0.9f;  // (headroom -1: not known)
    if (gap) cool = 0;
    if (hot) {
        cool = 0;
        if (!g_thermal_hot) {
            g_thermal_hot = 1;
            LOG("[framepace] the phone is too hot (thermal status %d, headroom %.2f): 30 fps until it cools%s\n", thermal,
                headroom, thermal_cap_on() ? "" : " (cap off in the settings: not applied)");
        }
    } else if (cold && g_thermal_hot && ++cool >= 30) {
        g_thermal_hot = 0, cool = 0;
        LOG("[framepace] the phone has cooled (thermal status %d, headroom %.2f): the chosen frame rate again\n", thermal,
            headroom);
    }
}
bool framepace_thermal_capped(void) { return g_thermal_hot && thermal_cap_on() && g_settings.fps_mode == 2; }
int fps_mode_now(void) { return framepace_thermal_capped() ? 1 : g_settings.fps_mode; }

// Frame rate 30 (Video): the frame timer picks its interval from the vsyncs a frame really took, clamped to its
// state's minimum (+0x4e2) and maximum (+0x4e3); its GPU time only lets it step down. A frame that fits one vsync
// (Turnip with the render thread) brought the 60 fps mode back however slow the counters said the GPU was. So for
// the fixed 30 the minimum is raised to the maximum - the game's own 30 fps mode, two world steps a frame - and put
// back for Auto / 60. (We are inside the frame timer here, tools/patches.py FRAME_STEPS_SITE: x23 is its state.)
// Auto holds its 30 the same way while the pacer (vulkan/exec.c) holds it: the counters alone left the game choosing
// 60 for one frame in eight (2026-10-23, the stock driver at 23 ms of GPU a frame: slow motion in each) - after
// LASRecomp beta_5 cb9bc8d, "a real 30".
static void fixed_30(void) {
    static uint64_t obj;
    static int saved = -1;  // the game's own minimum while raised
    Cpu *c = kernel_current_cpu();
    uint64_t sys = c ? c->x[23] : 0;
    if (!sys) return;
    uint8_t *min = (uint8_t *)(uintptr_t)(sys + 0x4e2), max = *(uint8_t *)(uintptr_t)(sys + 0x4e3);
    extern bool vk_pace_holds_30(void);
    bool auto_hold = fps_mode_now() == 0 && vk_pace_holds_30();
    if (fps_mode_now() == 1 || auto_hold) {
        if (saved < 0 || obj != sys) {
            saved = *min, obj = sys;
            LOG("[pace] %s: the game's minimum interval %u -> %u\n", auto_hold ? "auto holds 30" : "frame rate 30", saved, max);
        }
        *min = max;
    } else if (saved >= 0 && obj == sys) {
        *min = (uint8_t)saved;
        saved = -1;
        LOG("[pace] the game's minimum interval back to %u\n", *min);
    }
}
#endif

uint32_t rt_frame_steps(uint32_t interval) {
#ifdef __ANDROID__
    fixed_30();
#endif
    static int on = -1, max_steps, forced;
    if (on < 0) {
        const char *e = ENV("LARECOMP_FRAMEPACE");
        on = e ? atoi(e) != 0 : 0;  // off by default: the world (Link's movement) doesn't use this step (tested)
        e = ENV("LARECOMP_FRAME_STEPS_MAX");
        max_steps = e ? atoi(e) : 4;
        if (max_steps < 1) max_steps = 1;
        e = ENV("LARECOMP_FORCE_STEPS");
        forced = e ? atoi(e) : 0;
    }
    static int ncall;
    if (ENV("LARECOMP_LOG_FRAMEPACE") && ncall++ % 120 == 0) LOG("[framepace] call %d interval %u vsync %llu\n", ncall, interval, (unsigned long long)g_vsync_count);
    if (forced > 0) return (uint32_t)forced;
    static uint64_t last;
    uint64_t now = __atomic_load_n(&g_vsync_count, __ATOMIC_RELAXED);
    uint64_t steps = last ? now - last : 1;
    last = now;
    if (!on) return interval;
    if (steps < interval) steps = interval;  // (the game's own 30 fps mode: it waits that many vsyncs anyway)
    if (steps < 1) steps = 1;
    if (steps > (uint64_t)max_steps) steps = (uint64_t)max_steps;
    if (steps > 1) g_frame_steps_late++;
    return (uint32_t)steps;
}
