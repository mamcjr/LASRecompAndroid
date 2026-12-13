// Performance overlay on Android (the in-game menu's Show FPS, ui/menu.mm; on by default there), drawn as in
// BOTWRecompAndroid and TOTKDroid - Swap2-Native's PerformanceOverlay.java, on the same canvas units (a unit is a dp) -
// so the ports look the same. A double tap on it switches full > compact > the frame rate alone (ui/touch_controls.mm),
// a finger drags it anywhere on the screen (g_settings.overlay_pos):
// - Compact, one line (about 520 x 34; wider with a driver badge): the frame rate (with frame generation, the game's >
//   the shown), the frame time, the app's RAM, the SoC's and the battery's temperature.
// - Full (270 x 286): the GPU's maker (or the custom driver's badge) and name, the frame rate and time, charts of the
//   frame rate, frame time and RAM (96 samples of 500 ms: 48 s), the GPU's time a frame (and its clock where the phone
//   lets an app read it), the CPU clusters' clock caps, the temperatures and battery level, the phone's free memory and
//   Android's thermal state.
// - Frame rate only: the number alone (a Discord ask: "way too many numbers").
// Settings (Video > Overlay settings): size 40-150 % (100 %: the other ports' 75 %), opacity 20-100 %, the background
// 0-100 % (0: the text alone, outlined), the frame rate colored against the rate aimed at, and a switch per item
// (g_settings.overlay_*): in the full view an item switched off reads "--"; on the compact line it's left out and the
// line is shorter. The readings: runtime/platform/android.c plat_device_stats (the battery and thermal state from the
// activity, LASRecompActivity.reportDeviceStats), the CPU caps from cpufreq (each cluster's scaling_max_freq), the
// GPU's time from vulkan/exec.c, frame generation from vulkan/framegen.c. Hidden while the menu is open.
// The driver's badge (orange): only when a driver the user chose runs, not the system's - TURNIP, PANVK, RADV, ADRENO,
// MALI... (vulkan/device.c vk_driver_badge).
// The 1% low (its own switch, off by default: OVERLAY_LOW1, both styles): the slowest 1% of the game's frames over the
// last 10 s (ui/low1.h), the frames timed here - the overlay is drawn once a game frame (frame generation's in-between
// frames redraw it: ui/menu.mm menu_redraw), so they don't hide a stutter. LARECOMP_LOW1_LOG=1: its value in the log
// each second.
#ifdef __ANDROID__
#include <SDL3/SDL.h>
#include <ctype.h>
#include <dirent.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "imgui.h"

extern "C" {
#include "platform.h"
#include "../settings.h"
uint64_t vk_gpu_busy_ns(void);  // vulkan/exec.c: the GPU's time working, all submissions so far
const char *vk_gpu_desc(void);  // vulkan/device.c: "<device> - <driver>"
const char *vk_driver_badge(const char **full);  // vulkan/device.c: a custom driver's badge (TURNIP...), "" the system's
bool fg_enabled(void);  // vulkan/framegen.c: frame generation on
uint64_t fg_generated_frames(void);  // its in-between frames so far
bool vk_pace_holds_30(void);  // vulkan/exec.c: Auto holds 30 fps
uint64_t vk_frame_counter(void);     // vulkan/device.c: the game's frames presented
unsigned vk_background_count(void);  // vulkan/device.c: the times the app went to the background
unsigned rt_reboot_count(void);      // main.c: the game's reboots (a seed switch, back to the start screen)
}
#include "low1.h"

extern ImFont *g_overlay_font;  // ui/menu.mm: Android's Roboto (Swap2-Native's draws with Android's sans-serif)
extern float g_screen_dp;       // ui/menu.mm: the screen's px a dp, and its height in pixels
extern int g_screen_h_px;

// Where it was last drawn (pixels: x, y, w, h): ui/touch_controls.mm drags it with a finger (g_settings.overlay_pos)
float g_perf_rect[4];

