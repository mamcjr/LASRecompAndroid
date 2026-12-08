// Performance overlay on Android (the in-game menu's Show FPS, ui/menu.mm; on by default there), like the ones Android
// emulators show: frame rate and frame time with a graph and 48 s charts, CPU clusters with their clock caps and this
// app's CPU share, the GPU (its maker, a custom driver - TURNIP, PANVK, ... - and its package) with its time a frame,
// load and clock, memory, temperatures, battery power and Android's thermal state (runtime/platform/android.c
// plat_device_stats; the battery and thermal state come from the activity, LASRecompActivity.reportDeviceStats).
// Hidden while the menu is open.
// Settings (Video > Overlay settings): style, size 40-150 %, opacity 20-100 % and a switch per item
// (g_settings.overlay_*). A finger drags it anywhere and a double tap switches full / compact (ui/touch_controls.mm).
#ifdef __ANDROID__
#include <SDL3/SDL.h>
#include <ctype.h>
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "imgui.h"

extern "C" {
#include "platform.h"
#include "../settings.h"
uint64_t vk_cum_wait_ns(void);  // vulkan/exec.c
uint64_t vk_gpu_busy_ns(void);  // vulkan/exec.c: the GPU's time working, all submissions so far
const char *vk_gpu_desc(void);  // vulkan/device.c: "<device> - <driver>"
const char *vk_driver_package(void);  // vulkan/android_driver.c: the custom driver's package, "" the system's
const char *vk_driver_badge(const char **full);  // vulkan/device.c: a custom driver's badge (TURNIP...), "" the system's
bool fg_enabled(void);  // vulkan/framegen.c: frame generation on
uint64_t fg_generated_frames(void);  // its in-between frames so far
}

#define FT_N 120  // frame times in the graph

static ImVec4 grade(float v, float good, float ok) {  // green / yellow / red
    return v >= good ? ImVec4(0.45f, 0.95f, 0.45f, 1) : v >= ok ? ImVec4(1.0f, 0.85f, 0.3f, 1) : ImVec4(1.0f, 0.4f, 0.35f, 1);
}

// Where it was last drawn (pixels: x, y, w, h): ui/touch_controls.mm drags it with a finger (g_settings.overlay_pos)
float g_perf_rect[4];

static void place(ImVec2 display, float scale) {  // its saved place, kept on the screen at its last size
    ImVec2 p(16 * scale, 16 * scale);
    if (g_settings.overlay_pos[0] >= 0 && g_settings.overlay_pos[1] >= 0)
        p = ImVec2(g_settings.overlay_pos[0] * display.x, g_settings.overlay_pos[1] * display.y);
    p.x = fminf(fmaxf(p.x, 0), fmaxf(display.x - g_perf_rect[2], 0));
    p.y = fminf(fmaxf(p.y, 0), fmaxf(display.y - g_perf_rect[3], 0));
    ImGui::SetNextWindowPos(p);
}