static void place(ImVec2 display, ImVec2 size) {  // its saved place, kept on the screen
    ImVec2 p(display.x - size.x - 16, 16);  // (the other ports': the top right)
    if (g_settings.overlay_pos[0] >= 0 && g_settings.overlay_pos[1] >= 0)
        p = ImVec2(g_settings.overlay_pos[0] * display.x, g_settings.overlay_pos[1] * display.y);
    p.x = fminf(fmaxf(p.x, 0), fmaxf(display.x - size.x, 0));
    p.y = fminf(fmaxf(p.y, 0), fmaxf(display.y - size.y, 0));
    ImGui::SetNextWindowPos(p);
    ImGui::SetNextWindowSize(size);
}

static long read_long(const char *path) {
    FILE *f = fopen(path, "re");
    long v = -1;
    if (f) {
        if (fscanf(f, "%ld", &v) != 1) v = -1;
        fclose(f);
    }
    return v;
}

// The CPU clusters' clock caps (cpufreq policies, found once, in order): each one's top clock now (scaling_max_freq,
// lowered by the phone when it holds back for heat or power) against its highest (cpuinfo_max_freq). Held back or
// back to full is logged (a change of the caps meanwhile at most every 30 s: some phones move them every second), so
// a slow stretch in a log can be matched with the phone holding the CPU back. A cluster whose cap Android doesn't let
// the app read shows "?".
#define NCL 8
static struct { char dir[64]; long max_khz, cap_khz; } cl[NCL];
static int ncl = -1;
static bool read_caps(void) {  // true: some cluster below its highest
    if (ncl < 0) {
        ncl = 0;
        for (int p = 0; p < 16 && ncl < NCL; p++) {
            char path[96];
            snprintf(path, sizeof path, "/sys/devices/system/cpu/cpufreq/policy%d/cpuinfo_max_freq", p);
            long mx = read_long(path);
            if (mx <= 0) continue;
            snprintf(cl[ncl].dir, sizeof cl[ncl].dir, "/sys/devices/system/cpu/cpufreq/policy%d", p);
            cl[ncl].max_khz = mx;
            ncl++;
        }
    }
    bool low = false, changed = false;
    for (int i = 0; i < ncl; i++) {
        char path[96];
        snprintf(path, sizeof path, "%s/scaling_max_freq", cl[i].dir);
        long c = read_long(path);
        if (c != cl[i].cap_khz) changed = true;
        cl[i].cap_khz = c;
        if (c > 0 && c < cl[i].max_khz) low = true;
    }
    static bool logged, was_low;
    static uint64_t last_log;
    uint64_t now = plat_now_ns();
    if (changed && (logged || low) && (low != was_low || now - last_log > 30000000000ull)) {  // (from the first cap on)
        char s[160] = "";
        for (int i = 0, n = 0; i < ncl && n < (int)sizeof s - 24; i++)
            n += snprintf(s + n, sizeof s - n, "%s%ld/%ld", i ? "  " : "", cl[i].cap_khz / 1000, cl[i].max_khz / 1000);
        fprintf(stderr, "[overlay] CPU caps (MHz now/highest): %s%s\n", s, low ? "" : " - back to full");
        logged = true;
        was_low = low;
        last_log = now;
    }
    return low;
}

static long mem_total_mb(void) {
    static long t = -1;
    if (t < 0) {
        long kb = 0;
        FILE *f = fopen("/proc/meminfo", "re");
        if (f) {
            if (fscanf(f, "MemTotal: %ld kB", &kb) != 1) kb = 0;
            fclose(f);
        }
        t = kb >> 10;
    }
    return t;
}

// The GPU's load (%) and clock (MHz), -1 where the phone doesn't let an app read them: Qualcomm's KGSL, a devfreq
// device named like a GPU (Mali and others), or /sys/kernel/gpu (some Samsung and MediaTek kernels)
static void gpu_load_clock(int *pct, int *mhz) {
    static int kind = -1;  // 0 none, 1 KGSL, 2 devfreq, 3 /sys/kernel/gpu
    static char dir[160];
    if (kind < 0) {
        kind = 0;
        if (read_long("/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage") >= 0) kind = 1;
        else if (DIR *d = opendir("/sys/class/devfreq")) {
            while (struct dirent *e = readdir(d)) {
                char low[96];
                int n = 0;
                for (; e->d_name[n] && n < 95; n++) low[n] = (char)tolower((unsigned char)e->d_name[n]);
                low[n] = 0;
                if (!strstr(low, "mali") && !strstr(low, "gpu")) continue;
                snprintf(dir, sizeof dir, "/sys/class/devfreq/%s", e->d_name);
                char p[200];
                snprintf(p, sizeof p, "%s/cur_freq", dir);
                if (read_long(p) > 0) { kind = 2; break; }
            }
            closedir(d);
        }
        if (!kind && read_long("/sys/kernel/gpu/gpu_clock") > 0) kind = 3;
    }
    *pct = *mhz = -1;
    char p[200];
    if (kind == 1) {
        *pct = (int)read_long("/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage");
        long hz = read_long("/sys/class/kgsl/kgsl-3d0/devfreq/cur_freq");
        if (hz > 0) *mhz = (int)(hz / 1000000);
    } else if (kind == 2) {
        snprintf(p, sizeof p, "%s/cur_freq", dir);
        long hz = read_long(p);
        if (hz > 0) *mhz = (int)(hz >= 1000000 ? hz / 1000000 : hz / 1000);  // (Hz, or kHz on some kernels)
        snprintf(p, sizeof p, "%s/load", dir);
        *pct = (int)read_long(p);
    } else if (kind == 3) {
        *pct = (int)read_long("/sys/kernel/gpu/gpu_busy");
        long c = read_long("/sys/kernel/gpu/gpu_clock");
        if (c > 0) *mhz = (int)(c >= 1000000 ? c / 1000 : c);  // (kHz, or MHz)
    }
    if (*pct > 100) *pct = -1;
}

// Drawing on Swap2's canvas: o its top left, u pixels a unit; text at a baseline, as Android's drawText
static ImDrawList *dl;
static ImFont *font;
static ImVec2 o;
static float u;
static float bg = 1;    // the background's opacity (g_settings.overlay_bg): the panels' rects (bg_rect)
static bool outline;    // a thin background: the text outlined in black, to read over the game
static ImU32 argb(uint32_t c) { return IM_COL32((c >> 16) & 255, (c >> 8) & 255, c & 255, c >> 24); }
static void rect(float x0, float y0, float x1, float y1, float r, uint32_t c) {
    dl->AddRectFilled(ImVec2(o.x + x0 * u, o.y + y0 * u), ImVec2(o.x + x1 * u, o.y + y1 * u), argb(c), r * u);
}
static void bg_rect(float x0, float y0, float x1, float y1, float r, uint32_t c) {  // (none at 0 %)
    uint32_t a = (uint32_t)lroundf((c >> 24) * bg);
    if (a) rect(x0, y0, x1, y1, r, (a << 24) | (c & 0xFFFFFF));
}
static float text_w(const char *s, float size) { return font->CalcTextSizeA(size * u, FLT_MAX, 0, s).x / u; }
static void text(const char *s, float x, float y, float size, uint32_t c) {
    float px = size * u;
    ImVec2 at(o.x + x * u, o.y + y * u - font->Ascent * px / font->FontSize);
    if (outline) {
        float d = fmaxf(1.0f, px * 0.07f);
        static const float k[8][2] = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}, {-0.7f, -0.7f}, {0.7f, -0.7f}, {-0.7f, 0.7f}, {0.7f, 0.7f}};
        for (const auto &e : k) dl->AddText(font, px, ImVec2(at.x + e[0] * d, at.y + e[1] * d), IM_COL32(0, 0, 0, 200), s);
    }
    dl->AddText(font, px, at, argb(c), s);
}
// Color the frame rate (g_settings.overlay_fps_color): green at 95 % or more of the rate aimed at - Frame rate 60 or
// 30 (fps_mode_now: 30 while the phone overheats), Auto 30 while it holds 30, else 60 - yellow at 80 % or more, red
// below; off: plain
static uint32_t fps_color(float fps, uint32_t plain) {
    if (!g_settings.overlay_fps_color || !isfinite(fps)) return plain;
    int mode = fps_mode_now();
    float t = mode == 1 || (mode == 0 && vk_pace_holds_30()) ? 30.0f : 60.0f;
    return fps >= t * 0.95f ? 0xFF5BE37D : fps >= t * 0.8f ? 0xFFFFD25A : 0xFFFF6B6B;
}
static void badge(const char *label, float x, float y, float w, uint32_t fill, uint32_t c) {
    rect(x, y, x + w, y + 20, 5, fill);
    text(label, x + 6, y + 14, 10, c);
}
static const char *number(char *b, float n) {  // one decimal, "--" when unknown
    if (isfinite(n)) snprintf(b, 16, "%.1f", n);
    else strcpy(b, "--");
    return b;
}