static void record(void) {
    ImVec2 p = ImGui::GetWindowPos(), z = ImGui::GetWindowSize();
    g_perf_rect[0] = p.x, g_perf_rect[1] = p.y, g_perf_rect[2] = z.x, g_perf_rect[3] = z.y;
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

// A label on a colored pill (the GPU's maker, the custom driver), then on the same line
static void badge(const char *s, ImU32 fill) {
    ImVec2 p = ImGui::GetCursorScreenPos(), z = ImGui::CalcTextSize(s);
    float pad = ImGui::GetFontSize() * 0.25f;
    ImGui::GetWindowDrawList()->AddRectFilled(ImVec2(p.x, p.y), ImVec2(p.x + z.x + 2 * pad, p.y + z.y), fill, pad);
    ImGui::SetCursorScreenPos(ImVec2(p.x + pad, p.y));
    ImGui::TextColored(ImVec4(1, 1, 1, 1), "%s", s);
    ImGui::SameLine(0, 2 * pad);
}

static const char *brand(const char *gpu, ImU32 *fill) {  // the GPU's maker, from its name
    static const struct { const char *in, *name; ImU32 fill; } b[] = {
        {"Adreno", "ADRENO", IM_COL32(196, 38, 46, 235)},   {"Mali", "MALI", IM_COL32(0, 132, 176, 235)},
        {"Immortalis", "MALI", IM_COL32(0, 132, 176, 235)}, {"Xclipse", "XCLIPSE", IM_COL32(40, 90, 200, 235)},
        {"PowerVR", "POWERVR", IM_COL32(110, 60, 160, 235)},
    };
    for (const auto &e : b)
        if (strstr(gpu, e.in)) { *fill = e.fill; return e.name; }
    return NULL;
}

// An orange dot (the phone holds the CPU back), then on the same line
static void throttle_dot(void) {
    float h = ImGui::GetTextLineHeight(), r = h * 0.22f;
    ImVec2 p = ImGui::GetCursorScreenPos();
    ImGui::GetWindowDrawList()->AddCircleFilled(ImVec2(p.x + h * 0.5f, p.y + h * 0.5f), r, IM_COL32(255, 140, 50, 255));
    ImGui::Dummy(ImVec2(h, h));
    ImGui::SameLine(0, 0);
}

#define HN 96  // chart samples (every 500 ms: 48 s)
static float hist[3][HN];  // frame rate, frame time, the app's RAM
static int hcount, hnext;
static void chart(int metric, const char *label, ImVec4 color, float w, float h) {
    float v[HN];
    int n = 0;
    float mx = 1;
    for (int i = 0; i < hcount; i++) {
        v[n] = hist[metric][(hnext - hcount + i + HN) % HN];
        if (!isfinite(v[n])) v[n] = 0;
        mx = fmaxf(mx, v[n]);
        n++;
    }
    ImGui::PushStyleColor(ImGuiCol_PlotLines, color);
    ImGui::PlotLines("##chart", v, n, 0, label, 0.0f, mx * 1.1f, ImVec2(w, h));
    ImGui::PopStyleColor();
}

void perf_overlay_draw(ImVec2 display, float scale) {
    // frame times: this runs once per presented frame
    static float ft[FT_N];
    static int nft, head;
    static uint64_t last_ns;
    uint64_t now = SDL_GetTicksNS();
    if (last_ns) {
        ft[head] = (float)((now - last_ns) / 1e6);
        head = (head + 1) % FT_N;
        if (nft < FT_N) nft++;
    }
    last_ns = now;

    // the rest twice a second
    // (fps: the game's own frames - this runs once per real frame; fps_fg: with frame generation's in-between ones)
    static uint64_t next_ns, t0, wait0, gen0, busy0, last_sample;
    static int frames;
    static float fps, fps_fg, avg_ms, max_ms, wait_pct, gpu_ms = NAN;
    static int gpu_pct = -1, gpu_mhz = -1;
    static bool capped;
    static PlatDeviceStats ds;
    int items = g_settings.overlay_items;
    frames++;
    if (now >= next_ns) {
        uint64_t w = vk_cum_wait_ns(), gen = fg_generated_frames(), busy = vk_gpu_busy_ns();
        if (t0) {
            double dt = (now - t0) / 1e9;
            fps = (float)(frames / dt);
            fps_fg = (float)((frames + (gen - gen0)) / dt);
            wait_pct = (float)((w - wait0) / 1e9 / dt * 100.0);
            if (wait_pct > 100) wait_pct = 100;
            gpu_ms = frames ? (float)((busy - busy0) / 1e6 / frames) : NAN;  // (the GPU's time a game frame)
        }
        wait0 = w, gen0 = gen, busy0 = busy;
        frames = 0;
        t0 = now;
        next_ns = now + 500000000ull;
        float s = 0, mx = 0;
        for (int i = 0; i < nft; i++) { s += ft[i]; if (ft[i] > mx) mx = ft[i]; }
        avg_ms = nft ? s / nft : 0;
        max_ms = mx;
        plat_device_stats(&ds);
        capped = read_caps();
        if (items & OVERLAY_GPU) gpu_load_clock(&gpu_pct, &gpu_mhz);
        if (last_sample && now - last_sample > 2000000000ull) hcount = hnext = 0;  // (hidden a while: a new history)
        last_sample = now;
        hist[0][hnext] = fps;
        hist[1][hnext] = fps > 0 ? 1000.0f / fps : NAN;
        hist[2][hnext] = (float)ds.rss_mb;
        hnext = (hnext + 1) % HN;
        if (hcount < HN) hcount++;
    }

    int sc = g_settings.overlay_scale, op = g_settings.overlay_opacity;
    float k = (sc >= 40 && sc <= 150 ? sc : 100) / 100.0f;  // (its size)
    bool fg = fg_enabled();
    long total = mem_total_mb();
    bool mem_low = total > 0 && ds.avail_mb > 0 && ds.avail_mb < total / 10;  // (under a tenth of the RAM free)
    place(display, scale);
    ImGui::PushStyleVar(ImGuiStyleVar_Alpha, (op >= 20 && op <= 100 ? op : 100) / 100.0f);
    ImGui::SetNextWindowBgAlpha(0.55f);
    if (g_settings.overlay_style == 1) {  // compact: one line - FPS, FPS+FG, frame time, the app's RAM, temperatures
        ImGui::Begin("##perf", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoInputs |
                                         ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing);
        ImGui::SetWindowFontScale(0.62f * k);
        ImGui::TextColored(grade(fps, 55, 28), "FPS %.0f", fps);
        if (fg) {  // (generating: about twice the real rate; paused: the same)
            ImGui::SameLine();
            ImGui::TextColored(fps_fg > fps * 1.3f ? ImVec4(0.45f, 0.95f, 0.45f, 1) : ImVec4(0.62f, 0.64f, 0.58f, 1),
                               "  FPS+FG %.0f", fps_fg);
        }
        ImGui::SameLine();
        ImGui::TextDisabled("  %.1f ms", fps > 0 ? 1000.0f / fps : 0.0f);
        ImGui::SameLine();
        if (mem_low) ImGui::TextColored(ImVec4(1.0f, 0.4f, 0.35f, 1), "  RAM %u MB", ds.rss_mb);
        else ImGui::Text("  RAM %u MB", ds.rss_mb);
        if (ds.soc_temp_c > 0) {
            ImGui::SameLine();
            ImGui::TextColored(grade(100 - ds.soc_temp_c, 35, 20), "  SoC %.0f\xc2\xb0" "C", ds.soc_temp_c);
        }
        if (ds.batt_temp_c > 0) {
            ImGui::SameLine();
            ImGui::TextColored(grade(100 - ds.batt_temp_c, 60, 55), "  Bat %.0f\xc2\xb0" "C", ds.batt_temp_c);
        }
        if (capped) {  // (the phone holds the CPU back)
            ImGui::SameLine();
            throttle_dot();
        }
        record();
        ImGui::End();
        ImGui::PopStyleVar();
        return;
    }
    ImGui::Begin("##perf", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoInputs |
                                     ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing);
    ImGui::SetWindowFontScale(0.62f * k);
    float gw = 260 * scale * k;  // (graph width; the charts tall enough for their label)
    float ch = fmaxf(26 * scale * k, ImGui::GetTextLineHeight() + 2 * ImGui::GetStyle().FramePadding.y + 2);

    if (items & OVERLAY_GPU) {  // the GPU's maker, the custom driver (TURNIP, PANVK, RADV...), the driver package
        const char *gpu = vk_gpu_desc(), *pkg = vk_driver_package(), *drv = vk_driver_badge(NULL);
        ImU32 fill;
        if (const char *b = brand(gpu, &fill)) badge(b, fill);
        if (*drv) badge(drv, IM_COL32(214, 92, 26, 235));  // (not with the system driver)
        ImGui::TextDisabled("%s", pkg && *pkg ? pkg : "system driver");
    }
    if (items & OVERLAY_FPS) {
        ImGui::TextColored(grade(fps, 55, 28), "%.0f FPS", fps);
        ImGui::SameLine();
        ImGui::TextDisabled("%.1f ms", fps > 0 ? 1000.0f / fps : 0.0f);
        if (fg) {  // (frame generation: the rate on the screen with its in-between frames - the same as FPS while paused)
            ImGui::SameLine();
            ImGui::TextColored(fps_fg > fps * 1.3f ? ImVec4(0.45f, 0.95f, 0.45f, 1) : ImVec4(0.62f, 0.64f, 0.58f, 1),
                               "  FPS+FG %.0f", fps_fg);
        }
        float graph[FT_N];  // (oldest first)
        for (int i = 0; i < nft; i++) graph[i] = ft[(head - nft + i + FT_N) % FT_N];
        ImGui::PushStyleColor(ImGuiCol_PlotLines, grade(fps, 55, 28));
        ImGui::PlotLines("##ft", graph, nft, 0, NULL, 0.0f, 100.0f, ImVec2(gw, 44 * scale * k));
        ImGui::PopStyleColor();
        ImGui::TextDisabled("frame avg %.1f ms  max %.0f ms", avg_ms, max_ms);
        ImGui::PushID("fps");
        chart(0, "FPS 48 s", ImVec4(0.45f, 0.95f, 0.45f, 1), gw, ch);
        ImGui::PopID();
        ImGui::PushID("ms");
        chart(1, "ms 48 s", ImVec4(1.0f, 0.85f, 0.3f, 1), gw, ch);
        ImGui::PopID();
    }

    if (items & OVERLAY_CPU) {
        char cpu[96] = "";
        for (int i = 0, n = 0; i < ds.ncluster && n < (int)sizeof cpu - 8; i++)
            n += snprintf(cpu + n, sizeof cpu - n, "%s%u", i ? " / " : "", ds.cluster_mhz[i]);
        ImGui::Text("CPU %s MHz", cpu);
        ImGui::SameLine();
        ImGui::TextDisabled("app %.0f%%", ds.cpu_pct);
        if (ncl > 0) {  // each cluster's cap against its highest; orange: held back
            char caps[128] = "";
            for (int i = 0, n = 0; i < ncl && n < (int)sizeof caps - 16; i++)
                n += cl[i].cap_khz > 0 ? snprintf(caps + n, sizeof caps - n, "%s%.1f", i ? " / " : "", cl[i].cap_khz / 1e6)
                                       : snprintf(caps + n, sizeof caps - n, "%s?", i ? " / " : "");
            ImGui::TextDisabled("   ");
            ImGui::SameLine(0, 0);
            if (capped) {
                throttle_dot();
                ImGui::TextColored(ImVec4(1.0f, 0.55f, 0.2f, 1), "caps %s GHz", caps);
            } else ImGui::TextDisabled("caps %s GHz", caps);
        }

        PlatAdpfStats adpf;
        plat_adpf_stats(&adpf);
        if (adpf.state > 0) {
            ImGui::TextColored(grade(adpf.target_ms - adpf.work_ms, 3.0f, 0.0f), "ADPF on (%d thr%s)",
                               adpf.threads, adpf.sessions > 1 ? ", split" : "");
            if (adpf.errors > 0) {
                ImGui::SameLine();
                ImGui::TextColored(ImVec4(1.0f, 0.4f, 0.35f, 1), "err %d (%d)", adpf.errors, adpf.last_error);
            }
            ImGui::SameLine();
            ImGui::TextDisabled("tgt %.1f ms", adpf.target_ms);
            if (adpf.render_ms > 0) {
                ImGui::TextDisabled("    game %.1f ms (cpu %d)  render %.1f ms (cpu %d)",
                                    adpf.game_ms, adpf.game_cpu, adpf.render_ms, adpf.render_cpu);
            } else {
                ImGui::TextDisabled("    game %.1f ms (cpu %d)", adpf.game_ms, adpf.game_cpu);
            }
        } else if (adpf.state == 0) {
            ImGui::TextDisabled("ADPF: init...");
        } else {
            ImGui::TextDisabled("ADPF: %s", adpf.state == -2 ? "disabled" : "unavailable");
        }
    }
    if (items & OVERLAY_GPU) {
        ImGui::Text("GPU %s", vk_gpu_desc());
        if (isfinite(gpu_ms))  // (green: well inside the frame's time)
            ImGui::TextColored(grade(fps > 0 ? 1000.0f / fps - gpu_ms : 0, 3.0f, 0.0f), "    %.1f ms a frame", gpu_ms);
        else ImGui::TextDisabled("    -- ms a frame");
        if (gpu_pct >= 0) { ImGui::SameLine(); ImGui::TextDisabled("load %d%%", gpu_pct); }
        if (gpu_mhz > 0) { ImGui::SameLine(); ImGui::TextDisabled("%d MHz", gpu_mhz); }
        ImGui::TextColored(grade(100 - wait_pct, 50, 20), "    waiting on the GPU %.0f%%", wait_pct);
    }
    if (items & OVERLAY_MEMORY) {
        ImGui::Text("RAM app %u MB", ds.rss_mb);
        ImGui::SameLine();
        if (total > 0 && ds.avail_mb > 0) {  // the phone's: used / total, red when little is left
            if (mem_low) ImGui::TextColored(ImVec4(1.0f, 0.4f, 0.35f, 1), "phone %ld / %ld MB  low", total - (long)ds.avail_mb, total);
            else ImGui::TextDisabled("phone %ld / %ld MB", total - (long)ds.avail_mb, total);
        } else ImGui::TextDisabled("free %u MB", ds.avail_mb);
        ImGui::PushID("ram");
        chart(2, "RAM 48 s", ImVec4(0.45f, 0.75f, 1.0f, 1), gw, ch);
        ImGui::PopID();
    }

    if (items & OVERLAY_BATTERY) {
        if (ds.soc_temp_c > 0) {
            ImGui::TextColored(grade(100 - ds.soc_temp_c, 35, 20), "SoC %.0f\xc2\xb0" "C", ds.soc_temp_c);
            ImGui::SameLine();
        }
        if (ds.batt_temp_c > 0) ImGui::TextColored(grade(100 - ds.batt_temp_c, 60, 55), "Battery %.0f\xc2\xb0" "C", ds.batt_temp_c);
        else ImGui::NewLine();
        if (ds.batt_pct >= 0) {
            if (ds.watts > 0) { ImGui::Text("Power %.1f W", ds.watts); ImGui::SameLine(); }
            ImGui::TextDisabled("battery %.0f%%", ds.batt_pct);
        }
    }
    static const char *const thermal[] = {"normal", "light", "moderate", "severe", "critical", "emergency", "shutdown"};
    if ((items & OVERLAY_THERMAL) && ds.thermal >= 0 && ds.thermal <= 6) {
        ImGui::TextColored(grade((float)(6 - ds.thermal), 6, 4), "Thermal: %s", thermal[ds.thermal]);
        if (ds.headroom > 0) {
            ImGui::SameLine();
            ImGui::TextDisabled("(headroom %.2f)", ds.headroom);
        }
    }
    if (!items) ImGui::TextColored(grade(fps, 55, 28), "%.0f FPS", fps);  // (every item off: the frame rate still)
    record();
    ImGui::End();
    ImGui::PopStyleVar();
}
#endif