#define HN 96  // chart samples (every 500 ms: 48 s)
static float hist[3][HN];
static int hcount, hnext;
static void chart(int metric, float y, uint32_t color, const char *label) {
    bg_rect(12, y, 258, y + 34, 4, 0xFF1B293D);
    float mx = 1;
    for (int i = 0; i < hcount; i++)
        if (isfinite(hist[metric][i])) mx = fmaxf(mx, hist[metric][i]);
    ImVec2 pts[HN];
    int n = 0;
    for (int i = 0; i <= hcount; i++) {
        float v = i < hcount ? hist[metric][(hnext - hcount + i + HN) % HN] : NAN;
        if (isfinite(v)) {
            pts[n++] = ImVec2(o.x + (14 + 242 * i / 95.0f) * u, o.y + (y + 32 - 28 * v / mx) * u);
        } else {
            if (n > 1) dl->AddPolyline(pts, n, argb(color), 0, 1.3f * u);
            n = 0;
        }
    }
    text(label, 17, y + 11, 8, 0xFFAFC0D6);
}

// The 1% low (ui/low1.h): each game frame's time, from the overlay's last draw to this one. Only frames that follow on
// from each other count: the window starts over after a frame the overlay missed (Show FPS off a while, the menu open -
// it hides the overlay and covers the game - no window image), a time in the background, a reboot of the game and
// frame generation switched on or off. The time up to the draw after the one that started it over is not a frame
// either: it can hold what caused it (the pause in the background, a reboot's teardown). Its value once a second.
static Low1 low1;
static float low1_update(uint64_t now) {
    static uint64_t last_ns, last_frame, next_ns;
    static unsigned last_bg, last_reboots;
    static int last_gen = -1;
    static bool skip;
    static float value = NAN;
    static int log_on = -1;
    if (log_on < 0) log_on = getenv("LARECOMP_LOW1_LOG") && atoi(getenv("LARECOMP_LOW1_LOG"));
    uint64_t frame = vk_frame_counter();
    unsigned bg = vk_background_count(), reboots = rt_reboot_count();
    int gen = fg_enabled();
    bool follows = frame == last_frame + 1 && bg == last_bg && reboots == last_reboots && gen == last_gen;
    if (!follows) {
        if (log_on && low1.count)
            fprintf(stderr, "[low1] window starts over (%s)\n", bg != last_bg ? "background" : reboots != last_reboots
                    ? "reboot" : gen != last_gen ? "frame generation" : "frames missed");
        low1_reset(&low1);
        value = NAN, next_ns = now + 1000000000ull, skip = true;
    } else if (skip || !last_ns)
        skip = false;  // (timing starts again from this draw)
    else
        low1_add(&low1, now, (float)((now - last_ns) / 1e6));
    last_ns = now, last_frame = frame, last_bg = bg, last_reboots = reboots, last_gen = gen;
    if (now >= next_ns) {
        value = low1_fps(&low1, now);
        next_ns = now + 1000000000ull;
        if (log_on) fprintf(stderr, "[low1] %.1f fps (%d frames kept)\n", value, low1.count);
    }
    return value;
}

void perf_overlay_draw(ImVec2 display, float scale) {
    // the readings, twice a second (Swap2's samples). This runs once a game frame: frame generation's in-between
    // frames are counted by framegen.c
    static uint64_t next_ns, t0, gen0, busy0, last_sample;
    static int frames;
    static float shown = NAN, game_fps = NAN, gpu_ms = NAN;
    static int gpu_pct = -1, gpu_mhz = -1;
    static bool fg;
    static PlatDeviceStats ds;
    uint64_t now = SDL_GetTicksNS();
    int items = g_settings.overlay_items;
    frames++;
    if (now >= next_ns) {
        uint64_t gen = fg_generated_frames(), busy = vk_gpu_busy_ns();
        if (t0) {
            double dt = (now - t0) / 1e9;
            game_fps = (float)(frames / dt);
            shown = (float)((frames + (gen - gen0)) / dt);
            gpu_ms = frames ? (float)((busy - busy0) / 1e6 / frames) : NAN;  // (the GPU's time a game frame)
        }
        gen0 = gen, busy0 = busy, frames = 0, t0 = now;
        next_ns = now + 500000000ull;
        plat_device_stats(&ds);
        read_caps();
        if (items & OVERLAY_GPU) gpu_load_clock(&gpu_pct, &gpu_mhz);
        fg = fg_enabled();
        if (last_sample && now - last_sample > 2000000000ull) hcount = hnext = 0;  // (hidden a while: a new history)
        last_sample = now;
        hist[0][hnext] = items & OVERLAY_FPS ? game_fps : NAN;
        hist[1][hnext] = items & OVERLAY_FPS && game_fps > 0 ? 1000.0f / game_fps : NAN;
        hist[2][hnext] = items & OVERLAY_MEMORY ? (float)ds.rss_mb : NAN;
        hnext = (hnext + 1) % HN;
        if (hcount < HN) hcount++;
    }
    // (switched off, it keeps nothing: switched on again, the frames missed meanwhile start it over)
    float low1v = items & OVERLAY_LOW1 ? low1_update(now) : NAN;

    // what is shown (an item switched off reads "--")
    float fps = NAN, presented = NAN, ms = NAN, gms = NAN, soc = NAN, bat = NAN;
    int level = -1, thermal = -1, mhz = -1;
    long rss = -1, total = 0, avail = 0;
    char cpu[64] = "--";
    if (items & OVERLAY_FPS || g_settings.overlay_style == 2) {  // (the frame rate alone: whatever the switches say)
        fps = game_fps, presented = fg ? shown : game_fps;
        ms = fps > 0 ? 1000.0f / fps : NAN;
    }
    if (items & OVERLAY_GPU) gms = gpu_ms, mhz = gpu_mhz;
    if (items & OVERLAY_MEMORY) rss = ds.rss_mb, total = mem_total_mb(), avail = ds.avail_mb;
    if (items & OVERLAY_BATTERY) {
        soc = ds.soc_temp_c > 0 ? ds.soc_temp_c : NAN, bat = ds.batt_temp_c > 0 ? ds.batt_temp_c : NAN;
        level = ds.batt_pct >= 0 ? (int)lroundf(ds.batt_pct) : -1;
    }
    if (items & OVERLAY_THERMAL) thermal = ds.thermal;
    if (items & OVERLAY_CPU) {
        int n = 0;
        for (int i = 0; i < ncl; i++)
            if (cl[i].cap_khz > 0) n += snprintf(cpu + n, sizeof cpu - n, "%s%ld", n ? " / " : "", cl[i].cap_khz / 1000);
        if (n) snprintf(cpu + n, sizeof cpu - n, " MHz");
    }

    // the GPU: its name, maker and driver (one the user chose, not the system's, is marked: it changes what runs)
    static char gpu[96];
    static const char *brand = "GPU", *drv = "", *drv_full = "";
    if (!gpu[0]) {
        const char *d = vk_gpu_desc();
        const char *sep = strstr(d, " - ");
        if (d[0]) {
            snprintf(gpu, sizeof gpu, "%.*s", sep ? (int)(sep - d) : (int)strlen(d), d);
            drv = vk_driver_badge(&drv_full);
            char low[96];
            for (int i = 0; i < (int)sizeof low; i++) low[i] = (char)tolower((unsigned char)gpu[i]);
            brand = strstr(low, "adreno") ? "QUALCOMM" : strstr(low, "mali") || strstr(low, "immortalis") ? "ARM"
                    : strstr(low, "powervr") ? "IMAGINATION" : strstr(low, "xclipse") ? "SAMSUNG" : "GPU";
        }
    }

    bool detail = g_settings.overlay_style == 0, only_fps = g_settings.overlay_style == 2;
    bg = (g_settings.overlay_bg >= 0 && g_settings.overlay_bg <= 100 ? g_settings.overlay_bg : 100) / 100.0f;
    outline = bg < 0.35f;
    // (its 100 %: the other ports' 75 %, Swap2's size - the size setting here always started at 100)
    float size = (g_settings.overlay_scale >= 40 && g_settings.overlay_scale <= 150 ? g_settings.overlay_scale : 100) / 100.0f * 0.75f;
    float alpha = (g_settings.overlay_opacity >= 20 && g_settings.overlay_opacity <= 100 ? g_settings.overlay_opacity : 100) / 100.0f;
    char a[16], b[16], s[160], f[48];
    if (isfinite(presented) && presented > fps + 1) snprintf(f, sizeof f, "%s > %s FPS", number(a, fps), number(b, presented));
    else snprintf(f, sizeof f, "%s FPS", number(a, fps));
    char ram[24];
    if (rss < 0) strcpy(ram, "--");
    else snprintf(ram, sizeof ram, "%ld MB", rss);

    font = g_overlay_font ? g_overlay_font : ImGui::GetFont();
    uint32_t fcol = fps_color(fps, 0xFF6DE6EF);
    // compact: Swap2's items, each as wide as its widest reading (so the panel keeps its size) and a gap apart; the
    // ones switched off left out (the 1% low, after the frame time, only when switched on)
    static const float CGAP = 14;
    char cs[6][48];
    float cw[6], csz[6] = {15, 13, 13, 13, 13, 13};
    const uint32_t ccol[6] = {fcol, 0xFFFFFFFF, 0xFFFFCE78, 0xFFE3EAF5, 0xFFFFD477, 0xFFFFD477};
    const int cbit[6] = {OVERLAY_FPS, OVERLAY_FPS, OVERLAY_LOW1, OVERLAY_MEMORY, OVERLAY_BATTERY, OVERLAY_BATTERY};
    const char *widest[6] = {fg ? "88.8 > 88.8 FPS" : "88.8 FPS", "888.8 ms", "1% LOW 88.8", "RAM 8888 MB", "SoC 88.8\xc2\xb0",
                             "BAT 88.8\xc2\xb0"};
    char low1s[24];
    snprintf(low1s, sizeof low1s, "1%% LOW %s", number(a, low1v));
    snprintf(cs[0], sizeof cs[0], "%s", f);
    snprintf(cs[1], sizeof cs[1], "%s ms", number(a, ms));
    snprintf(cs[2], sizeof cs[2], "%s", low1s);
    snprintf(cs[3], sizeof cs[3], "RAM %s", ram);
    snprintf(cs[4], sizeof cs[4], "SoC %s\xc2\xb0", number(a, soc));
    snprintf(cs[5], sizeof cs[5], "BAT %s\xc2\xb0", number(a, bat));
    float cx = 12;
    int shown_items = 0;
    for (int i = 0; i < 6; i++) {
        cw[i] = 0;
        if (!(items & cbit[i])) continue;
        cw[i] = fmaxf(text_w(cs[i], csz[i]), text_w(widest[i], csz[i]));
        cx += cw[i] + CGAP;
        shown_items++;
    }
    // the driver's badge: TURNIP's 66 (82 in the full view), wider for a longer name; not by the frame rate alone
    bool custom = drv[0] && !only_fps;
    float bw = custom ? fmaxf(66, text_w(drv, 10) + 12) : 0;
    if (!detail && !only_fps && !shown_items && !custom) {  // (the compact line with nothing on it)
        g_perf_rect[2] = g_perf_rect[3] = 0;
        return;
    }
    // the frame rate alone: as wide as its widest reading, the panel's left bar off
    static const float FSZ = 17;
    float fw = fmaxf(text_w(f, FSZ), text_w(widest[0], FSZ));
    float W = detail ? 270 : only_fps ? fw + 20 : cx - CGAP + 12 + (custom ? bw + CGAP - 4 : 0), H = detail ? 286 : only_fps ? 30 : 34;
    // a unit is a dp, as Swap2's (this draws at the swapchain's size, the screen's scaled by display.y / its height)
    u = (g_screen_dp > 0 ? g_screen_dp : 2.75f) * size * (g_screen_h_px > 0 ? display.y / g_screen_h_px : scale);
    u = fminf(u, fminf(display.x / W, display.y / H));
    place(display, ImVec2(W * u, H * u));
    ImGui::PushStyleVar(ImGuiStyleVar_Alpha, alpha);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0, 0));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, 0);
    ImGui::Begin("##perf", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoBackground | ImGuiWindowFlags_NoInputs |
                                     ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing);
    dl = ImGui::GetWindowDrawList();
    o = ImGui::GetWindowPos();
    g_perf_rect[0] = o.x, g_perf_rect[1] = o.y, g_perf_rect[2] = W * u, g_perf_rect[3] = H * u;

    bg_rect(0, 0, W, H, only_fps ? 8 : 10, 0xE6101829);
    if (!only_fps) bg_rect(0, 8, 3, H - 8, 2, 0xFF50DBEB);
    if (only_fps) {
        text(f, 10, 21, FSZ, fcol);
    } else if (!detail) {
        float x = 12;
        for (int i = 0; i < 6; i++) {
            if (!(items & cbit[i])) continue;
            text(cs[i], x, 23, csz[i], ccol[i]);
            x += cw[i] + CGAP;
        }
        if (custom) badge(drv, x - 4, 7, bw, 0xFF4A2A12, 0xFFFF9F43);
    } else {
        // (the maker's name in a badge, not a recreation of its logo)
        if (custom) {
            float w = fminf(fmaxf(82, bw), 150);  // (right-aligned at 260, as TURNIP's)
            badge(drv, 260 - w, 9, w, 0xFF4A2A12, 0xFFFF9F43);
        } else {
            bg_rect(178, 9, 260, 29, 5, 0xFF203A50);
            text(brand, 184, 23, 10, 0xFF6DE6EF);
        }
        text("LAS / MONITOR", 12, 23, 10, 0xFF92A5BC);
        char title[96];
        snprintf(title, sizeof title, "%s", gpu[0] ? gpu : "GPU");
        for (int n = (int)strlen(title); n > 1 && text_w(title, 12) > 245;) title[--n] = 0;
        text(title, 12, 47, 12, 0xFFFFFFFF);
        text(f, 12, 72, 19, fcol);
        snprintf(s, sizeof s, "%s ms", number(a, ms));
        text(s, 175, 72, 15, 0xFFFFFFFF);
        chart(0, 82, 0xFF50DBEB, "FPS");
        if (items & OVERLAY_LOW1) text(low1s, 253 - text_w(low1s, 9), 82 + 11, 9, 0xFFFFCE78);  // (the chart's top right)
        chart(1, 123, 0xFFFFCE78, "ms");
        chart(2, 164, 0xFFA699FF, "RAM MB");
        char clk[16] = "";
        if (mhz > 0) snprintf(clk, sizeof clk, " %d MHz", mhz);  // (where the phone lets an app read it)
        snprintf(s, sizeof s, "GPU %s ms%s  |  RAM %s", number(a, gms), clk, ram);
        text(s, 12, 212, 11, 0xFFE3EAF5);
        snprintf(s, sizeof s, "CPU cap %s%s%s", cpu, custom ? "  |  " : "", custom ? drv_full : "");
        text(s, 12, 229, 10, custom ? 0xFFFF9F43 : 0xFFE3EAF5);
        char lv[8];
        if (level < 0) strcpy(lv, "--");
        else snprintf(lv, sizeof lv, "%d%%", level);
        snprintf(s, sizeof s, "SoC %s\xc2\xb0  BAT %s\xc2\xb0  %s", number(a, soc), number(b, bat), lv);
        text(s, 12, 246, 11, 0xFFFFD477);
        char fr[32], th[8];
        if (total <= 0) strcpy(fr, "--");
        else snprintf(fr, sizeof fr, "%.1f / %.1f GB", avail / 1024.0f, total / 1024.0f);
        if (thermal < 0) strcpy(th, "--");
        else snprintf(th, sizeof th, "%d", thermal);
        snprintf(s, sizeof s, "Free RAM %s  T:%s", fr, th);
        text(s, 12, 263, 10, 0xFFE3EAF5);
        text("500 ms samples \xc2\xb7 48 s history", 12, 279, 9, 0xFF92A5BC);
    }
    ImGui::Dummy(ImVec2(W * u, H * u));
    ImGui::End();
    ImGui::PopStyleVar(3);
}
#endif
