// Start screen, shown before the game boots (user 2026-10-08, styled after Dusklight's launcher): PLAY (with
// ‹ Vanilla / seed › picker), SETTINGS, QUIT, game-files status at the lower left. Nothing of the game ships with
// LAS Recomp: on first launch the user picks the folder with their own game files (1.0.0, 1.0.1 or 1.1.0), we check
// the main module's build id (runtime/game_addresses/versions.h), copy the files and build the game's data image; PLAY stays disabled until that worked. The background is a frame of the game's own title movie (from the user's files) once extracted.
//
// Skipped with --play, LARECOMP_NO_LAUNCHER=1, or any scripted test run (LARECOMP_INPUT): tests boot straight in.
// The in-game menu's "Title screen" comes back here without leaving the process (runtime/main.c reboots the game).
#ifdef __APPLE__
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#endif
#include <SDL3/SDL.h>
#include <ctype.h>
#include <dirent.h>
#include <pthread.h>
#include <string>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <vector>
#include <algorithm>
#include <atomic>

#include "i18n.h"
#include "imgui.h"
#include "imgui_internal.h"  // (SetKeyOwner)
#include "option_rows.h"
#include "settings_theme.h"
#include "osk.h"
#include "discord_button.h"
#ifdef __APPLE__
#include "imgui_impl_metal.h"
#else
#include "imgui_impl_vulkan.h"
#endif
#include "imgui_impl_sdl3.h"

extern "C" {
#ifndef LARECOMP_NO_FFMPEG  // (Android, for now: docs/ANDROID-PORT.md, Fase 2)
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libswscale/swscale.h>
#endif
#include "platform.h"
#include "paths.h"
#include "gamebuild.h"
#include "game_addresses.h"
#include "gamelib.h"
#include "romfs_build.h"
#include "settings.h"
#include "input_bind.h"
#ifdef __ANDROID__
#include "nvn/shader_prep.h"
#endif
void controls_bindings_draw(float scale);  // ui/controls_ui.mm
void ui_window_init(void);
SDL_Window *ui_window(void);
#ifdef __APPLE__
void *ui_metal_layer(void);
void *ui_metal_device(void);
#else
// runtime/nvn/vulkan: window frames and ImGui plumbing
bool vk_frame_begin(const float clear[4]);
void vk_frame_end(const char *shot_path);
void *vk_frame_cmd(void);
bool vk_imgui_backend_init(void);
void vk_imgui_backend_shutdown(void);
uint64_t vk_imgui_texture_rgba(const void *rgba, int w, int h);
#endif
}
#ifdef __APPLE__
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// (test) BGRA texture -> PNG (the game renderer's saver isn't up yet before the game boots)
static void save_png(id<MTLTexture> tex, const char *path) {
    size_t w = tex.width, h = tex.height;
    std::vector<uint8_t> px(w * h * 4);
    [tex getBytes:px.data() bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px.data(), w, h, 8, w * 4, cs,
                                             kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, strlen(path), false);
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL(url, (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
    if (dest) {  // (NULL when the file can't be created, e.g. its folder isn't there: CFRelease(NULL) traps)
        CGImageDestinationAddImage(dest, img, NULL);
        CGImageDestinationFinalize(dest);
        CFRelease(dest);
    } else fprintf(stderr, "[launcher] can't write %s\n", path);
    CFRelease(url), CGImageRelease(img), CGContextRelease(ctx), CGColorSpaceRelease(cs);
}
#endif

// The release tag this build is (also names the release files; Makefile / tools/bundle_macos.sh / make_dmg.sh read
// it): beta_<n> until 1.0, then v<major>.<minor>.<patch>.
#ifdef __ANDROID__
#define LARECOMP_VERSION "v0.3.8"
#else
#define LARECOMP_VERSION "beta_4"
#endif

// ------------------------------------------------------------------ update check
// The start screen asks GitHub for the project's releases once per launch (a background curl, which macOS and
// Windows 10+ ship) and offers the best one if it outranks this build: any v1.0.0+ above every beta, betas by
// number; other tags (the alpha_* ones) are ignored. Offline / no curl / anything unexpected: nothing is shown.
#define RELEASES_URL "https://api.github.com/repos/peiikai/LASRecomp/releases?per_page=100"
#define RELEASE_PAGE "https://github.com/peiikai/LASRecomp/releases/tag/"

static long long tag_rank(const std::string &t) {
    int n, a, b, c;
    char end;
    if (sscanf(t.c_str(), "beta_%d%c", &n, &end) == 1 && n > 0) return n;
    if (sscanf(t.c_str(), "v%d.%d.%d%c", &a, &b, &c, &end) == 3 && a >= 1 && b >= 0 && c >= 0 && b < 4096 && c < 4096)
        return (1LL << 48) + ((long long)a << 24) + ((long long)b << 12) + c;
    return -1;
}

// "Beta 2" / "1.0.0" (with_word: "Version 1.0.0")
static std::string tag_label(const std::string &t, bool with_word) {
    int n;
    char end;
    if (sscanf(t.c_str(), "beta_%d%c", &n, &end) == 1) return "Beta " + std::to_string(n);
    std::string v = t.size() > 1 && t[0] == 'v' ? t.substr(1) : t;
    return with_word ? "Version " + v : v;
}

static std::string g_update_tag;  // a newer release's tag (g_update_lock)
static pthread_mutex_t g_update_lock = PTHREAD_MUTEX_INITIALIZER;

static void *update_thread(void *) {
    std::string body;
    if (const char *t = getenv("LARECOMP_UPDATE_TAGS")) {  // (test) "beta_2,v1.0.0": these releases, no network
        for (const char *p = t; *p;) {
            const char *c = strchr(p, ',');
            body += "\"tag_name\": \"" + std::string(p, c ? c - p : strlen(p)) + "\"\n";
            p = c ? c + 1 : p + strlen(p);
        }
    } else {
#ifdef _WIN32
        const char *sr = getenv("SystemRoot");
        std::string curl = std::string(sr ? sr : "C:\\Windows") + "\\System32\\curl.exe";
#else
        std::string curl = "/usr/bin/curl";
#endif
        std::string out = std::string(rt_data_root()) + "/cache/releases.json";
        mkdir((std::string(rt_data_root()) + "/cache").c_str(), 0755);
        const char *av[] = {curl.c_str(), "-fsSL", "--max-time", "15", "-H", "Accept: application/vnd.github+json",
                            "-A", "LASRecomp/" LARECOMP_VERSION, RELEASES_URL, NULL};
        PlatProc p = plat_spawn(av, out.c_str(), false);
        if (!p || plat_proc_wait(p, true) != 0) { remove(out.c_str()); return NULL; }
        if (FILE *f = fopen(out.c_str(), "rb")) {
            char buf[8192];
            size_t n;
            while ((n = fread(buf, 1, sizeof buf, f)) > 0 && body.size() < (8u << 20)) body.append(buf, n);
            fclose(f);
        }
        remove(out.c_str());
    }
    std::string best;
    long long best_rank = tag_rank(LARECOMP_VERSION);
    for (size_t at = 0; (at = body.find("\"tag_name\"", at)) != std::string::npos;) {
        size_t q1 = body.find('"', body.find(':', at) + 1), q2 = q1 == std::string::npos ? q1 : body.find('"', q1 + 1);
        if (q2 == std::string::npos) break;
        std::string tag = body.substr(q1 + 1, q2 - q1 - 1);
        if (tag_rank(tag) > best_rank) best_rank = tag_rank(tag), best = tag;
        at = q2;
    }
    if (!best.empty()) fprintf(stderr, "[launcher] update available: %s (this build %s)\n", best.c_str(), LARECOMP_VERSION);
    pthread_mutex_lock(&g_update_lock);
    g_update_tag = best;
    pthread_mutex_unlock(&g_update_lock);
    return NULL;
}

// ------------------------------------------------------------------ game files
static std::string g_root;  // extracted game: <root>/exefs, <root>/romfs

static bool file_exists(const std::string &p) {
    struct stat st;
    return stat(p.c_str(), &st) == 0;
}

// The copied game files alone ("" = there), without the game code built from them
static std::string check_copied_files(const std::string &root) {
    if (!file_exists(root + "/exefs/main")) return "No game files";
    if (!game_version_of(root.c_str())) return "Wrong game version (needs v1.0.0, v1.0.1 or v1.1.0)";
#ifdef __ANDROID__
    char linked[1024];  // (the game files used in place: the player's own romfs/ or romfs.bin - romfs_build.h romfs.link)
    if (romfs_link_read(root.c_str(), linked, sizeof linked)) {
        struct stat st;
        if (stat(linked, &st) != 0) return "The game files folder was moved or can't be read";
        if (S_ISDIR(st.st_mode)) return file_exists(std::string(linked) + "/region_common") ? "" : "Game data missing";
        return file_exists(root + "/romfs/region_common") ? "" : "Game data missing";  // (their romfs.bin: the loose few here)
    }
#endif
    if (!file_exists(root + "/romfs/region_common") || !file_exists(root + "/romfs.bin")) return "Game data missing";
    return "";
}

#ifdef __ANDROID__
extern "C" bool native_wanted(void);  // (Native game code: nothing to build - runtime/native.c)
#endif

// "" = ready to play, else what is wrong
static std::string check_game_files(const std::string &root) {
    std::string why = check_copied_files(root);
#ifdef __ANDROID__
    if (why.empty() && native_wanted()) return why;
#endif
    if (why.empty() && !gamelib_present(root.c_str())) return "Game code not built yet";
    return why;
}

// ------------------------------------------------------------------ setup (background thread)
// The player brings their own game files: a folder holding exefs/ and romfs/. They're copied into the data root (APFS
// clones / hard links where the file system allows) and the data image the game reads is built from romfs/
// (runtime/romfs_build.c).
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static std::string g_src;           // the picked folder
static std::string g_job;           // current setup step / result for the status line
static std::string g_job_hint;      // a failure: what to do about it (shown under it)
static bool g_busy, g_job_failed;
static bool g_confirm_delete;       // game-files page: "Delete the game files?" shown

static void set_job(const std::string &s, bool failed = false, const std::string &hint = "") {
    pthread_mutex_lock(&g_lock);
    g_job = s;
    g_job_failed = failed;
    g_job_hint = hint;
    pthread_mutex_unlock(&g_lock);
}

// Setup failures: a short headline and what to do next (also LARECOMP_LAUNCHER_SHOT=<f>:fail<1-6>, screenshots)
enum { FAIL_NOT_FOUND = 1, FAIL_UNUSABLE, FAIL_COPY, FAIL_VERSION, FAIL_MISSING, FAIL_BUILD };
static void set_failure(int k) {
    static const char *const head[] = {"", "No game files found in that folder", "Those files can't be used",
                                       "Setup didn't finish", "Wrong version of the game", "Game files incomplete",
                                       "The game code didn't build"};
    static const char *const hint[] = {
        "",
        "Choose the folder that holds the game files.",
        "Choose the folder that holds the game files.",
        "Make sure there's about 12 GB free and try again.",
        "LAS Recomp needs version 1.0.0, 1.0.1 or 1.1.0 of the game.",
        "Some files are missing. Choose the folder again; if it happens again, dump the game again.",
        "Make sure there's about 2 GB free and try again. If it keeps happening, report it on Discord or GitHub."};
    if (k >= 1 && k <= 6) set_job(head[k], true, hint[k]);
}

static bool is_dir(const std::string &p) {
    struct stat st;
    return stat(p.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}

// exefs: the folder with main and main.npdm; romfs: the folder with region_common (the game's data root). Found
// in the picked folder or a few levels below it (dump tools nest them).
static void find_game(const std::string &dir, int depth, std::string &exefs, std::string &romfs, bool &unusable) {
    if (depth > 4 || (!exefs.empty() && !romfs.empty())) return;
    if (exefs.empty() && file_exists(dir + "/main") && file_exists(dir + "/main.npdm")) exefs = dir;
    if (romfs.empty() && is_dir(dir + "/region_common")) romfs = dir;
    DIR *d = opendir(dir.c_str());
    if (!d) return;
    std::vector<std::string> sub;
    while (struct dirent *e = readdir(d)) {
        std::string n = e->d_name;
        if (n[0] == '.') continue;
        std::string ext = n.size() > 4 ? n.substr(n.size() - 4) : "";
        for (auto &ch : ext) ch = (char)tolower((unsigned char)ch);
        if (ext == ".xci" || ext == ".nsp" || ext == ".nca" || ext == ".nsz" || ext == ".xcz") unusable = true;
        if (n != "region_common" && is_dir(dir + "/" + n)) sub.push_back(dir + "/" + n);
    }
    closedir(d);
    std::sort(sub.begin(), sub.end());
    for (auto &s : sub) find_game(s, depth + 1, exefs, romfs, unusable);
}

// A supported game version (runtime/game_addresses/versions.h)? Logs which one.
static bool build_id_ok(const std::string &exefs) {
    char label[32];
    const char *v = game_release_label(exefs.c_str(), label, sizeof label);
    fprintf(stderr, "[launcher] game files: %s\n", v ? (std::string("version ") + v).c_str() : "an unsupported version");
    return v != NULL;
}

// progress (the overlay's bar): the romfs copy, then the image build - each about the size of romfs/
static std::atomic<unsigned long long> g_done, g_total;
// The bar: copying and the data image are the first tenth, building the game code (runtime/gamebuild.c) the rest
static unsigned long long g_phase_base;
static std::atomic<float> g_build_frac{-1};  // -1: not building
static bool g_copy_skipped;                  // (only the game code to build: the bar is all of that)
static void setup_progress(uint64_t done, uint64_t) { g_done = g_phase_base + done; }
static void build_progress(double f, const char *step) {
    g_build_frac = (float)f;
    static const char *last;
    if (step != last) last = step, set_job(step);
}
static float extract_progress(void) {
    unsigned long long t = g_total, d = g_done;
    float b = g_build_frac, f = b >= 0 ? (g_copy_skipped ? b : 0.1f + 0.9f * b) : t ? 0.1f * (float)((double)d / (double)t) : 0;
    return f < 0 ? 0 : f > 0.99f ? 0.99f : f;
}

// Builds the game code from the copied files (a few minutes); false = failed (the job line says so)
static bool build_game_code(void) {
#ifdef __ANDROID__
    if (native_wanted()) return true;  // (the game's own code runs as it is)
#endif
    int cores = SDL_GetNumLogicalCPUCores(), ram_gb = SDL_GetSystemRAM() / 1024;
    GameBuildOpts o = {build_progress, cores < ram_gb - 2 ? cores : ram_gb - 2 > 1 ? ram_gb - 2 : 1};
    char why[256] = "";
    g_build_frac = 0;
    bool ok = gamebuild_run(g_root.c_str(), &o, why, sizeof why);
    if (!ok) {
        fprintf(stderr, "[launcher] game code: %s\n", why);
#ifdef __ANDROID__  // (the reason on screen: a tester can report it without adb)
        if (why[0]) set_job("The game code didn't build", true, why);
        else set_failure(FAIL_BUILD);
#else
        set_failure(FAIL_BUILD);
#endif
    }
    return ok;
}

#ifdef __ANDROID__
static bool romfs_damaged(const std::string &root);
#endif
static void *extract_thread(void *) {
    std::string src;
    pthread_mutex_lock(&g_lock);
    src = g_src;
    pthread_mutex_unlock(&g_lock);
    g_done = 0, g_total = 0, g_phase_base = 0, g_build_frac = -1, g_copy_skipped = false;
    std::string exefs, romfs;
    bool unusable = false;  // (game packages rather than its files)
#ifdef __ANDROID__
    extern std::atomic<bool> g_android_imported;
    if (g_android_imported.exchange(false)) {  // (the activity copied exefs/ and built romfs.bin: below) the code
        if (!build_game_code()) goto done;
        extern void android_drop_same_release(void);
        android_drop_same_release();  // (the same release imported again: it replaces the one put aside)
        goto check;
    }
#endif
    if (src.empty() && check_copied_files(g_root).empty()) {  // copied already (an update needs new game code)
        g_copy_skipped = true;
        if (!build_game_code()) goto done;
        goto check;
    }
    set_job("Looking for the game files...");
    find_game(src, 0, exefs, romfs, unusable);
    if (exefs.empty() || romfs.empty()) { set_failure(unusable ? FAIL_UNUSABLE : FAIL_NOT_FOUND); goto done; }
    if (!build_id_ok(exefs)) { set_failure(FAIL_VERSION); goto done; }
    {
        // (the picked folder can't be LAS Recomp's own copy: setting up again deletes that first)
        char a[4096], b[4096];
        mkdir(g_root.c_str(), 0755);
        if (realpath(exefs.c_str(), a) && realpath(g_root.c_str(), b) && !strncmp(a, b, strlen(b)) &&
            (a[strlen(b)] == '/' || a[strlen(b)] == '\\' || !a[strlen(b)])) {
            set_failure(FAIL_NOT_FOUND);
            goto done;
        }
        rt_remove_game_files(g_root.c_str());  // (an earlier or interrupted setup's; removes the folder too)
        mkdir(g_root.c_str(), 0755);
        unsigned long long rbytes = romfs_dir_bytes(romfs.c_str());
        g_total = 2 * rbytes;
        set_job("Copying the game files...");
        if (!romfs_copy_tree(exefs.c_str(), (g_root + "/exefs").c_str(), NULL) ||
            !romfs_copy_tree(romfs.c_str(), (g_root + "/romfs").c_str(), setup_progress)) {
            set_failure(FAIL_COPY);
            goto done;
        }
        g_phase_base = rbytes, g_done = rbytes;
        set_job("Building the game data image...");
        char why[256] = "";
        if (!romfs_build((g_root + "/romfs").c_str(), (g_root + "/romfs.bin").c_str(), setup_progress, why, sizeof why)) {
            fprintf(stderr, "[launcher] romfs image: %s\n", why);
#ifdef __ANDROID__
            set_job("Could not build the game data image", true, why[0] ? why : "Check free storage and import the game folder again.");
#else
            set_failure(FAIL_COPY);
#endif
            goto done;
        }
        if (!build_game_code()) goto done;
    }
check:
    {
        std::string why = check_game_files(g_root);
        if (why.empty()) set_job("Game files ready.");
#ifdef __ANDROID__
        if (why.empty() && romfs_damaged(g_root))  // (romfs_check: ready, but the game may crash on them)
            set_job("Game files damaged or changed", true,
                    "Some of the game's files are missing, renamed or changed (the log names them). The game may crash: "
                    "dump the game again from your console and set it up again.");
#endif
        else set_failure(why.find("version") != std::string::npos ? FAIL_VERSION : FAIL_MISSING);
    }
done:
    pthread_mutex_lock(&g_lock);
    g_busy = false;
    pthread_mutex_unlock(&g_lock);
    return NULL;
}

#ifdef __ANDROID__
// ------------------------------------------------------------------ Android: the system's pickers (SAF)
// Android has no POSIX path to a folder the player picks: LASRecompActivity opens the system's folder picker, finds
// exefs/ and romfs/ in the picked folder (a few levels down too, as find_game), checks the game version with
// nativeBuildIdOk, copies exefs/ into <g_root> and builds romfs.bin straight from the picked romfs/ (nativeBuildRomfs:
// no copy of its 6 GB first; only the few files opened by path stay loose), then the setup goes on as on the desktop
// with the game code (runtime/gamebuild.c, on the phone itself). The Vulkan driver is
// picked the same way (a Turnip .zip, copied to the drivers folder the activity loads from at start).
#include <jni.h>
std::atomic<bool> g_android_imported{false};
static std::string g_driver_msg;
static bool g_driver_restart;  // (that message asks for a restart: the Restart now button)
static std::string g_save_msg;
static std::atomic<bool> g_save_busy{false};

// Shader preparation (runtime/nvn/shader_prep.h): on the start screen, in the background, when the shader caches are
// cold (a new build, translator, GPU driver or memory mode since the last one); PLAY waits for it
static std::atomic<bool> g_prep_running{false};
static std::atomic<int> g_prep_done{0}, g_prep_total{0};
static bool g_play_after_prep;
static volatile int g_prep_cancel;
static void prep_progress(int done, int total) { g_prep_done = done, g_prep_total = total; }
struct PrepArgs { char *root, *tag; };
static void *prep_thread(void *arg) {
    PrepArgs *a = (PrepArgs *)arg;
    if (shader_prep_run(a->root, prep_progress, &g_prep_cancel) && !g_prep_cancel) shader_prep_done(a->tag);
    free(a->root), free(a->tag), free(a);
    g_prep_running = false;
    return NULL;
}
static void android_prep_start(void) {  // (the game files are ready)
    if (g_prep_running.load()) return;
    char tag[1024];
    renderer_prepare_tag(tag, sizeof tag);
    if (!shader_prep_due(tag)) return;
    fprintf(stderr, "[shader] preparation due (%s)\n", tag);
    g_prep_running = true;
    g_prep_done = 0, g_prep_total = 0;
    PrepArgs *a = (PrepArgs *)malloc(sizeof *a);
    a->root = strdup(g_root.c_str()), a->tag = strdup(tag);
    pthread_t t;
    if (pthread_create(&t, NULL, prep_thread, a) == 0) pthread_detach(t);
    else { free(a->root), free(a->tag), free(a); g_prep_running = false; }
}

static std::string save_transfer_path() {
    const char *override = getenv("LARECOMP_SAVE_DIR");
    std::string dir = override ? override : g_settings.rando_seed[0]
        ? std::string("rando/") + g_settings.rando_seed + "/save" : "save";
    if (dir.empty() || dir[0] != '/') dir = std::string(rt_data_root()) + "/" + dir;
    return dir + "/save_0";
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeSaveTransferDone(JNIEnv *env, jclass, jstring message) {
    const char *text = env->GetStringUTFChars(message, NULL);
    pthread_mutex_lock(&g_lock);
    g_save_msg = text ? text : "Save transfer failed.";
    pthread_mutex_unlock(&g_lock);
    if (text) env->ReleaseStringUTFChars(message, text);
    g_save_busy = false;
}

static void transfer_saves(int mode) {
    if (g_save_busy.exchange(true)) return;
    pthread_mutex_lock(&g_lock);
    g_save_msg = "Waiting for the save picker / transferring saves...";
    pthread_mutex_unlock(&g_lock);
    JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
    jobject act = (jobject)SDL_GetAndroidActivity();
    bool called = false;
    if (env && act) {
        jclass c = env->GetObjectClass(act);
        jmethodID method = env->GetStaticMethodID(c, "transferSaves", "(Ljava/lang/String;I)V");
        jstring path = env->NewStringUTF(save_transfer_path().c_str());
        if (method && path) { env->CallStaticVoidMethod(c, method, path, mode); called = true; }
        if (env->ExceptionCheck()) { env->ExceptionClear(); called = false; }
        if (path) env->DeleteLocalRef(path);
        env->DeleteLocalRef(c);
        env->DeleteLocalRef(act);
    }
    if (!called) {
        pthread_mutex_lock(&g_lock);
        g_save_msg = "Could not open the save picker.";
        pthread_mutex_unlock(&g_lock);
        g_save_busy = false;
    }
}

static void android_call(const char *method) {  // a static method of the activity
    JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
    jobject act = (jobject)SDL_GetAndroidActivity();
    if (!env || !act) return;
    jclass c = env->GetObjectClass(act);
    jmethodID m = env->GetStaticMethodID(c, method, "()V");
    if (m) env->CallStaticVoidMethod(c, m);
    if (env->ExceptionCheck()) env->ExceptionClear();
    env->DeleteLocalRef(c);
    env->DeleteLocalRef(act);
}

// The log file (Driver compatibility; runtime/platform/android.c): written to a folder the player picks
// (LASRecompActivity pickLogFolder / openLog), where a file manager can open it - Android/data/ is out of its reach
extern "C" void android_log_file(bool on);
extern "C" bool vk_adreno_8xx(const char *name);  // (Driver compatibility's Automatic: runtime/nvn/vulkan/device.c)
extern "C" bool vk_lrz_auto(const char *name);
extern "C" bool vk_adreno_7xx(const char *name);
extern "C" bool vk_lrz_at_start(void);
extern "C" const char *vk_driver_env_at_start(void);  // (Driver variables as the app started: vulkan/device.c)
extern "C" const char *vk_gpu_name(void);
static std::string g_log_folder;  // its name ("Download/LASRecomp"), "" with none
static bool g_log_folder_read;

static void log_folder_read() {  // (LASRecompActivity.logFolderName, once: then from each pick)
    JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
    jobject act = (jobject)SDL_GetAndroidActivity();
    if (!env || !act) return;
    jclass c = env->GetObjectClass(act);
    jmethodID m = env->GetStaticMethodID(c, "logFolderName", "()Ljava/lang/String;");
    jstring s = m ? (jstring)env->CallStaticObjectMethod(c, m) : NULL;
    if (env->ExceptionCheck()) { env->ExceptionClear(); s = NULL; }
    if (s) {
        const char *t = env->GetStringUTFChars(s, NULL);
        pthread_mutex_lock(&g_lock);
        g_log_folder = t ? t : "";
        pthread_mutex_unlock(&g_lock);
        if (t) env->ReleaseStringUTFChars(s, t);
        env->DeleteLocalRef(s);
    }
    env->DeleteLocalRef(c);
    env->DeleteLocalRef(act);
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeLogFolderPicked(JNIEnv *env, jclass, jstring name) {
    const char *t = env->GetStringUTFChars(name, NULL);
    pthread_mutex_lock(&g_lock);
    if (t && *t) g_log_folder = t;  // ("": cancelled - the folder before stays)
    pthread_mutex_unlock(&g_lock);
    if (t) env->ReleaseStringUTFChars(name, t);
    if (g_settings.log_file) android_log_file(true);  // (the file moves to the folder, with this run's lines so far)
}

extern "C" JNIEXPORT jboolean JNICALL Java_com_lasrecomp_LASRecompActivity_nativeBuildIdOk(JNIEnv *env, jclass, jbyteArray head) {
    if (env->GetArrayLength(head) < 0x54) return JNI_FALSE;
    uint8_t b[20];  // (the main program's build ID: a supported version, runtime/game_addresses/versions.h)
    env->GetByteArrayRegion(head, 0x40, 20, (jbyte *)b);
    const GameVersion *v = game_version_by_build_id(b);
    fprintf(stderr, "[launcher] game files: %s%s\n", v ? "version " : "an unsupported version", v ? v->label : "");
    return v ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeImportChecking(JNIEnv *, jclass) {
    pthread_mutex_lock(&g_lock);
    g_busy = true;
    pthread_mutex_unlock(&g_lock);
    g_done = 0, g_total = 0, g_phase_base = 0, g_build_frac = -1, g_copy_skipped = false;
    set_job("Checking game files and free storage...");
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeImportBegin(JNIEnv *env, jclass, jstring name) {
    const char *n = env->GetStringUTFChars(name, NULL);
    pthread_mutex_lock(&g_lock);
    g_busy = true;
    g_src = n ? n : "";
    pthread_mutex_unlock(&g_lock);
    if (n) env->ReleaseStringUTFChars(name, n);
    // a release already here is put aside (the start screen's version choice; the same release imported again
    // replaces it once this one is ready: extract_thread); an earlier or interrupted setup's files are removed
    extern bool android_put_aside_current(void);
    if (!android_put_aside_current()) rt_remove_game_files(g_root.c_str());
    mkdir(g_root.c_str(), 0755);
    g_done = 0, g_total = 0, g_phase_base = 0, g_build_frac = -1, g_copy_skipped = false;
    set_job("Copying the game files...");
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeImportProgress(JNIEnv *, jclass, jlong done, jlong total) {
    g_total = (unsigned long long)total;  // (exefs/ copied, then the data image read straight from romfs/: one pass)
    g_done = (unsigned long long)done;
}

// The few romfs/ files the runtime opens by path rather than through romfs.bin: the movies (hle/movie.c, the start
// screen's background) and the sheets the texture patches scan (nvn/texpatch.c load_refs). Only these stay loose.
static bool keep_loose(const char *rel) {
    static const char *const files[] = {
        "region_common/ui/Game.arc", "region_common/ui/StartUp.arc", "regionUS/common/ui/GameRegionCommon.arc",
        "regionEU/common/ui/GameRegionCommon.arc", "region_common/actor/ItemBottle.bfres",
        "region_common/actor/Playerlink.bfres", "region_common/actor/ItemFairy.bfres",
        "region_common/actor/ItemMagicPowder.bfres", "region_common/ui/pictogram.bffnt"};
    size_t n = strlen(rel);
    if (n > 5 && !strcmp(rel + n - 5, ".webm")) return true;
    for (const char *f : files)
        if (!strcmp(rel, f)) return true;
    return false;
}

// (from upstream LASRecomp beta_5.3: its issues #391 / #389) A copy with one of the game's files damaged, renamed or
// missing crashed at boot with nothing saying why. romfs/'s files are checked by name and size against the game's
// (game_addresses.c game_romfs_check_*) and their total against the version's; the six game code files some copies
// also have at the romfs root are left out when exefs/ has them at the same size (their bytes aren't at hand here, as
// upstream compares them). The log names the odd files; romfs.check keeps the counts for the start screen
// (romfs_damaged). The game still plays: a translation mod changes sizes too.
static std::atomic<int> g_romfs_check_epoch;
static void romfs_check(const RomfsEntry *e, int n) {
    enum { LOGGED = 20 };
    const GameVersion *v = game_version_of(g_root.c_str());
    GameRomfsCheck *c = game_romfs_check_begin(v);
    int odd = 0, copies = 0;
    uint64_t bytes = 0;
    for (int i = 0; i < n; i++) {
        struct stat st;
        if (!strchr(e[i].path, '/') && game_romfs_exefs_name(e[i].path) &&
            stat((g_root + "/exefs/" + e[i].path).c_str(), &st) == 0 && (uint64_t)st.st_size == e[i].size) {
            copies++;
            continue;
        }
        bytes += e[i].size;
        if (!game_romfs_check_file(c, e[i].path, e[i].size) && odd++ < LOGGED)
            fprintf(stderr, "[launcher] romfs: not one of the game's files: %s (%llu bytes)\n", e[i].path,
                    (unsigned long long)e[i].size);
    }
    if (odd > LOGGED) fprintf(stderr, "[launcher] romfs: %d more files that aren't the game's\n", odd - LOGGED);
    if (copies) fprintf(stderr, "[launcher] romfs: %d copies of the game code at the root, ignored\n", copies);
    int missing = game_romfs_check_end(c);
    if (missing) fprintf(stderr, "[launcher] romfs: %d of the game's files missing or changed\n", missing);
    uint64_t want = game_romfs_bytes(v);
    if (want && bytes != want)
        fprintf(stderr, "[launcher] romfs: %llu bytes in %d files, this version's are %llu: damaged or changed game files\n",
                (unsigned long long)bytes, n - copies, (unsigned long long)want);
    if (FILE *f = fopen((g_root + "/romfs.check").c_str(), "w")) {
        fprintf(f, "odd %d\nmissing %d\nbytes %llu\nwant %llu\n", odd, missing, (unsigned long long)bytes,
                (unsigned long long)want);
        fclose(f);
    }
    g_romfs_check_epoch++;
}

// Called by the activity's import thread with romfs/'s files (relative paths, sizes): romfs.bin straight from the
// picked folder - each file's descriptor from openRomfsFile(index) - and the loose few beside it. Returns NULL, or why
// it failed.
struct RomfsJni { JNIEnv *env; jobject act; jmethodID open; };
static int romfs_jni_open(void *ctx, int index) {
    RomfsJni *j = (RomfsJni *)ctx;
    int fd = j->env->CallIntMethod(j->act, j->open, (jint)index);
    if (j->env->ExceptionCheck()) { j->env->ExceptionClear(); return -1; }
    return fd;
}
extern "C" JNIEXPORT jstring JNICALL Java_com_lasrecomp_LASRecompActivity_nativeBuildRomfs(JNIEnv *env, jobject act,
                                                                                          jobjectArray paths, jlongArray sizes) {
    int n = env->GetArrayLength(paths);
    std::vector<std::string> keep_alive(n);
    std::vector<RomfsEntry> entries(n);
    std::vector<jlong> sz(n);
    if (n) env->GetLongArrayRegion(sizes, 0, n, sz.data());
    for (int i = 0; i < n; i++) {
        jstring s = (jstring)env->GetObjectArrayElement(paths, i);
        const char *c = env->GetStringUTFChars(s, NULL);
        keep_alive[i] = c ? c : "";
        if (c) env->ReleaseStringUTFChars(s, c);
        env->DeleteLocalRef(s);
        entries[i] = {keep_alive[i].c_str(), (uint64_t)sz[i]};
    }
    jclass cls = env->GetObjectClass(act);
    RomfsJni j = {env, act, env->GetMethodID(cls, "openRomfsFile", "(I)I")};
    env->DeleteLocalRef(cls);
    if (!j.open) { env->ExceptionClear(); return env->NewStringUTF("Internal error: openRomfsFile missing."); }
    romfs_check(entries.data(), n);
    set_job("Building the game data image...");
    g_phase_base = g_done;  // (exefs/ copied: the image's bytes follow)
    char why[256] = "";
    std::string romfs = g_root + "/romfs";
    mkdir(romfs.c_str(), 0755);
    bool ok = romfs_build_entries(entries.data(), n, romfs_jni_open, &j, (g_root + "/romfs.bin").c_str(),
                                  romfs.c_str(), keep_loose, setup_progress, why, sizeof why);
    if (ok) return NULL;
    fprintf(stderr, "[launcher] romfs image: %s\n", why);
    return env->NewStringUTF(why[0] ? why : "Could not build the game data image. Check free storage and try again.");
}

// Called by the activity's import thread with a ready-made romfs.bin beside exefs/ (hactool's --romfs, or one from
// another install) instead of a romfs/ folder: copied as one file into <root>/romfs.bin - one file through the file
// provider instead of every one in romfs/ - its files checked from its own tables (romfs_check: names, sizes, the
// total), and the loose few the runtime opens by path taken out of it (keep_loose). fd is the picked file's (closed
// here). Returns NULL, or why it failed. From BOTWRecompAndroid (47270e8).
struct ImgEntries { std::vector<std::string> paths; std::vector<uint64_t> sizes; };
static void img_entry(void *ud, const char *path, uint64_t, uint64_t size) {
    ImgEntries *l = (ImgEntries *)ud;
    l->paths.push_back(path);
    l->sizes.push_back(size);
}
extern "C" JNIEXPORT jstring JNICALL Java_com_lasrecomp_LASRecompActivity_nativeUseRomfsImage(JNIEnv *env, jobject, jint fd) {
    char why[256] = "";
    if (!romfs_image_fd_ok(fd, why, sizeof why)) {
        close(fd);
        fprintf(stderr, "[launcher] romfs.bin: %s\n", why);
        return env->NewStringUTF(why);
    }
    set_job("Copying the game data image...");
    g_phase_base = g_done;
    std::string out = g_root + "/romfs.bin";
    struct stat st;
    uint64_t size = fstat(fd, &st) == 0 ? (uint64_t)st.st_size : 0, done = 0;
    FILE *f = fopen(out.c_str(), "wb");
    static uint8_t buf[8 << 20];  // (the import's one thread)
    bool ok = f != NULL;
    lseek(fd, 0, SEEK_SET);
    while (ok && done < size) {
        ssize_t r = read(fd, buf, sizeof buf);
        if (r <= 0) { ok = false; break; }
        ok = fwrite(buf, 1, (size_t)r, f) == (size_t)r;
        done += (uint64_t)r;
        setup_progress(done, size);
    }
    if (f && fclose(f) != 0) ok = false;
    close(fd);
    if (!ok) {
        fprintf(stderr, "[launcher] romfs.bin: copy stopped at %llu of %llu bytes\n", (unsigned long long)done,
                (unsigned long long)size);
        return env->NewStringUTF("Could not copy romfs.bin. Check free storage and try again.");
    }
    int img = open(out.c_str(), O_RDONLY);
    ImgEntries l;
    ok = img >= 0 && romfs_image_files(img, img_entry, &l, why, sizeof why);
    if (ok) {
        std::vector<RomfsEntry> e(l.paths.size());
        for (size_t i = 0; i < e.size(); i++) e[i] = {l.paths[i].c_str(), l.sizes[i]};
        fprintf(stderr, "[launcher] romfs.bin: %zu files\n", e.size());
        romfs_check(e.data(), (int)e.size());
        std::string romfs = g_root + "/romfs";
        mkdir(romfs.c_str(), 0755);
        ok = romfs_image_extract(img, romfs.c_str(), keep_loose, why, sizeof why);
    }
    if (img >= 0) close(img);
    if (ok) return NULL;
    fprintf(stderr, "[launcher] romfs.bin: %s\n", why);
    return env->NewStringUTF(why[0] ? why : "Could not read romfs.bin. Copy it again and retry.");
}

// The game files used in place (Game files: Use them in place): the picked romfs/ folder or ready-made romfs.bin where
// it is, by its path (the activity has the access to all files then). Its files checked (romfs_check, from the folder or
// the image's own tables), the loose few taken out of a romfs.bin into <root>/romfs (a folder has them itself), and
// <root>/romfs.link written with the path: services/fs.c reads the game's data from there, no copy. Returns NULL, or why
// it failed. From BOTWRecompAndroid (f1d15ba, 47270e8).
static void walk_romfs(const std::string &dir, const std::string &rel, ImgEntries *l, int depth) {
    DIR *d = depth < 32 ? opendir(dir.c_str()) : NULL;
    if (!d) return;
    while (struct dirent *e = readdir(d)) {
        if (e->d_name[0] == '.') continue;  // (as romfs_build's scan)
        std::string p = dir + "/" + e->d_name, r = rel.empty() ? e->d_name : rel + "/" + e->d_name;
        struct stat st;
        if (stat(p.c_str(), &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) walk_romfs(p, r, l, depth + 1);
        else img_entry(l, r.c_str(), 0, (uint64_t)st.st_size);
    }
    closedir(d);
}
extern "C" JNIEXPORT jstring JNICALL Java_com_lasrecomp_LASRecompActivity_nativeUseRomfsInPlace(JNIEnv *env, jobject,
                                                                                               jstring jpath) {
    const char *c = env->GetStringUTFChars(jpath, NULL);
    std::string path = c ? c : "";
    if (c) env->ReleaseStringUTFChars(jpath, c);
    set_job("Checking the game files...");
    struct stat st;
    if (path.empty() || stat(path.c_str(), &st) != 0) return env->NewStringUTF("The game files can't be read where they are.");
    char why[256] = "";
    ImgEntries l;
    bool ok = true;
    if (S_ISDIR(st.st_mode)) {
        walk_romfs(path, "", &l, 0);
        if (!file_exists(path + "/region_common")) ok = false, snprintf(why, sizeof why, "%s isn't the game's romfs folder", path.c_str());
    } else {
        int fd = open(path.c_str(), O_RDONLY);
        ok = fd >= 0 && romfs_image_fd_ok(fd, why, sizeof why) && romfs_image_files(fd, img_entry, &l, why, sizeof why);
        if (ok) {
            std::string romfs = g_root + "/romfs";
            mkdir(romfs.c_str(), 0755);
            ok = romfs_image_extract(fd, romfs.c_str(), keep_loose, why, sizeof why);
        }
        if (fd >= 0) close(fd);
        else snprintf(why, sizeof why, "can't open %s", path.c_str());
    }
    if (ok) {
        std::vector<RomfsEntry> e(l.paths.size());
        for (size_t i = 0; i < e.size(); i++) e[i] = {l.paths[i].c_str(), l.sizes[i]};
        fprintf(stderr, "[launcher] game data in place: %s, %zu files\n", path.c_str(), e.size());
        romfs_check(e.data(), (int)e.size());
        FILE *f = fopen((g_root + "/romfs.link").c_str(), "wb");
        ok = f && fprintf(f, "%s\n", path.c_str()) > 0;
        if (f && fclose(f) != 0) ok = false;
        if (!ok) snprintf(why, sizeof why, "can't write romfs.link");
    }
    if (ok) return NULL;
    fprintf(stderr, "[launcher] game data in place: %s\n", why);
    return env->NewStringUTF(why[0] ? why : "The game files can't be used where they are.");
}

// An earlier version copied all of romfs/ beside romfs.bin (about 6 GB twice): once the image is there, only the
// loose few stay (keep_loose).
static void prune_loose(const std::string &dir, const std::string &rel) {
    DIR *d = opendir(dir.c_str());
    if (!d) return;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        std::string p = dir + "/" + e->d_name, r = rel.empty() ? e->d_name : rel + "/" + e->d_name;
        struct stat st;
        if (lstat(p.c_str(), &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            prune_loose(p, r);
            rmdir(p.c_str());  // (only when it was left empty)
        } else if (!keep_loose(r.c_str())) {
            remove(p.c_str());
        }
    }
    closedir(d);
}
static void *prune_thread(void *) {
    prune_loose(g_root + "/romfs", "");
    fprintf(stderr, "[launcher] loose game files trimmed to what the runtime opens by path\n");
    return NULL;
}
// Several game versions installed (the start screen's PLAY ‹ version ›): the one in play where it always was -
// extracted/ and the game code next to the executable, res/lasgame.so (+ .id) - and the others beside them as
// extracted-<release>/ and res/lasgame-<release>.so. Switching renames (no copy); importing another release puts the
// current one aside first, importing the same release replaces it. Saves are shared.
static int g_version_epoch;  // (bumped at each switch: the release line reads its label again)
// The game files in root were found damaged or changed at their setup (romfs_check's romfs.check: files that aren't
// the game's, the game's missing or changed, another total). None there (set up before this check): false.
// (test) LARECOMP_ROMFS_CHECK=<file>: that file read in place of root's.
static bool romfs_damaged(const std::string &root) {
    static std::string memo_root;
    static int memo_epoch = -1, memo_version = -1;
    static bool memo;
    if (root == memo_root && memo_epoch == g_romfs_check_epoch.load() && memo_version == g_version_epoch) return memo;
    memo_root = root, memo_epoch = g_romfs_check_epoch.load(), memo_version = g_version_epoch, memo = false;
    const char *test = getenv("LARECOMP_ROMFS_CHECK");
    if (FILE *f = fopen(test ? test : (root + "/romfs.check").c_str(), "r")) {
        int odd = 0, missing = 0;
        unsigned long long bytes = 0, want = 0;
        if (fscanf(f, "odd %d missing %d bytes %llu want %llu", &odd, &missing, &bytes, &want) == 4)
            memo = odd > 0 || missing > 0 || (want && bytes != want);
        fclose(f);
    }
    return memo;
}
static std::string release_of(const std::string &root) {
    char label[32];
    const char *v = game_release_label((root + "/exefs").c_str(), label, sizeof label);
    return v ? v : "";
}
static bool release_ok(const std::string &r) {  // ("1.0.1": a release label, the only names renamed or removed here)
    if (r.empty() || r.size() > 15) return false;
    for (char ch : r)
        if (!(ch >= '0' && ch <= '9') && ch != '.') return false;
    return true;
}
static std::string version_dir(const std::string &r) { return g_root + "-" + r; }
static std::string lib_path(const std::string &r) {  // (the game code of release r; "" = the one in play)
    char exe[1100];
    if (!plat_exe_path(exe, sizeof exe)) return "";
    char *sl = strrchr(exe, '/');
    if (sl) *sl = 0;
    return std::string(exe) + "/" + (r.empty() ? std::string(GAMELIB_NAME) : "lasgame-" + r + ".so");
}
static void move_lib(const std::string &from, const std::string &to) {
    std::string a = lib_path(from), b = lib_path(to);
    if (a.empty() || b.empty() || a == b) return;
    remove(b.c_str()), remove((b + ".id").c_str());
    rename(a.c_str(), b.c_str()), rename((a + ".id").c_str(), (b + ".id").c_str());
}
static bool dir_exists(const std::string &p) {
    struct stat st;
    return stat(p.c_str(), &st) == 0 && S_ISDIR(st.st_mode);
}
// The releases put aside (extracted-<release>/ with game files in it)
static std::vector<std::string> other_versions(void) {
    std::vector<std::string> out;
    size_t sl = g_root.find_last_of('/');
    std::string parent = sl == std::string::npos ? "." : g_root.substr(0, sl);
    std::string prefix = (sl == std::string::npos ? g_root : g_root.substr(sl + 1)) + "-";
    if (DIR *d = opendir(parent.c_str())) {
        while (struct dirent *e = readdir(d)) {
            std::string n = e->d_name;
            if (n.compare(0, prefix.size(), prefix) || !release_ok(n.substr(prefix.size()))) continue;
            std::string r = n.substr(prefix.size());
            if (file_exists(version_dir(r) + "/exefs/main")) out.push_back(r);
        }
        closedir(d);
    }
    std::sort(out.begin(), out.end());
    return out;
}
// "v1.0.0, v1.0.1": the release in play and the others, each once (one set up again shows twice while its new copy
// builds: the old one stays until then)
static std::string versions_text(const std::vector<std::string> &others) {
    std::vector<std::string> seen{release_of(g_root)};
    std::string have = "v" + seen[0];
    for (const std::string &o : others)
        if (std::find(seen.begin(), seen.end(), o) == seen.end()) seen.push_back(o), have += ", v" + o;
    return have;
}
static bool is_base_release(const std::string &r) { return r == "1.0.0"; }  // (kept: no Remove for it)
// The base release in play with others installed: its game files stay (no Delete for them)
static bool base_kept(void) { return is_base_release(release_of(g_root)) && !other_versions().empty(); }
static bool remove_version_dir(const std::string &r) {  // (a release put aside, its game code too)
    if (!release_ok(r)) return false;
    std::string lib = lib_path(r);
    if (!lib.empty()) remove(lib.c_str()), remove((lib + ".id").c_str());
    return !dir_exists(version_dir(r)) || plat_remove_tree(version_dir(r).c_str());
}
// The release in play put aside (false: nothing to put aside - no game files there, or not a known release)
static bool put_aside_current(void) {
    std::string r = release_of(g_root);
    if (!release_ok(r)) return false;
    if (dir_exists(version_dir(r)) && !remove_version_dir(r)) return false;
    if (rename(g_root.c_str(), version_dir(r).c_str()) != 0) return false;
    move_lib("", r);
    fprintf(stderr, "[launcher] game files %s put aside\n", r.c_str());
    return true;
}
bool android_put_aside_current(void) { return put_aside_current(); }  // (nativeImportBegin, above)
void android_drop_same_release(void) {  // (extract_thread, above: an import of a release already put aside)
    std::string r = release_of(g_root);
    if (release_ok(r) && dir_exists(version_dir(r)) && remove_version_dir(r))
        fprintf(stderr, "[launcher] game files %s replaced\n", r.c_str());
    g_version_epoch++;
}
// Release r (put aside earlier) in play; the one in play put aside
static bool switch_version(const std::string &r) {
    if (!release_ok(r) || !dir_exists(version_dir(r))) return false;
    if (dir_exists(g_root) && !put_aside_current() && !rt_remove_game_files(g_root.c_str())) return false;
    if (rename(version_dir(r).c_str(), g_root.c_str()) != 0) return false;
    move_lib(r, "");
    g_version_epoch++;
    fprintf(stderr, "[launcher] game files %s in play\n", r.c_str());
    return true;
}

static void android_prune_loose(void) {  // (start screen, game files ready)
    static bool done;
    if (done) return;
    done = true;
    struct stat st;
    if (stat((g_root + "/romfs.bin").c_str(), &st) != 0 || st.st_size < (1ll << 30)) return;
    pthread_t t;
    if (pthread_create(&t, NULL, prune_thread, NULL) == 0) pthread_detach(t);
}

// 0 copied, 1 cancelled, 2 no game files found, 3 game packages instead of files, 4 another version, 5 copy failed
extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeImportFailure(JNIEnv *env, jclass, jstring reason) {
    const char *message = env->GetStringUTFChars(reason, NULL);
    set_job("Setup didn't finish", true, message ? message : "Could not import game files. Please try again.");
    if (message) env->ReleaseStringUTFChars(reason, message);
    pthread_mutex_lock(&g_lock);
    g_busy = false;
    pthread_mutex_unlock(&g_lock);
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeImportDone(JNIEnv *, jclass, jint result) {
    if (result == 0) {
        g_android_imported = true;
        pthread_t t;
        pthread_create(&t, NULL, extract_thread, NULL);
        pthread_detach(t);
        return;
    }
    pthread_mutex_lock(&g_lock);
    g_busy = false;
    pthread_mutex_unlock(&g_lock);
    if (result == 1) return;
    set_failure(result == 2 ? FAIL_NOT_FOUND : result == 3 ? FAIL_UNUSABLE : result == 4 ? FAIL_VERSION : FAIL_COPY);
}

extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeDriverPicked(JNIEnv *env, jclass, jstring name) {
    const char *n = env->GetStringUTFChars(name, NULL);
    pthread_mutex_lock(&g_lock);
    g_driver_msg = n && !strcmp(n, "-") ? tr("The system's driver from the next start on. Restart LAS Recomp to use it.")
                   : n && *n                ? std::string(n) + tr(" installed. Restart LAS Recomp to use it.")
                                            : tr("That file isn't a driver.");
    g_driver_restart = n && *n;
    pthread_mutex_unlock(&g_lock);
    if (n) env->ReleaseStringUTFChars(name, n);
}
#endif

// ------------------------------------------------------------------ folder dialog (SDL calls back on any thread)
static void SDLCALL picked(void *, const char *const *files, int) {
    if (!files || !files[0]) return;
    pthread_mutex_lock(&g_lock);
    g_src = files[0];
    pthread_mutex_unlock(&g_lock);
}

// ------------------------------------------------------------------ the user's own Nintendo fonts (not shipped)
// runtime/hle/pl.c loads fonts/ first, else a close substitute (Hiragino Sans). Import copies recognized files only.
static const char *FONT_STD[] = {"nintendo_udsg-r_std_003.bfttf", "nintendo_udsg-r_std_003.ttf",
                                 "nintendo_udsgr_std_003.ttf", "nintendo_udsgr_std_003.bfttf"};
static const char *FONT_EXT[] = {"nintendo_ext_003.bfttf", "nintendo_ext_003.ttf"};
static std::vector<std::string> g_font_picks;
static std::string g_font_msg;

static bool have_font(const char *const *names, int n) {
    for (int i = 0; i < n; i++)
        if (file_exists(std::string("fonts/") + names[i])) return true;
    return false;
}

static void SDLCALL picked_fonts(void *, const char *const *files, int) {
    if (!files) return;
    pthread_mutex_lock(&g_lock);
    for (int i = 0; files[i]; i++) g_font_picks.push_back(files[i]);
    pthread_mutex_unlock(&g_lock);
}

#ifdef __ANDROID__
// The activity's font picker (LASRecompActivity.pickFonts: SDL's gave content:// addresses that fopen can't read, and
// let only .ttf be chosen): the picked files, copied into its cache under their own names - import_fonts takes them
// and deletes them
extern "C" JNIEXPORT void JNICALL Java_com_lasrecomp_LASRecompActivity_nativeFontsPicked(JNIEnv *env, jclass, jobjectArray paths) {
    jsize n = paths ? env->GetArrayLength(paths) : 0;
    pthread_mutex_lock(&g_lock);
    for (jsize i = 0; i < n; i++) {
        jstring s = (jstring)env->GetObjectArrayElement(paths, i);
        const char *p = s ? env->GetStringUTFChars(s, NULL) : NULL;
        if (p) g_font_picks.push_back(p), env->ReleaseStringUTFChars(s, p);
        if (s) env->DeleteLocalRef(s);
    }
    pthread_mutex_unlock(&g_lock);
}
#endif

static void import_fonts() {
    pthread_mutex_lock(&g_lock);
    std::vector<std::string> picks;
    picks.swap(g_font_picks);
    pthread_mutex_unlock(&g_lock);
    if (picks.empty()) return;
    mkdir("fonts", 0755);
    int ok = 0, skipped = 0;
    for (auto &src : picks) {
        std::string base = src.substr(src.find_last_of('/') + 1), low = base;
        for (auto &c : low) c = (char)tolower(c);
        bool known = false;
        for (auto n : FONT_STD) known |= low == n;
        for (auto n : FONT_EXT) known |= low == n;
        if (!known) { skipped++; continue; }
        FILE *in = fopen(src.c_str(), "rb"), *out = fopen(("fonts/" + low).c_str(), "wb");
        if (in && out) {
            char buf[65536];
            size_t n;
            while ((n = fread(buf, 1, sizeof buf, in)) > 0) fwrite(buf, 1, n, out);
            ok++;
        }
        if (in) fclose(in);
        if (out) fclose(out);
    }
#ifdef __ANDROID__
    for (auto &src : picks)  // (the picker's copies, nativeFontsPicked)
        if (src.find("/font-import/") != std::string::npos) unlink(src.c_str());
#endif
    g_font_msg = std::to_string(ok) + tr(" font file(s) imported") +
                 (skipped ? ", " + std::to_string(skipped) + tr(" not recognized") : "") + tr(". Used from the next game start.");
}

static void remove_fonts() {
    for (auto n : FONT_STD) unlink((std::string("fonts/") + n).c_str());
    for (auto n : FONT_EXT) unlink((std::string("fonts/") + n).c_str());
    g_font_msg = "Imported fonts removed: the substitute font is used.";
}

// ------------------------------------------------------------------ background: a title movie frame
#ifdef __APPLE__
static id<MTLTexture> g_bg;
#define BG_TEXID ((ImTextureID)(__bridge void *)g_bg)
typedef id<MTLDevice> GpuDevice;
#else
static uint64_t g_bg;  // ImGui texture id (Vulkan descriptor set)
#define BG_TEXID ((ImTextureID)g_bg)
typedef void *GpuDevice;
#endif
static int g_bg_w, g_bg_h;

static void load_background(GpuDevice dev) {
#ifdef __ANDROID__
    if (g_bg) return;
    char background[1100];
    if (rt_resource("launcher-background.png", "docs/artwork/android-island.png", background, sizeof background)) {
        SDL_Surface *image = SDL_LoadPNG(background);
        SDL_Surface *rgba = image ? SDL_ConvertSurface(image, SDL_PIXELFORMAT_RGBA32) : NULL;
        if (image) SDL_DestroySurface(image);
        if (rgba) {
            std::vector<uint8_t> pixels((size_t)rgba->w * rgba->h * 4);
            for (int y = 0; y < rgba->h; y++)
                memcpy(pixels.data() + (size_t)y * rgba->w * 4, (uint8_t *)rgba->pixels + (size_t)y * rgba->pitch, (size_t)rgba->w * 4);
            g_bg = vk_imgui_texture_rgba(pixels.data(), rgba->w, rgba->h);
            g_bg_w = rgba->w; g_bg_h = rgba->h;
            SDL_DestroySurface(rgba);
            if (g_bg) return;
        }
    }
#endif
#ifdef LARECOMP_NO_FFMPEG
    (void)dev;  // (no movie decoder yet: the start screen without its background frame)
#else
    std::string path = g_root + "/romfs/region_common/movie/title.webm";
    AVFormatContext *fmt = NULL;
    if (avformat_open_input(&fmt, path.c_str(), NULL, NULL) < 0) return;
    int si = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    if (si >= 0 && avformat_find_stream_info(fmt, NULL) >= 0) {
        AVStream *st = fmt->streams[si];
        const AVCodec *codec = avcodec_find_decoder(st->codecpar->codec_id);
        AVCodecContext *cc = avcodec_alloc_context3(codec);
        avcodec_parameters_to_context(cc, st->codecpar);
        if (codec && avcodec_open2(cc, codec, NULL) == 0) {
            AVPacket *pkt = av_packet_alloc();
            AVFrame *fr = av_frame_alloc();
            int64_t want = (int64_t)(6.0 / av_q2d(st->time_base));  // a few seconds in: the island, not black
            av_seek_frame(fmt, si, want, AVSEEK_FLAG_BACKWARD);
            bool got = false;
            while (!got && av_read_frame(fmt, pkt) >= 0) {
                if (pkt->stream_index == si && avcodec_send_packet(cc, pkt) == 0)
                    while (avcodec_receive_frame(cc, fr) == 0)
                        if (fr->best_effort_timestamp >= want) { got = true; break; }
                av_packet_unref(pkt);
            }
            if (got) {
                int w = fr->width, h = fr->height;
                std::vector<uint8_t> rgba((size_t)w * h * 4);
                SwsContext *sws = sws_getContext(w, h, (AVPixelFormat)fr->format, w, h, AV_PIX_FMT_RGBA, SWS_BILINEAR, NULL, NULL, NULL);
                uint8_t *dst[1] = {rgba.data()};
                int dst_ls[1] = {w * 4};
                sws_scale(sws, fr->data, fr->linesize, 0, h, dst, dst_ls);
                sws_freeContext(sws);
#ifdef __APPLE__
                MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                              width:w height:h mipmapped:NO];
                g_bg = [dev newTextureWithDescriptor:td];
                [g_bg replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:rgba.data() bytesPerRow:w * 4];
#else
                (void)dev;
                g_bg = vk_imgui_texture_rgba(rgba.data(), w, h);
#endif
                g_bg_w = w, g_bg_h = h;
            }
            av_frame_free(&fr);
            av_packet_free(&pkt);
        }
        avcodec_free_context(&cc);
    }
    avformat_close_input(&fmt);
#endif
}

// ------------------------------------------------------------------ seeds
static std::vector<std::string> list_seeds() {
    std::vector<std::string> out;
#ifdef __ANDROID__
    return out;  // (no randomizer on Android: its seed generator is a desktop program)
#endif
    if (DIR *d = opendir("rando")) {
        while (struct dirent *e = readdir(d)) {
            if (e->d_name[0] == '.') continue;
            std::string dir = std::string("rando/") + e->d_name;
            if (file_exists(dir + "/settings.json") && file_exists(dir + "/romfs")) out.push_back(e->d_name);
        }
        closedir(d);
    }
    std::sort(out.begin(), out.end());
    return out;
}

// ------------------------------------------------------------------ screen
static ImFont *g_font_title, *g_font_menu, *g_font_small;
enum Page { MAIN, SETTINGS, SETUP };  // SETTINGS: the in-game menu's tabs (runtime/ui/menu.mm)
static int g_refocus = MAIN;  // back on the main page: select the item of the page we came from (controllers)

// A big menu line: gold + a marker when focused / hovered (keyboard, gamepad or mouse), grey when disabled
static bool g_menu_small;  // sub pages: buttons in the small font
void menu_tabs_draw(float scale, ImFont *font, ImFont *font_big, bool in_game, void (*prelaunch)(float));  // menu.mm
void menu_tabs_focus(bool first_tab);
extern int g_tab_request_ext;
extern "C" void menu_apply_window_requests(void *sdl_window);
extern "C" int g_start_screen;  // runtime/hle/warp.c: the start screen is up (no game loaded: don't read its memory)
// The Randomizer tab's Play / Play Now on the start screen (rando_tab.mm): start the game with that seed
static std::string g_play_seed;
static bool g_play_seed_req, g_play_pending;
extern "C" void launcher_play_seed(const char *seed) {
    g_play_seed = seed ? seed : "";
    g_play_seed_req = true;
}
static float g_menu_gap = 0.35f;  // space under each item, in line heights

// The first PLAY ever (settings.menu_tip_seen): a note on opening the LAS Recomp menu in game (it isn't obvious),
// OK starts the game. Returns true once OK is pressed.
static bool g_tip_test;  // (LARECOMP_LAUNCHER_SHOT=<frame>:tip)
// First PLAY ever, before the menu note: authentic 16:9 or the unlocked (fill the window) aspect ratio.
static bool aspect_prompt(float s) {
    bool done = false;
    ImVec2 ds = ImGui::GetIO().DisplaySize;
    ImGui::SetNextWindowPos(ImVec2(ds.x * 0.5f, ds.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(fminf(ds.x * 0.8f, 760 * s), 0));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(36 * s, 28 * s));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 16 * s);
    ImGui::PushStyleColor(ImGuiCol_PopupBg, ImVec4(0.03f, 0.04f, 0.05f, 0.94f));
    bool open = ImGui::BeginPopupModal("##aspect", NULL, ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize |
                                       ImGuiWindowFlags_NoMove | ImGuiWindowFlags_AlwaysAutoResize);
    ImGui::PopStyleColor();
    ImGui::PopStyleVar(2);
    if (open) {
        ImGui::SetWindowFontScale(1.25f);
        ImGui::PushTextWrapPos(0);
        ImGui::TextUnformatted(tr("How would you like to play?"));
        ImGui::Spacing();
        ImGui::TextDisabled("%s", tr("You can change this any time in Settings."));
        ImGui::PopTextWrapPos();
        ImGui::Dummy(ImVec2(0, 14 * s));
        float bw = 300 * s, gap = 20 * s;
        ImGui::SetCursorPosX((ImGui::GetWindowWidth() - 2 * bw - gap) * 0.5f);
        int pick = -1;
        ImGui::SetItemDefaultFocus();
        if (ImGui::Button(tr("Authentic 16:9"), ImVec2(bw, 44 * s))) pick = ASPECT_ORIGINAL;
        ImGui::SameLine(0, gap);
        if (ImGui::Button(tr("Unlocked (fill the screen)"), ImVec2(bw, 44 * s))) pick = ASPECT_UNLOCKED;
        if (pick >= 0) {
            g_settings.aspect = pick;
            g_settings.aspect_asked = true;
            settings_save();
            ImGui::CloseCurrentPopup();
            done = true;
        }
        ImGui::EndPopup();
    }
    return done;
}

static bool menu_tip(float s) {
    bool go = false;
    ImVec2 ds = ImGui::GetIO().DisplaySize;
    ImGui::SetNextWindowPos(ImVec2(ds.x * 0.5f, ds.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(fminf(ds.x * 0.8f, 760 * s), 0));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(36 * s, 28 * s));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 16 * s);
    ImGui::PushStyleColor(ImGuiCol_PopupBg, ImVec4(0.03f, 0.04f, 0.05f, 0.94f));
    bool open = ImGui::BeginPopupModal("##menutip", NULL, ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize |
                                       ImGuiWindowFlags_NoMove | ImGuiWindowFlags_AlwaysAutoResize);
    ImGui::PopStyleColor();
    ImGui::PopStyleVar(2);
    if (open) {
        ImGui::SetWindowFontScale(1.25f);
        // the controller's home button first (what players reach for: the PS button on a DualSense), the combo second
        static const char *const home[] = {"Home button", "Xbox button", "PlayStation button"};  // (bind_label_family)
        static const char *const pad[] = {"Minus + Plus", "View + Menu", "Create + Options"};
        ImGui::PushTextWrapPos(0);
#ifdef __ANDROID__
        ImGui::TextUnformatted(tr("LAS Recomp has its own menu for settings, cosmetics and more."));
#else
        ImGui::TextUnformatted("LAS Recomp has its own menu for settings, the randomizer, cosmetics and more.");
#endif
        ImGui::Spacing();
        int fam = bind_label_family() % 3;
#ifdef __ANDROID__
        ImGui::Text(tr("Open it in game with the menu button on the screen or the back button, or on a controller with the "
                       "%s (or %s together)."), tr(home[fam]), pad[fam]);
#else
        ImGui::Text("Open it in game with F1 or Esc, or on a controller with the %s (or %s together).", home[fam], pad[fam]);
#endif
        ImGui::PopTextWrapPos();
        ImGui::Dummy(ImVec2(0, 14 * s));
        ImGui::SetCursorPosX((ImGui::GetWindowWidth() - 180 * s) * 0.5f);
        ImGui::SetItemDefaultFocus();
        if (ImGui::Button(tr("OK"), ImVec2(180 * s, 44 * s)) || ImGui::IsKeyPressed(ImGuiKey_Enter) ||
            ImGui::IsKeyPressed(ImGuiKey_GamepadFaceDown)) {
            g_settings.menu_tip_seen = true;
            settings_save();
            ImGui::CloseCurrentPopup();
            go = true;
        }
        ImGui::EndPopup();
    }
    return go;
}

// Start-screen text: a soft drop shadow, then the text with a top-to-bottom colour gradient (top == bottom: flat)
static void text_fx(ImDrawList *dl, ImFont *font, float size, ImVec2 p, ImU32 top, ImU32 bottom, const char *t,
                    float shadow) {
    if (shadow > 0)
        for (float d : {shadow, shadow * 0.5f}) dl->AddText(font, size, ImVec2(p.x + d, p.y + d), IM_COL32(4, 8, 30, 110), t);
    int v0 = dl->VtxBuffer.Size;
    dl->AddText(font, size, p, top, t);
    if (top == bottom) return;
    float y0 = p.y + size * 0.2f, y1 = p.y + size * 0.85f;
    for (int i = v0; i < dl->VtxBuffer.Size; i++) {
        float f = (dl->VtxBuffer[i].pos.y - y0) / (y1 - y0);
        f = f < 0 ? 0 : f > 1 ? 1 : f;
        ImVec4 a = ImGui::ColorConvertU32ToFloat4(top), b = ImGui::ColorConvertU32ToFloat4(bottom);
        dl->VtxBuffer[i].col = ImGui::ColorConvertFloat4ToU32(ImVec4(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f,
                                                                     a.z + (b.z - a.z) * f, a.w + (b.w - a.w) * f));
    }
}

// A four-point sparkle (PLAY's twinkle): k = 0..1 grows and fades it
static void sparkle(ImDrawList *dl, ImVec2 c, float r, float k, float spin) {
    if (k <= 0) return;
    ImVec2 pts[8];
    for (int i = 0; i < 8; i++) {
        float a = spin + i * 3.14159265f / 4, rr = (i & 1 ? r * 0.22f : r) * k;
        pts[i] = ImVec2(c.x + cosf(a) * rr, c.y + sinf(a) * rr);
    }
    dl->AddCircleFilled(c, r * 0.55f * k, IM_COL32(255, 230, 150, (int)(60 * k)));  // soft glow
    dl->AddConvexPolyFilled(pts, 8, IM_COL32(255, 248, 215, (int)(235 * k)));
}

#ifdef __ANDROID__
// The home screen's sizes (docs/ui/IMPLEMENTATION-SPEC.md), from a 520-high landscape reference: R is one of its pixels
struct HomeCard { float R, w, h, gap, pad, title, desc; };
static int g_home_cards = 3;  // (4 with Set up game files: this frame's)
static HomeCard home_card(void) {
    ImVec2 ds = ImGui::GetIO().DisplaySize;
    HomeCard c;
    c.R = ds.y / 520.0f;
    c.w = fminf(420 * c.R, ds.x * 0.5f - 28 * c.R);  // (the card, from its left edge)
    c.h = 76 * c.R, c.gap = 9 * c.R, c.pad = 16 * c.R;  // (pad: the card's edge to its text)
    if (g_home_cards > 3) c.h = 72 * c.R, c.gap = 8 * c.R;  // (four: the spec's smallest, see home_cards_top)
    c.title = 24 * c.R, c.desc = 15 * c.R;
    return c;
}
// The footer's height (two lines of the small font, and a margin under them): the cards stay above it
static float home_footer_h(const HomeCard &c) {
    return 2 * (g_font_small->FontSize * ImGui::GetIO().FontGlobalScale + ImGui::GetStyle().ItemSpacing.y) + 14 * c.R;
}
// Where the cards start: 185 as the sketch, higher when they don't fit above the footer there (four of them: Set up
// game files; the rule over them left out then), so all four show without scrolling, as Quit and Play must
static float home_cards_bottom(const HomeCard &c) {  // (four: closer to the footer)
    return ImGui::GetIO().DisplaySize.y - home_footer_h(c) - (g_home_cards > 3 ? 2 : 10) * c.R;
}
static float home_cards_top(const HomeCard &c) {
    float bottom = home_cards_bottom(c);
    float need = g_home_cards * (c.h + c.gap);  // (the column's content: a gap after the last card too)
    return fmaxf(132 * c.R, fminf(185 * c.R, bottom - need));
}
static float home_card_text_y(const HomeCard &c) { return (c.h - c.title - 2 * c.R - c.desc) * 0.5f - 2 * c.R; }
// x of the label's [b, e) from where the label starts (the version arrows' touch areas)
static float home_card_text(const char *b, const char *e) {
    return g_font_small->CalcTextSizeA(home_card().title, FLT_MAX, 0, b, e).x;
}
#endif

// split .. split_end: that part of the label in its own colour (PLAY's choice: Vanilla in vanilla cream)
static bool menu_item(const char *label, bool enabled, bool *hovered = NULL, const char *split = NULL, ImU32 col2 = 0,
                      const char *split_end = NULL) {
    if (!split) label = tr(label);
#ifdef __ANDROID__
    {
    // The home screen's action cards (docs/ui/IMPLEMENTATION-SPEC.md): the whole card is the touch target. The label
    // starts at the cursor (the version arrows' touch areas are measured from there: home_card_text).
    HomeCard hc = home_card();
    float s = hc.R * 520.0f / 720.0f;
    ImGui::PushFont(g_font_small);
    ImVec2 at = ImGui::GetCursorScreenPos();
    float w = hc.w - hc.pad, h = hc.h;
    ImGui::PushID(label, split ? split : label + strlen(label));
    ImGui::BeginDisabled(!enabled);
    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
    ImGui::SetCursorScreenPos(ImVec2(at.x - hc.pad, at.y));  // (the whole card)
    bool clicked = ImGui::InvisibleButton("##home", ImVec2(w + hc.pad, h), ImGuiButtonFlags_EnableNav);
    ImGui::PopStyleColor();
    bool hot = ImGui::IsItemHovered() || ImGui::IsItemFocused();
    ImGui::EndDisabled();
    ImGui::PopID();
    if (hovered) *hovered = hot;
    bool primary = split || !strcmp(label, tr("PLAY"));
    const char *desc = primary ? tr("Start the game") :
                       !strcmp(label, tr("SETTINGS")) ? tr("Picture, audio, controls and files") :
                       !strcmp(label, tr("SET UP GAME FILES")) ? tr("Select and prepare your game files") : tr("Close the app");
    ImDrawList *dl = ImGui::GetWindowDrawList();
    ImVec2 a(at.x - hc.pad, at.y), b(at.x + w, at.y + h);
    ImU32 fill = primary ? IM_COL32(238, 215, 153, enabled ? 246 : 110) :
                    hot ? IM_COL32(36, 83, 65, 246) : IM_COL32(12, 48, 40, 222);
    ImU32 border = hot ? IM_COL32(255, 232, 173, 235) : IM_COL32(214, 194, 135, primary ? 185 : 90);
    dl->AddRectFilled(a, b, fill, 11 * s);
    dl->AddRect(a, b, border, 11 * s, 0, fmaxf(1, s));
    if (hot) dl->AddRect(a, b, IM_COL32(255, 248, 207, 180), 11 * s, 0, 2 * s);
    ImU32 fg = primary ? IM_COL32(35, 54, 42, enabled ? 255 : 150) : IM_COL32(248, 243, 221, enabled ? 255 : 130);
    ImU32 sub = primary ? IM_COL32(69, 85, 61, enabled ? 255 : 130) : IM_COL32(179, 208, 178, enabled ? 255 : 120);
    float ty = at.y + home_card_text_y(hc);
    dl->AddText(g_font_small, hc.title, ImVec2(at.x, ty), fg, label);
    dl->PushClipRect(a, ImVec2(b.x - 44 * hc.R, b.y), true);  // (the description stays clear of the arrow)
    dl->AddText(g_font_small, hc.desc, ImVec2(at.x, ty + hc.title + 2 * hc.R), sub, desc);
    dl->PopClipRect();
    float ax = b.x - 22 * hc.R, ay = (a.y + b.y) * 0.5f;
    dl->AddLine(ImVec2(ax - 10 * s, ay), ImVec2(ax + 3 * s, ay), fg, 2 * s);
    dl->AddLine(ImVec2(ax - 3 * s, ay - 6 * s), ImVec2(ax + 3 * s, ay), fg, 2 * s);
    dl->AddLine(ImVec2(ax - 3 * s, ay + 6 * s), ImVec2(ax + 3 * s, ay), fg, 2 * s);
    (void)s;
    ImGui::PopFont();
    ImGui::SetCursorPosY(ImGui::GetCursorPosY() - ImGui::GetStyle().ItemSpacing.y + hc.gap);  // (the cards' gap)
    return clicked;
    }
#endif
    ImGui::PushFont(g_menu_small ? g_font_small : g_font_menu);
    ImGui::BeginDisabled(!enabled);
    ImVec2 at = ImGui::GetCursorScreenPos();
    // (the ID from the label's fixed part: PLAY's changes with the seed shown, and a new ID loses the selection)
    ImGui::PushID(label, split ? split : label + strlen(label));
    ImVec2 sz = ImGui::CalcTextSize(label);
    // (EnableNav: otherwise an InvisibleButton can't be reached with the d-pad / arrow keys - ImGui 1.91)
    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));  // (the hover band shows the selection, no box)
    bool clicked = ImGui::InvisibleButton("##b", ImVec2(sz.x + 40, sz.y + 6), ImGuiButtonFlags_EnableNav);
    ImGui::PopStyleColor();
    bool hot = ImGui::IsItemFocused() || ImGui::IsItemHovered();
    ImGui::PopID();
    if (hovered) *hovered = hot;
    ImU32 col = !enabled ? IM_COL32(170, 175, 200, 140) : hot ? IM_COL32(255, 214, 64, 255) : IM_COL32(250, 250, 255, 255);
    ImDrawList *dl = ImGui::GetWindowDrawList();
    if (hot && enabled) {  // a shadow band behind the item (like the version corner's), feathered, with a warm glow
        float x0 = ImGui::GetWindowPos().x, x1 = at.x + sz.x * 0.75f, x2 = at.x + sz.x + sz.y * 3.5f;
        float f = sz.y * 0.22f, y0 = at.y - f * 0.4f, y1 = y0 + f, y3 = at.y + sz.y + f * 0.2f, y2 = y3 - f;
        ImU32 c = IM_COL32(6, 10, 34, 150), g = IM_COL32(255, 190, 80, 34), n = IM_COL32(6, 10, 34, 0), ng = IM_COL32(255, 190, 80, 0);
        for (int pass = 0; pass < 2; pass++) {  // dark band, then the glow over it
            ImU32 a = pass ? g : c, z = pass ? ng : n;
            dl->AddRectFilledMultiColor(ImVec2(x0, y1), ImVec2(x1, y2), a, a, a, a);
            dl->AddRectFilledMultiColor(ImVec2(x1, y1), ImVec2(x2, y2), a, z, z, a);
            dl->AddRectFilledMultiColor(ImVec2(x0, y0), ImVec2(x1, y1), z, z, a, a);  // (feathered top / bottom)
            dl->AddRectFilledMultiColor(ImVec2(x1, y0), ImVec2(x2, y1), z, z, z, a);
            dl->AddRectFilledMultiColor(ImVec2(x0, y2), ImVec2(x1, y3), a, a, z, z);
            dl->AddRectFilledMultiColor(ImVec2(x1, y2), ImVec2(x2, y3), a, z, z, z);
        }
    }
    ImU32 col_b = hot && enabled ? IM_COL32(255, 160, 50, 255) : col;
    if (split && enabled) {
        std::string head(label, split - label);
        text_fx(dl, ImGui::GetFont(), ImGui::GetFontSize(), at, col, col_b, head.c_str(), sz.y * 0.05f);
        std::string mid = split_end ? std::string(split, split_end - split) : std::string(split);
        ImVec2 p2(at.x + ImGui::CalcTextSize(label, split).x, at.y);
        text_fx(dl, ImGui::GetFont(), ImGui::GetFontSize(), p2, col2, col2, mid.c_str(), sz.y * 0.05f);
        if (split_end)
            text_fx(dl, ImGui::GetFont(), ImGui::GetFontSize(), ImVec2(at.x + ImGui::CalcTextSize(label, split_end).x, at.y),
                    col, col, split_end, sz.y * 0.05f);
    } else
        text_fx(dl, ImGui::GetFont(), ImGui::GetFontSize(), at, col, col_b, label, enabled ? sz.y * 0.05f : 0);
    if (g_menu_gap >= 0) ImGui::Dummy(ImVec2(0, sz.y * g_menu_gap));  // line spacing
    else ImGui::SetCursorPosY(ImGui::GetCursorPosY() + sz.y * g_menu_gap);  // (tighter than the font's line height)
    ImGui::EndDisabled();
    ImGui::PopFont();
    return clicked;
}

// Controllers, as in the in-game menu (runtime/ui/menu.mm): read straight from SDL, Nintendo layout - the right face
// button (A) confirms, the bottom one (B) goes back; d-pad / left stick move. (ImGui's own SDL gamepad handling is
// switched off: it used the Xbox layout and, per the user, didn't work on the start screen.)
static ImGuiKey launcher_pad_key(Uint8 b) {
    switch (b) {
    case SDL_GAMEPAD_BUTTON_EAST: return ImGuiKey_GamepadFaceDown;   // A: activate
    case SDL_GAMEPAD_BUTTON_SOUTH: return ImGuiKey_GamepadFaceRight; // B: back
    case SDL_GAMEPAD_BUTTON_NORTH: return ImGuiKey_GamepadFaceUp;
    case SDL_GAMEPAD_BUTTON_WEST: return ImGuiKey_GamepadFaceLeft;
    case SDL_GAMEPAD_BUTTON_DPAD_UP: return ImGuiKey_GamepadDpadUp;
    case SDL_GAMEPAD_BUTTON_DPAD_DOWN: return ImGuiKey_GamepadDpadDown;
    case SDL_GAMEPAD_BUTTON_DPAD_LEFT: return ImGuiKey_GamepadDpadLeft;
    case SDL_GAMEPAD_BUTTON_DPAD_RIGHT: return ImGuiKey_GamepadDpadRight;
    case SDL_GAMEPAD_BUTTON_LEFT_SHOULDER: return ImGuiKey_GamepadL1;
    case SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER: return ImGuiKey_GamepadR1;
    case SDL_GAMEPAD_BUTTON_START: return ImGuiKey_GamepadStart;
    case SDL_GAMEPAD_BUTTON_BACK: return ImGuiKey_GamepadBack;
    default: return ImGuiKey_None;
    }
}

static void launcher_pad_open_all(void) {
    int n = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&n);
    for (int i = 0; ids && i < n; i++) SDL_OpenGamepad(ids[i]);
    SDL_free(ids);
}

// true when the event was a controller event (handled here)
static bool launcher_pad_event(const SDL_Event &e) {
    ImGuiIO &io = ImGui::GetIO();
    switch (e.type) {
    case SDL_EVENT_GAMEPAD_ADDED:
        SDL_OpenGamepad(e.gdevice.which);
        io.BackendFlags |= ImGuiBackendFlags_HasGamepad;
        return true;
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN: case SDL_EVENT_GAMEPAD_BUTTON_UP: {
        ImGuiKey k = launcher_pad_key(e.gbutton.button);
#ifdef __ANDROID__
        // ImGui ignores A while its nav cursor is hidden, as it starts out (PLAY focused at launch): A did nothing until
        // the d-pad had moved the selection. A controller press shows it, so this very press acts
        if (k != ImGuiKey_None && e.type == SDL_EVENT_GAMEPAD_BUTTON_DOWN) ImGui::SetNavCursorVisible(true);
#endif
        if (k != ImGuiKey_None) io.AddKeyEvent(k, e.type == SDL_EVENT_GAMEPAD_BUTTON_DOWN);
        return true;
    }
    case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
        float v = e.gaxis.value / 32767.0f;
        // the left stick also works as the d-pad (ImGui moves between items with the d-pad only; the stick scrolls):
        // pressed past half way, released under 0.3
        if (e.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTX || e.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTY) {
            static bool held[4];  // left, right, up, down
            bool x = e.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTX;
            int neg = x ? 0 : 2, pos = neg + 1;
            const ImGuiKey keys[4] = {ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight, ImGuiKey_GamepadDpadUp,
                                      ImGuiKey_GamepadDpadDown};
            for (int i : {neg, pos}) {
                float m = i == neg ? -v : v;
                bool now = held[i] ? m > 0.3f : m > 0.5f;
                if (now != held[i]) { held[i] = now; io.AddKeyEvent(keys[i], now); }
            }
        }
        if (e.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTX) {
            io.AddKeyAnalogEvent(ImGuiKey_GamepadLStickLeft, v < -0.3f, v < -0.3f ? -v : 0);
            io.AddKeyAnalogEvent(ImGuiKey_GamepadLStickRight, v > 0.3f, v > 0.3f ? v : 0);
        } else if (e.gaxis.axis == SDL_GAMEPAD_AXIS_LEFTY) {
            io.AddKeyAnalogEvent(ImGuiKey_GamepadLStickUp, v < -0.3f, v < -0.3f ? -v : 0);
            io.AddKeyAnalogEvent(ImGuiKey_GamepadLStickDown, v > 0.3f, v > 0.3f ? v : 0);
        }
        return true;
    }
    default: return false;
    }
}

// Returns when PLAY is chosen (seed stored in g_settings.rando_seed); QUIT exits.
// Settings' first tab, on the start screen only: the extracted game files (size, delete) and the user's own Switch
// fonts (import / back to the substitute)
// Open a folder in Finder / Explorer (relative paths are in the data root, the working directory)
static void reveal_folder(const std::string &dir) {
    std::string path = dir;
    bool abs = !path.empty() && (path[0] == '/' || path[0] == '\\' || (path.size() > 1 && path[1] == ':'));
    if (!abs) path = std::string(rt_data_root()) + "/" + path;
    std::string url = "file://";
    if (path[0] != '/') url += "/";  // (Windows: file:///C:/...)
    for (char ch : path) {
        if (ch == '\\') ch = '/';
        if (ch == ' ') url += "%20";
        else if (ch == '%') url += "%25";
        else if (ch == '#') url += "%23";
        else url += ch;
    }
    SDL_OpenURL(url.c_str());
}

static SDL_Window *g_launcher_win;
static bool g_files_deleted;  // set here: the start screen goes back to setting the game files up
static void prelaunch_tab(float sc) {
    const ImVec4 gold = settings_title_color();
#ifdef __ANDROID__
    // each section one card under its label, as the option pages (docs/ui/IMPLEMENTATION-SPEC.md); the sections' own
    // stacks (wrap, disabled) open and close inside them
    int card = 0;
    auto heading = [&](const char *t) {
        (void)gold;
        if (card) opt_card_end();
        opt_section(t);
        char id[16];
        snprintf(id, sizeof id, "##sect%d", ++card);
        opt_card_begin(id);
    };
#else
    auto heading = [&](const char *t) {
        ImGui::PushFont(g_font_menu);
        ImGui::TextColored(gold, "%s", tr(t));
        ImGui::PopFont();
        ImGui::Separator();
        ImGui::Spacing();
    };
#endif
#ifdef __ANDROID__
    // the cards scroll under the page's name, as the option pages (option_rows.mm opt_begin)
    ImGui::BeginChild("##rows", ImGui::GetContentRegionAvail(), ImGuiChildFlags_None, ImGuiWindowFlags_NavFlattened);
    ui_touch_scroll();
    // A on this page's category (opt_focus_first): the controller's cursor on its first button, the page from its top
    const bool take_focus = opt_take_focus_request();
    if (take_focus) ImGui::SetScrollY(0);
    heading("Saves - Eden / Yuzu / Ryujinx");
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("Import the folder containing savedata0.bin, or a ZIP of that folder. "
                                 "Export a ZIP to transfer your saves back to an emulator. Imports replace all save slots and keep a backup."));
    ImGui::TextDisabled(tr("Save set: %s"), g_settings.rando_seed[0] ? g_settings.rando_seed : tr("Base game"));
    ImGui::BeginDisabled(g_save_busy.load());
#ifdef __ANDROID__
    if (take_focus) ImGui::SetKeyboardFocusHere();
#endif
    if (ImGui::Button(tr("Import save folder"))) transfer_saves(0);
    ImGui::SameLine();
    if (ImGui::Button(tr("Import save ZIP"))) transfer_saves(1);
    if (ImGui::Button(tr("Export saves"))) transfer_saves(2);
    if (file_exists(save_transfer_path() + ".previous")) {
        ImGui::SameLine();
        if (ImGui::Button(tr("Export previous saves"))) transfer_saves(3);
    }
    ImGui::EndDisabled();
    pthread_mutex_lock(&g_lock);
    std::string save_msg = g_save_msg;
    pthread_mutex_unlock(&g_lock);
    if (!save_msg.empty()) ImGui::TextWrapped("%s", tr(save_msg.c_str()));
    ImGui::PopTextWrapPos();
    ImGui::Spacing();
    ImGui::Spacing();
    heading("Vulkan driver");
    {
        const char *d = getenv("LARECOMP_VK_DRIVER");
        const char *base = d && *d ? strrchr(d, '/') : NULL;
        ImGui::Text(tr("In use: %s"), d && *d ? (base ? base + 1 : d) : tr("the system's driver"));
        ImGui::PushTextWrapPos(0);
        ImGui::TextDisabled("%s", tr("The game runs on the system's driver, lighting included. On Adreno GPUs, Mesa's Turnip "
                                     "driver runs it at 60 fps: choose a Turnip driver package (.zip, as for adrenotools)."));
        ImGui::PopTextWrapPos();
        if (ImGui::Button(tr("Choose driver"))) android_call("pickDriver");
        if (d && *d) {  // (a custom driver in use: back to the system's)
            ImGui::SameLine();
            if (ImGui::Button(tr("Use the system driver"))) android_call("useSystemDriver");
        }
        pthread_mutex_lock(&g_lock);
        std::string msg = g_driver_msg;
        bool restart = g_driver_restart;
        pthread_mutex_unlock(&g_lock);
        if (!msg.empty()) {
            ImGui::Text("%s", msg.c_str());
            if (restart) {
                ImGui::SameLine();
                if (ImGui::Button(tr("Restart now"))) android_call("restartApp");
            }
        }
    }
    ImGui::Spacing();
    ImGui::Spacing();
    heading("Driver compatibility");
    {   // (runtime/settings.h gpu_heap / turnip_lrz / log_file: for GPUs where a Turnip path draws wrong)
        bool changed = false;
        const bool a8 = vk_adreno_8xx(vk_gpu_name());  // (Automatic: the heap on for Adreno 8xx only, LRZ for 7xx too)
        const bool lrz_auto = vk_lrz_auto(vk_gpu_name());
        auto tri = [&](const char *id, int *v, bool auto_on) {  // Automatic / On / Off: -1 / 1 / 0
            bool ch = false;
            ImGui::PushID(id);
            ch |= ImGui::RadioButton(tr(auto_on ? "Automatic (on for this GPU)" : "Automatic (off for this GPU)"), v, -1);
            ImGui::SameLine();
            ch |= ImGui::RadioButton(tr("On"), v, 1);
            ImGui::SameLine();
            ch |= ImGui::RadioButton(tr("Off"), v, 0);
            ImGui::PopID();
            return ch;
        };
        ImGui::PushTextWrapPos(0);
        ImGui::TextDisabled("%s", tr("For GPUs where the game draws wrong with Turnip (missing text, odd colors). Automatic "
                                     "suits most phones: the fastest paths on Adreno 8xx GPUs, the safer ones on the "
                                     "others."));
        ImGui::Text(tr("This GPU: %s"), vk_gpu_name());
        ImGui::Spacing();
        ImGui::Text("%s", tr("Game memory on the GPU (Turnip)"));
        changed |= tri("heap", &g_settings.gpu_heap, a8);
        ImGui::TextDisabled("%s", tr("On: the game's memory is mapped straight into the GPU's, the fastest way. Off: what each "
                                     "frame uses is copied instead, which costs CPU time but draws right where the fast way "
                                     "doesn't. Automatic: on for Adreno 8xx GPUs, off for the others. Applies when the game "
                                     "starts."));
        ImGui::Spacing();
        ImGui::Text("%s", tr("Turnip low-resolution Z (LRZ)"));
        changed |= tri("lrz", &g_settings.turnip_lrz, lrz_auto);
        ImGui::TextDisabled("%s", tr("Turnip's early depth test, a little faster. Off can fix missing or broken drawing on "
                                     "some Adreno GPUs. Automatic: on for Adreno 7xx and 8xx GPUs, off for the others. "
                                     "Applies when LAS Recomp restarts."));
        bool lrz_now = g_settings.turnip_lrz < 0 ? lrz_auto : g_settings.turnip_lrz != 0;
        if (lrz_now != vk_lrz_at_start()) {  // (Turnip reads it once, when the app starts)
            ImGui::Text("%s", tr("Restart LAS Recomp to apply it."));
            ImGui::SameLine();
            ImGui::PushID("lrz");  // (the driver's own Restart now may be showing too)
            if (ImGui::Button(tr("Restart now"))) {
                settings_save();
                android_call("restartApp");
            }
            ImGui::PopID();
        }
        ImGui::Spacing();
        ImGui::Text("%s", tr("Wait for the screen (FIFO)"));  // (vulkan/device.c present_mode)
        changed |= tri("fifo", &g_settings.present_fifo, vk_adreno_7xx(vk_gpu_name()));
        ImGui::TextDisabled("%s", tr("On: each finished frame waits for the screen to show it. Off: a newer frame replaces "
                                     "one still waiting, a little smoother. Turn it on if the picture freezes for seconds "
                                     "while the sound and the game go on. Automatic: on for Adreno 7xx GPUs, off for the "
                                     "others. Applies when the game starts."));
        ImGui::Spacing();
        ImGui::Text("%s", tr("Driver variables"));
        ImGui::SetNextItemWidth(-1);
        if (ui_input_text("##driverenv", g_settings.driver_env, sizeof g_settings.driver_env, 0, "TU_DEBUG=... FD_DEV_FEATURES=...",
                          tr("Driver variables")))
            changed = true;
        ImGui::TextDisabled("%s", tr("The driver's own switches, NAME=value separated by spaces (for example Turnip's "
                                     "TU_DEBUG or FD_DEV_FEATURES), for a driver bug a known switch works around. Leave it "
                                     "empty if you don't know one. Applies when LAS Recomp restarts."));
        if (strcmp(g_settings.driver_env, vk_driver_env_at_start())) {  // (set before the driver loads, at the app's start)
            ImGui::Text("%s", tr("Restart LAS Recomp to apply it."));
            ImGui::SameLine();
            ImGui::PushID("drvenv");
            if (ImGui::Button(tr("Restart now"))) {
                settings_save();
                android_call("restartApp");
            }
            ImGui::PopID();
        }
        if (!g_log_folder_read) {
            g_log_folder_read = true;
            log_folder_read();
        }
        pthread_mutex_lock(&g_lock);
        std::string folder = g_log_folder;
        pthread_mutex_unlock(&g_lock);
        ImGui::Spacing();
        if (ImGui::Checkbox(tr("Save a log file"), &g_settings.log_file)) {
            changed = true;
            if (g_settings.log_file && folder.empty()) android_call("pickLogFolder");  // (then nativeLogFolderPicked)
            else android_log_file(g_settings.log_file);
        }
        ImGui::TextDisabled("%s", tr("Writes what the app reports (GPU, driver, errors) to lasrecomp-log.txt in a folder you "
                                     "choose (create one, e.g. Download/LASRecomp), to open on the phone and send with a "
                                     "bug report. Turn it on and play until the problem shows; after a crash, the run "
                                     "before is kept as lasrecomp-log-previous.txt."));
        if (folder.empty()) ImGui::TextDisabled("%s", tr("No folder chosen: the log stays in the app's own folder, which "
                                                         "Android only lets a computer (adb) read."));
        else ImGui::Text(tr("Log folder: %s"), folder.c_str());
        ImGui::PushID("logdir");
        if (ImGui::Button(tr(folder.empty() ? "Choose folder" : "Change folder"))) android_call("pickLogFolder");
        ImGui::PopID();
        ImGui::PopTextWrapPos();
        if (changed) settings_save();
    }
    ImGui::Spacing();
    ImGui::Spacing();
#endif
    heading("Game files");
    static double gb = -1;
    if (gb < 0) gb = rt_game_files_size(g_root.c_str()) / 1e9;
#ifdef __ANDROID__
    // (no file manager to show the folder in)
#elif defined(_WIN32)
    if (ImGui::Button("Show in Explorer")) reveal_folder(g_root);
#elif defined(__linux__)
    if (ImGui::Button("Open folder")) reveal_folder(g_root);
#else
    if (ImGui::Button("Show in Finder")) reveal_folder(g_root);
#endif
#ifndef __ANDROID__
    ImGui::SameLine();
#endif
    static bool shot_del = getenv("LARECOMP_LAUNCHER_SHOT") && strstr(getenv("LARECOMP_LAUNCHER_SHOT"), ":askdelete");
#ifdef __ANDROID__
    bool keep_base = base_kept();
#else
    bool keep_base = false;
#endif
    ImGui::BeginDisabled(keep_base);
    if (ImGui::Button(tr("Delete game files")) || shot_del) ImGui::OpenPopup("##delfiles"), shot_del = false;  // (test: :askdelete)
    ImGui::EndDisabled();
    if (keep_base) {
        ImGui::SameLine();
        ImGui::TextDisabled("%s", tr("The base release (1.0.0) stays while other versions are installed."));
    }
    if (ImGui::BeginPopupModal("##delfiles", NULL, ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoTitleBar)) {
        ImGui::PushFont(g_font_menu);
        ImGui::TextColored(settings_warning_color(), "%s", tr("Are you sure?"));
        ImGui::PopFont();
        ImGui::Text(tr("This deletes LAS Recomp's copy of the game files (%.1f GB)."), gb);
        ImGui::TextDisabled("%s", tr("Saves, seeds and settings are kept. Your own game files aren't touched."));
        if (rt_dev_mode()) {  // (a source checkout: the files are the project's own extracted/)
            bool abs = !g_root.empty() && (g_root[0] == '/' || (g_root.size() > 1 && g_root[1] == ':'));
            std::string where = abs ? g_root : std::string(rt_data_root()) + "/" + g_root;
            ImGui::TextColored(settings_warning_color(), "Dev checkout: this is %s", where.c_str());
        }
        ImGui::Spacing();
        if (ImGui::Button(tr("Delete"), ImVec2(220 * sc, 0))) {
            bool ok = rt_remove_game_files(g_root.c_str());  // (runtime/paths.c: only what the extraction made)
            set_job(ok ? "Game files deleted." : "Could not delete the game files (not in LAS Recomp's data folder?).", !ok);
            g_files_deleted = true, gb = -1;
#ifdef __ANDROID__
            if (ok) {  // (the release in play gone: another one installed takes its place - the start screen then goes
                       // to setting up only if that one isn't ready)
                std::vector<std::string> others = other_versions();
                if (!others.empty()) switch_version(others.back());
            }
#endif
            ImGui::CloseCurrentPopup();
        }
        ImGui::SameLine();
        ImGui::SetItemDefaultFocus();
        if (ImGui::Button(tr("Cancel"), ImVec2(220 * sc, 0)) || ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) ||
            ImGui::IsKeyPressed(ImGuiKey_Escape, false))
            ImGui::CloseCurrentPopup();
        ImGui::EndPopup();
    }
#ifdef __ANDROID__
    {   // the releases installed (the start screen's PLAY ‹ › switches them), another one added from its folder, one put
        // aside removed (a tap, then a confirmation)
        static std::string confirm_rm;
        std::vector<std::string> others = other_versions();
        std::string have = versions_text(others);
        ImGui::Spacing();
        ImGui::Text(tr("Game versions: %s"), have.c_str());
        ImGui::PushTextWrapPos(0);
        ImGui::TextDisabled("%s", tr("Sets up another release of the game (1.0.0, 1.0.1 or 1.1.0) from its own folder, next to "
                                     "the ones here: PLAY \xe2\x80\xb9 \xe2\x80\xba on the start screen then switches between them. "
                                     "Each release takes its own space and builds its own game code once; saves are shared. The "
                                     "same release set up again replaces its copy."));
        ImGui::PopTextWrapPos();
        bool busy_now = g_busy;
        ImGui::BeginDisabled(busy_now);
        if (ImGui::Button(tr("Add another version"))) android_call("pickGameFolder");
        for (const std::string &o : others) {
            if (is_base_release(o)) continue;
            char label[48];
            bool asking = confirm_rm == o;
            snprintf(label, sizeof label, tr(asking ? "Yes, remove v%s" : "Remove v%s"), o.c_str());
            ImGui::SameLine();
            if (ImGui::Button(label)) {
                if (!asking) confirm_rm = o;
                else {
                    bool ok = remove_version_dir(o);
                    set_job(ok ? "Game version removed." : "Couldn't remove that game version", !ok);
                    confirm_rm.clear();
                    g_version_epoch++;
                }
            }
        }
        ImGui::EndDisabled();
    }
#endif
    ImGui::Spacing();
    ImGui::Spacing();
    heading("Game font");
    import_fonts();
    bool fs = have_font(FONT_STD, 4), fe = have_font(FONT_EXT, 2);
    ImGui::Text(tr("Text: %s    Button icons: %s"), tr(fs ? "Nintendo font (imported)" : "substitute (Hiragino Sans)"),
                tr(fe ? "imported" : "substitute"));
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("Fonts aren't included. For the original look, dump them from your own Switch and import: "
                                 "nintendo_udsg-r_std_003.bfttf (text) and nintendo_ext_003.bfttf (button icons). "
                                 ".ttf versions with the same names work too."));
    ImGui::PopTextWrapPos();
    if (!g_font_msg.empty()) ImGui::Text("%s", tr(g_font_msg.c_str()));
    static const SDL_DialogFileFilter font_f[] = {{"Switch fonts", "bfttf;ttf"}};
#ifdef __ANDROID__
    (void)font_f, (void)&picked_fonts;
    if (ImGui::Button(tr("Import fonts"))) android_call("pickFonts");  // (the activity's picker: nativeFontsPicked)
#else
    if (ImGui::Button(tr("Import fonts"))) SDL_ShowOpenFileDialog(picked_fonts, NULL, g_launcher_win, font_f, 1, NULL, true);
#endif
    if (fs || fe) {
        ImGui::SameLine();
        if (ImGui::Button(tr("Use substitute font"))) remove_fonts();
    }
#ifdef __ANDROID__
    opt_card_end();
    ImGui::EndChild();
#endif
}

extern "C" void launcher_run(const char *root) {
    g_root = root;
    g_start_screen = 1;
    static bool update_checked;  // (once per launch, not again after a "Title screen" reboot)
#ifdef __ANDROID__
    update_checked = true;  // (the PC releases: not for this app, and no curl on the phone)
#endif
    if (!update_checked && !getenv("LARECOMP_NO_UPDATE_CHECK")) {
        update_checked = true;
        pthread_t t;
        if (pthread_create(&t, NULL, update_thread, NULL) == 0) pthread_detach(t);
    }
    ui_window_init();
    SDL_Window *win = ui_window();
    g_launcher_win = win;
#ifdef __APPLE__
    CAMetalLayer *layer = (__bridge CAMetalLayer *)ui_metal_layer();
    id<MTLDevice> dev = (__bridge id<MTLDevice>)ui_metal_device();
    id<MTLCommandQueue> queue = [dev newCommandQueue];
#else
    GpuDevice dev = NULL;
#endif

    IMGUI_CHECKVERSION();
    ImGuiContext *prev_ctx = ImGui::GetCurrentContext();  // the in-game menu's, when back here after a reboot
    ImGuiContext *ctx = ImGui::CreateContext();
    ImGui::SetCurrentContext(ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard | ImGuiConfigFlags_NavEnableGamepad;
    io.IniFilename = NULL;
    // fonts belong to this context: back here via "Title screen" (in-place reboot) the previous run's are gone with
    // its context, so load them again (a stale pointer here aborted in PushFont - user, 0.1 RC)
    g_font_small = g_font_menu = g_font_title = NULL;
    // Baloo 2 SemiBold (OFL, shipped: third_party/fonts/Baloo2) - rounded, game-like; it runs small, hence the sizes
    char baloo[1024];
    std::string own = rt_resource("Baloo2-SemiBold.ttf", "third_party/fonts/Baloo2/Baloo2-SemiBold.ttf", baloo, sizeof baloo) ? baloo : "";
    const char *fonts[] = {getenv("LARECOMP_LAUNCHER_FONT") ? getenv("LARECOMP_LAUNCHER_FONT") : "",  // (test)
                           own.c_str(), "fonts/nintendo_udsgr_std_003.ttf", "/System/Library/Fonts/Avenir Next.ttc",
                           "/System/Library/Fonts/Helvetica.ttc", "C:/Windows/Fonts/segoeui.ttf"};
    static const ImWchar ranges[] = {0x20, 0xFF, 0x2039, 0x203A, 0x2192, 0x2192, 0x2713, 0x2713, 0x25B8, 0x25B8, 0};  // + ‹ › → ✓ ▸
    for (const char *p : fonts) {
        if (g_font_menu || !*p || !file_exists(p)) continue;
        bool b2 = p == own.c_str() || getenv("LARECOMP_LAUNCHER_FONT");
        g_font_small = io.Fonts->AddFontFromFileTTF(p, 30 * (b2 ? 1.75f : 1), NULL, ranges);
        g_font_menu = io.Fonts->AddFontFromFileTTF(p, 52 * (b2 ? 1.85f : 1), NULL, ranges);
        g_font_title = io.Fonts->AddFontFromFileTTF(p, 92 * (b2 ? 2.3f : 1), NULL, ranges);
    }
    if (!g_font_menu) g_font_small = g_font_menu = g_font_title = io.Fonts->AddFontDefault();
    ImGuiStyle &st = ImGui::GetStyle();
    st.Colors[ImGuiCol_Header] = ImVec4(0, 0, 0, 0);
    st.Colors[ImGuiCol_HeaderHovered] = ImVec4(1, 1, 1, 0.08f);
    st.Colors[ImGuiCol_HeaderActive] = ImVec4(1, 1, 1, 0.14f);
    st.Colors[ImGuiCol_NavCursor] = ImVec4(0.95f, 0.78f, 0.35f, 1);
    st.FrameRounding = st.WindowRounding = 10;
#ifdef __APPLE__
    ImGui_ImplSDL3_InitForMetal(win);
    ImGui_ImplMetal_Init(dev);
#else
    ImGui_ImplSDL3_InitForVulkan(win);
    vk_imgui_backend_init();
#endif
    ImGui_ImplSDL3_SetGamepadMode(ImGui_ImplSDL3_GamepadMode_Manual, NULL, 0);  // (controllers: launcher_pad_event)
    launcher_pad_open_all();
    io.BackendFlags |= ImGuiBackendFlags_HasGamepad;

    std::string status = check_game_files(g_root);
    if (status.empty()) load_background(dev);
#ifdef __ANDROID__
    if (status.empty()) android_prune_loose();
    if (status.empty()) android_prep_start();
#endif
    std::vector<std::string> seeds = list_seeds();
    std::vector<std::string> choices = {"Vanilla"};
    choices.insert(choices.end(), seeds.begin(), seeds.end());
    int choice = 0;
    for (size_t i = 0; i < seeds.size(); i++)
        if (seeds[i] == g_settings.rando_seed) choice = (int)i + 1;
    Page page = status.empty() ? MAIN : SETUP;
    bool play = false;
    // LARECOMP_LAUNCHER_SHOT=<frame>[:<page>] (test): save build/launcher.png at that frame and exit; page: settings[:<tab>] / askdelete / setup
    long shot_at = getenv("LARECOMP_LAUNCHER_SHOT") ? atol(getenv("LARECOMP_LAUNCHER_SHOT")) : 0, frame = 0;
    if (shot_at) {
#ifdef __APPLE__
        layer.framebufferOnly = NO;
#endif
        const char *pg = strchr(getenv("LARECOMP_LAUNCHER_SHOT"), ':');
        if (pg && (!strncmp(pg + 1, "settings", 8) || !strcmp(pg + 1, "askdelete"))) page = SETTINGS, menu_tabs_focus(true);
        if (pg && !strcmp(pg + 1, "setup")) page = SETUP;
        if (pg && !strncmp(pg + 1, "fail", 4)) page = SETUP, set_failure(atoi(pg + 5));  // (the failure messages)
        if (pg && !strncmp(pg + 1, "settings", 8) && pg[9] == ':') g_tab_request_ext = atoi(pg + 10);  // settings:<tab>
        if (pg && !strcmp(pg + 1, "delete")) page = SETUP, g_confirm_delete = true;
        if (pg && !strcmp(pg + 1, "tip")) g_settings.menu_tip_seen = false, g_tip_test = true;
        if (pg && !strcmp(pg + 1, "aspect")) g_settings.aspect_asked = g_settings.menu_tip_seen = false, g_tip_test = true;
    }

    static int runs;  // (test: =once - only the first time, so a "Title screen" reboot lands on the start screen)
    const char *ap = getenv("LARECOMP_LAUNCHER_AUTOPLAY");
    if (ap && status.empty() && !(runs && !strcmp(ap, "once"))) play = true;  // (test: PLAY at once)
    runs++;
    if (const char *t = getenv("LARECOMP_LAUNCHER_EXTRACT")) {  // (test) <folder>: set the game files up, log, exit
        g_src = t;
        g_busy = true;
        extract_thread(NULL);
        fprintf(stderr, "[launcher] setup: %s -> %s\n", g_job.c_str(), check_game_files(g_root).empty() ? "READY" : "NOT READY");
        exit(0);
    }
    if (const char *t = getenv("LARECOMP_LAUNCHER_SETUP")) {  // (test) <folder>: Set up started on the start screen
        g_src = t;
        g_busy = true;
        page = SETUP;
        pthread_t th;
        pthread_create(&th, NULL, extract_thread, NULL);
        pthread_detach(th);
    }
    if (getenv("LARECOMP_LAUNCHER_DELETE")) {  // (test) what DELETE GAME FILES does, logged; then the start screen
        double gb = rt_game_files_size(g_root.c_str()) / 1e9;
        bool ok = rt_remove_game_files(g_root.c_str());
        status = check_game_files(g_root);
        fprintf(stderr, "[launcher] delete %.1f GB: %s -> %s\n", gb, ok ? "ok" : "refused", status.c_str());
        if (!status.empty()) { g_bg = 0; page = SETUP; }
    }
#ifdef __ANDROID__
    if (play && g_prep_running.load()) play = false, g_play_after_prep = true;  // (LARECOMP_LAUNCHER_AUTOPLAY too)
#endif
    while (!play) {
        menu_apply_window_requests(win);  // (the Video tab's Fullscreen)
        // the seed PLAY would start, kept current (Settings > Gameplay greys out what that seed forces)
        snprintf(g_settings.rando_seed, sizeof g_settings.rando_seed, "%s", choice ? choices[choice].c_str() : "");
        if (g_files_deleted) {  // (Settings > Prelaunch deleted them)
            g_files_deleted = false;
            status = check_game_files(g_root);
            if (!status.empty()) { g_bg = 0; bind_capture_cancel(); settings_save(); page = SETUP; }
        }
        if (g_play_seed_req) {  // the Randomizer tab's Play: that seed, then PLAY as if pressed (first-launch questions)
            g_play_seed_req = false;
            seeds = list_seeds();
            choices = {"Vanilla"};
            choices.insert(choices.end(), seeds.begin(), seeds.end());
            choice = 0;
            for (size_t i = 0; i < seeds.size(); i++)
                if (seeds[i] == g_play_seed) choice = (int)i + 1;
            bind_capture_cancel();
            settings_save();
            page = MAIN;
            g_play_pending = true;
        }
        SDL_Event e;
        while (SDL_PollEvent(&e)) {
            if (page == SETTINGS && bind_capture_event(&e)) continue;  // (waiting for a new binding: controls_ui.mm)
            if (!launcher_pad_event(e)) ImGui_ImplSDL3_ProcessEvent(&e);
            if (e.type == SDL_EVENT_QUIT) plat_quit();
        }
        // extraction finished: re-check, load the background
        pthread_mutex_lock(&g_lock);
        bool busy = g_busy;
        pthread_mutex_unlock(&g_lock);
        static bool was_busy;
        if (was_busy && !busy) {
            status = check_game_files(g_root);
            if (status.empty()) { load_background(dev); page = MAIN; }
#ifdef __ANDROID__
            if (status.empty()) android_prep_start();
#endif
        }
        was_busy = busy;

#ifdef __APPLE__
        int w, h;
        SDL_GetWindowSizeInPixels(win, &w, &h);
        layer.drawableSize = CGSizeMake(w, h);
        @autoreleasepool {
            id<CAMetalDrawable> drawable = [layer nextDrawable];
            if (!drawable) { SDL_Delay(16); continue; }
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = drawable.texture;
            rp.colorAttachments[0].loadAction = MTLLoadActionClear;
            rp.colorAttachments[0].clearColor = MTLClearColorMake(0.04, 0.05, 0.06, 1);
            rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
            ImGui_ImplMetal_NewFrame(rp);
#else
        {
            // one frame per refresh of the window's display: the swapchain presents without waiting (mailbox, for the
            // game's own pacing: device.c), so the start screen alone would draw as fast as the GPU goes
            static uint64_t next_frame;
            const SDL_DisplayMode *dm = SDL_GetCurrentDisplayMode(SDL_GetDisplayForWindow(win));
            uint64_t period = (uint64_t)(1e9 / (dm && dm->refresh_rate > 1 ? dm->refresh_rate : 60.0f)), now = plat_now_ns();
            bool on_time = next_frame > now && next_frame - now <= period;  // (else late, or the rate changed: start over)
            if (on_time) plat_sleep_until_ns(next_frame);
            next_frame = (on_time ? next_frame : now) + period;
            static const float clear_col[4] = {0.04f, 0.05f, 0.06f, 1};
            if (!vk_frame_begin(clear_col)) { SDL_Delay(16); continue; }
            ImGui_ImplVulkan_NewFrame();
#endif
            ImGui_ImplSDL3_NewFrame();
            // the backend (manual mode, no gamepads of its own) clears HasGamepad every frame, and ImGui then drops the
            // controller presses launcher_pad_event fed in and turns gamepad navigation off: set it again while a
            // controller is connected
            if (SDL_HasGamepad()) io.BackendFlags |= ImGuiBackendFlags_HasGamepad;
            ImGui::NewFrame();

            ImVec2 ds = io.DisplaySize;
            float s = ds.y / 720.0f;  // layout scale (fonts are built for ~2x)
            ImGui::GetIO().FontGlobalScale = s * 0.5f;
            ImDrawList *bg = ImGui::GetBackgroundDrawList();
            if (g_bg) {  // cover the window, keep the aspect
                float ia = (float)g_bg_w / g_bg_h, wa = ds.x / ds.y;
                ImVec2 uv0(0, 0), uv1(1, 1);
                if (wa > ia) { float v = ia / wa; uv0.y = (1 - v) / 2; uv1.y = 1 - uv0.y; }
                else { float u = wa / ia; uv0.x = (1 - u) / 2; uv1.x = 1 - uv0.x; }
                bg->AddImage(BG_TEXID, ImVec2(0, 0), ds, uv0, uv1);
            } else {
                bg->AddRectFilledMultiColor(ImVec2(0, 0), ds, IM_COL32(18, 34, 40, 255), IM_COL32(40, 70, 64, 255),
                                            IM_COL32(12, 20, 24, 255), IM_COL32(8, 12, 16, 255));
            }
            {  // a shadow banner fading in from the left behind the menu, and one from the right behind the version
#ifdef __ANDROID__
                // The bright island art stays visible at the right; the left becomes a quiet, readable hero panel.
                const float stops[][2] = {{0.0f, 245}, {0.30f, 235}, {0.52f, 160}, {0.72f, 45}, {1.0f, 0}};
                for (int i = 0; i < 4; i++) {
                    ImU32 a = IM_COL32(8, 35, 29, (int)stops[i][1]);
                    ImU32 b = IM_COL32(8, 35, 29, (int)stops[i + 1][1]);
                    bg->AddRectFilledMultiColor(ImVec2(ds.x * stops[i][0], 0), ImVec2(ds.x * stops[i + 1][0], ds.y), a, b, b, a);
                }
                bg->AddRectFilledMultiColor(ImVec2(0, ds.y * 0.77f), ds,
                                            IM_COL32(9, 38, 30, 0), IM_COL32(9, 38, 30, 0),
                                            IM_COL32(9, 38, 30, 220), IM_COL32(9, 38, 30, 220));
#else
                const float stops[][2] = {{0.0f, 225}, {0.3f, 215}, {0.44f, 165}, {0.55f, 95}, {0.64f, 35}, {0.74f, 0}};
                for (int i = 0; i + 1 < (int)(sizeof stops / sizeof stops[0]); i++) {
                    ImU32 a = IM_COL32(6, 10, 34, (int)stops[i][1]), b = IM_COL32(6, 10, 34, (int)stops[i + 1][1]);
                    bg->AddRectFilledMultiColor(ImVec2(ds.x * stops[i][0], 0), ImVec2(ds.x * stops[i + 1][0], ds.y), a, b, b, a);
                }
                float y0 = ds.y - 190 * s, y1 = ds.y - 135 * s, y2 = ds.y - 40 * s, y3 = ds.y, x0r = ds.x * 0.5f;
                ImU32 c0 = IM_COL32(6, 10, 34, 0), c1 = IM_COL32(6, 10, 34, 235);
                bg->AddRectFilledMultiColor(ImVec2(x0r, y0), ImVec2(ds.x, y1), c0, c0, c1, c0);  // (feathered top)
                bg->AddRectFilledMultiColor(ImVec2(x0r, y1), ImVec2(ds.x, y2), c0, c1, c1, c0);
                bg->AddRectFilledMultiColor(ImVec2(x0r, y2), ImVec2(ds.x, y3), c0, c1, c0, c0);  // (feathered bottom)
#endif
            }

            ImGui::SetNextWindowPos(ImVec2(0, 0));
            ImGui::SetNextWindowSize(ds);
            ImGui::PushStyleColor(ImGuiCol_WindowBg, ImVec4(0, 0, 0, 0));
            ImGui::Begin("##launcher", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove |
                                                 ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoBringToFrontOnFocus);
            ImGui::SetScrollX(0);  // (the start screen never scrolls; a long seed name or a stray nav move mustn't shift it)
            ImGui::SetScrollY(0);
            float x0 = 90 * s;
#ifdef __ANDROID__
            g_home_cards = !status.empty() || busy ? 4 : 3;  // (as the cards drawn below)
            const HomeCard hc = home_card();
            const float ctop = home_cards_top(hc);
            x0 = 44 * hc.R;  // (the cards' text; the brand a little left of it, the cards' edge further)
#endif
            ImGui::SetCursorPos(ImVec2(x0
#ifdef __ANDROID__
                                        - 2 * hc.R, 56 * hc.R
#else
                                        , 120 * s
#endif
                                        ));
            ImGui::PushFont(g_font_title);
#ifdef __ANDROID__
            ImGui::SetWindowFontScale(54 * hc.R / (g_font_title->FontSize * ImGui::GetIO().FontGlobalScale));  // (54 px)
#endif
            if (page == MAIN) {  // gold to orange, shadowed (not behind the Settings / Game Files windows)
                const char *t = "LAS Recompiled";
                ImVec2 p = ImGui::GetCursorScreenPos();
#ifdef __ANDROID__
                text_fx(ImGui::GetWindowDrawList(), ImGui::GetFont(), ImGui::GetFontSize(), p, IM_COL32(255, 242, 195, 255),
                        IM_COL32(230, 190, 103, 255), t, 2 * s);
#else
                text_fx(ImGui::GetWindowDrawList(), ImGui::GetFont(), ImGui::GetFontSize(), p, IM_COL32(255, 232, 120, 255),
                        IM_COL32(255, 138, 48, 255), t, 3 * s);
#endif
                ImGui::Dummy(ImGui::CalcTextSize(t));
            }
#ifdef __ANDROID__
            ImGui::SetWindowFontScale(1.0f);
#endif
            ImGui::PopFont();
#ifdef __ANDROID__
            if (page == MAIN) {  // "Android" under the title, after the Android robot's head (Google, CC BY 3.0), in its green
                ImDrawList *dl = ImGui::GetWindowDrawList();
                ImGui::PushFont(g_font_menu);
                float fs = 28 * hc.R;  // (docs/ui/IMPLEMENTATION-SPEC.md)
                ImGui::SetCursorPosX(x0);
                ImVec2 p = ImGui::GetCursorScreenPos();
                p.y -= fs * 0.3f;  // (the title's line runs deep below its letters)
                float r = fs * 0.34f;  // the head: a half disc on its flat side, two antennae, two eyes
                ImVec2 c(p.x + 8 * s + r, p.y + fs * 0.66f);
                const ImU32 green = IM_COL32(61, 220, 132, 255), shade = IM_COL32(4, 8, 30, 150);
                auto head = [&](float dx, float dy, ImU32 col, bool eyes) {
                    ImVec2 o(c.x + dx, c.y + dy);
                    dl->PathArcTo(o, r, IM_PI, 2 * IM_PI, 32);
                    dl->PathFillConvex(col);
                    for (float sg : {-1.0f, 1.0f})
                        dl->AddLine(ImVec2(o.x + sg * r * 0.45f, o.y - r * 0.78f), ImVec2(o.x + sg * r * 0.7f, o.y - r * 1.22f),
                                    col, r * 0.09f);
                    if (eyes)
                        for (float sg : {-1.0f, 1.0f})
                            dl->AddCircleFilled(ImVec2(o.x + sg * r * 0.42f, o.y - r * 0.42f), r * 0.1f, IM_COL32(16, 24, 48, 255));
                };
                head(2.5f * s, 2.5f * s, shade, false);
                head(0, 0, green, true);
                const char *t = "Android";
                ImVec2 tp(c.x + r + fs * 0.28f, p.y);
                for (float d : {2.5f, 1.5f}) dl->AddText(ImGui::GetFont(), fs, ImVec2(tp.x + d * s, tp.y + d * s), shade, t);
                dl->AddText(ImGui::GetFont(), fs, tp, green, t);
                ImGui::PopFont();
            }
#endif
            if (page == MAIN) {
#ifdef __ANDROID__
                ImDrawList *dl = ImGui::GetWindowDrawList();
                ImVec2 origin = ImGui::GetWindowPos();
                dl->AddText(g_font_small, 14 * hc.R, ImVec2(origin.x + x0 - 1 * hc.R, origin.y + 38 * hc.R),
                            IM_COL32(239, 212, 149, 255), "THE LEGEND OF ZELDA");
                if (ctop - 15 * hc.R >= 160 * hc.R)  // (not when four cards moved up to it)
                    dl->AddLine(ImVec2(origin.x + x0 - 2 * hc.R, origin.y + ctop - 15 * hc.R),
                                ImVec2(origin.x + x0 + 305 * hc.R, origin.y + ctop - 15 * hc.R),
                                IM_COL32(227, 206, 153, 140), 1.5f * hc.R);
#endif
            }
            ImGui::SetCursorPos(ImVec2(x0,
#ifdef __ANDROID__
                                        ctop
#else
                                        285 * s
#endif
                                        ));
            // typing in a text field / the on-screen keyboard (osk.h): B / Esc are for it, not "back" (from the frame
            // before too, so the Esc that ends the typing doesn't also leave the page)
            static bool typed_before;
            bool typing = typed_before || ui_text_busy();

            if (page == MAIN) {
                {  // the four items close together, the block anchored where QUIT always was (the gap to the status
                   // line stays)
                    ImGui::PushFont(g_font_menu);
#ifndef __ANDROID__
                    float h = ImGui::CalcTextSize("A").y, sp = ImGui::GetStyle().ItemSpacing.y;
#endif
                    ImGui::PopFont();
#ifdef __ANDROID__
                    g_menu_gap = 0;
                    ImGui::SetCursorPos(ImVec2(0, ctop));
#else
                    auto pitch = [&](float gap) { return h + 6 + gap * h + (gap >= 0 ? 2 : 1) * sp; };
                    g_menu_gap = -0.18f;
                    ImGui::SetCursorPosY(285 * s + 3 * pitch(0.35f) - 3 * pitch(g_menu_gap));
#endif
                }
#ifdef __ANDROID__
                {   // the cards (3, or 4 with Set up game files) in a column above the footer: it scrolls when they
                    // don't fit (a short screen), the controller's cursor brings the selected one into view
                    float bottom = home_cards_bottom(hc);
                    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImVec4(0, 0, 0, 0));
                    ImGui::BeginChild("##actions", ImVec2(x0 + hc.w, fmaxf(hc.h, bottom - ctop)), ImGuiChildFlags_None,
                                      ImGuiWindowFlags_NavFlattened | ImGuiWindowFlags_NoScrollbar);
                    ImGui::PopStyleColor();
                    ui_touch_scroll();
                    ImGui::SetCursorPos(ImVec2(x0, 0));
                }
#endif
#ifndef __ANDROID__
                bool hov = false;
                char label[192];
                snprintf(label, sizeof label, "PLAY    \xe2\x80\xb9 %s%s \xe2\x80\xba", choice ? "Rando: " : "",
                         choices[choice].c_str());  // (choice 0 = Vanilla)
                ImGui::SetCursorPosX(x0);
                // a long seed name may run past the other items (to 80% of the window); beyond that the line shrinks
                ImGui::PushFont(g_font_menu);
                float fit = (ds.x * 0.8f - x0) / ImGui::CalcTextSize(label).x;
                ImGui::PopFont();
                if (fit < 1) ImGui::SetWindowFontScale(fit < 0.55f ? 0.55f : fit);
                // the ‹ › arrows are clickable with the mouse: they cycle Vanilla / seeds instead of starting the game
                int arrow = 0;
                {
                    ImGui::PushFont(g_font_menu);
                    ImVec2 at = ImGui::GetCursorScreenPos();
                    const char *lt = strstr(label, "\xe2\x80\xb9"), *rt = strstr(label, "\xe2\x80\xba");
                    float h = ImGui::CalcTextSize(label).y, pad = h * 0.35f;
                    float lx = at.x + ImGui::CalcTextSize(label, lt).x, rx = at.x + ImGui::CalcTextSize(label, rt).x;
                    float aw = ImGui::CalcTextSize("\xe2\x80\xb9").x;
                    ImVec2 m = ImGui::GetIO().MousePos;
                    bool in_y = m.y >= at.y - pad && m.y <= at.y + h + pad;
                    if (in_y && m.x >= lx - pad && m.x <= lx + aw + pad) arrow = -1;
                    if (in_y && m.x >= rx - pad && m.x <= rx + aw + pad) arrow = 1;
                    ImGui::PopFont();
                }
#endif
                static bool focused_once;
                if (!focused_once) { ImGui::SetKeyboardFocusHere(); focused_once = true; }
                ImVec2 play_at = ImGui::GetCursorScreenPos();
#ifndef __ANDROID__
                const char *name = strstr(label, "\xe2\x80\xb9") + 4, *name_end = strstr(label, " \xe2\x80\xba");
#else
                ImGui::SetCursorPosX(x0);
                play_at = ImGui::GetCursorScreenPos();
#endif
                bool can_play = status.empty();
#ifdef __ANDROID__
                can_play = can_play && !g_save_busy.load();
#endif
#ifdef __ANDROID__
                // several releases installed: PLAY ‹ v1.0.1 › - the arrows (a tap on one, or left / right while PLAY is
                // selected) put another one in play; PLAY itself plays the one shown
                static int vers_epoch = -1;
                static std::vector<std::string> vers;  // every release here, sorted, the one in play among them
                static std::string in_play;
                if (vers_epoch != g_version_epoch || ImGui::GetFrameCount() % 120 == 0) {
                    vers_epoch = g_version_epoch;
                    vers = other_versions();
                    in_play = release_of(g_root);
                    if (!in_play.empty()) vers.push_back(in_play);
                    std::sort(vers.begin(), vers.end());
                }
                bool multi = vers.size() > 1 && !busy;
                char vlabel[64];
                snprintf(vlabel, sizeof vlabel, "%s    \xe2\x80\xb9 v%s \xe2\x80\xba", tr("PLAY"), in_play.empty() ? "?" : in_play.c_str());
                int arrow = 0;
                bool hov = false;
                if (multi) {  // (each arrow's touch area: the card's height, and wide for a finger)
                    HomeCard hc = home_card();
                    ImVec2 at = ImGui::GetCursorScreenPos();
                    const char *lt = strstr(vlabel, "\xe2\x80\xb9"), *rt = strstr(vlabel, "\xe2\x80\xba");
                    float pad = hc.title * 0.6f;
                    float lx = at.x + home_card_text(vlabel, lt), rx = at.x + home_card_text(vlabel, rt);
                    float aw = home_card_text(lt, lt + 3);
                    ImVec2 m = ImGui::GetIO().MousePos;
                    bool in_y = m.y >= at.y && m.y <= at.y + hc.h;
                    if (in_y && m.x >= lx - pad && m.x <= lx + aw + pad) arrow = -1;
                    if (in_y && m.x >= rx - pad && m.x <= rx + aw + pad) arrow = 1;
                }
                bool pressed = multi ? menu_item(vlabel, true, &hov, strstr(vlabel, "\xe2\x80\xb9") + 4, IM_COL32(246, 232, 176, 255),
                                                 strstr(vlabel, " \xe2\x80\xba"))
                                     : menu_item("PLAY", can_play);
                int step = pressed && arrow && ImGui::IsMouseReleased(0) ? arrow : 0;
                if (multi && hov) {
                    if (ImGui::IsKeyPressed(ImGuiKey_LeftArrow) || ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft)) step = -1;
                    if (ImGui::IsKeyPressed(ImGuiKey_RightArrow) || ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight)) step = 1;
                    ImGuiID own = ImGui::GetID("##play_lr");  // (left / right are ours while PLAY is selected)
                    for (ImGuiKey k : {ImGuiKey_LeftArrow, ImGuiKey_RightArrow, ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight})
                        ImGui::SetKeyOwner(k, own);
                }
                if (step) {
                    pressed = false;
                    int n = (int)vers.size(), i = (int)(std::find(vers.begin(), vers.end(), in_play) - vers.begin());
                    std::string want = vers[((i < n ? i : 0) + step + n) % n];
                    if (want != in_play && switch_version(want)) {
                        status = check_game_files(g_root);
                        g_bg = 0;
                        if (status.empty()) load_background(dev);
                    }
                }
                if (pressed && !can_play) pressed = false;  // (the choice is usable while that release isn't ready)
#else
                bool pressed = menu_item(label, can_play, &hov, name,
                                         choice ? IM_COL32(250, 250, 255, 255) : IM_COL32(246, 232, 176, 255),
                                         name_end);  // (the choice keeps its colour when hovered: "Rando: <seed>" white,
                                                     //  "Vanilla" vanilla cream; the arrows stay white)
#endif
                if (status.empty()) {  // PLAY twinkles now and then while the game is ready
                    ImGui::PushFont(
#ifdef __ANDROID__
                        g_font_small
#else
                        g_font_menu
#endif
                    );
                    float w = ImGui::CalcTextSize(tr("PLAY")).x, h = ImGui::CalcTextSize(tr("PLAY")).y;
                    ImGui::PopFont();
#ifdef __ANDROID__
                    w = home_card_text(tr("PLAY"), NULL), h = hc.title;  // (the card's title)
                    play_at.y += home_card_text_y(hc);
#endif
                    float t = (float)ImGui::GetTime(), ph = fmodf(t, 3.6f), ph2 = fmodf(t + 0.45f, 3.6f);
                    float k1 = ph < 0.9f ? sinf(ph / 0.9f * 3.14159265f) : 0, k2 = ph2 < 0.7f ? sinf(ph2 / 0.7f * 3.14159265f) : 0;
                    ImDrawList *dl = ImGui::GetWindowDrawList();
                    sparkle(dl, ImVec2(play_at.x + w + h * 0.05f, play_at.y + h * 0.22f), h * 0.2f, k1, t * 0.6f);
                    sparkle(dl, ImVec2(play_at.x + w - h * 0.32f, play_at.y + h * 0.08f), h * 0.11f, k2 * 0.8f, -t * 0.8f);
                }
                ImGui::SetWindowFontScale(1.0f);
#ifndef __ANDROID__
                if (pressed && arrow && ImGui::IsMouseReleased(0)) {  // (a mouse click on an arrow: cycle)
                    choice = (choice + arrow + (int)choices.size()) % (int)choices.size();
                    pressed = false;
                }
#endif
                // first PLAY ever: the aspect ratio question, then how to reach our menu, then the game
                if (g_play_pending && status.empty()) pressed = true, g_play_pending = false;
#ifdef __ANDROID__
                if (g_save_busy.load()) pressed = false;
#endif
                if (pressed) {
                    if (!g_settings.aspect_asked) ImGui::OpenPopup("##aspect");
                    else if (!g_settings.menu_tip_seen) ImGui::OpenPopup("##menutip");
                    else play = true;
                }
                if (g_tip_test) ImGui::OpenPopup(g_settings.aspect_asked ? "##menutip" : "##aspect"), g_tip_test = false;
                if (aspect_prompt(s)) {
                    if (g_settings.menu_tip_seen) play = true;
                    else ImGui::OpenPopup("##menutip");
                }
                if (menu_tip(s)) play = true;
#ifndef __ANDROID__
                if (hov && status.empty()) {
                    if (ImGui::IsKeyPressed(ImGuiKey_LeftArrow) || ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft))
                        choice = (choice + (int)choices.size() - 1) % (int)choices.size();
                    if (ImGui::IsKeyPressed(ImGuiKey_RightArrow) || ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight))
                        choice = (choice + 1) % (int)choices.size();
                    // left / right are ours while PLAY is selected: ImGui's navigation would otherwise take them too,
                    // find nothing beside PLAY and scroll the window (PLAY loses its highlight, the cycling stops)
                    ImGuiID own = ImGui::GetID("##play_lr");
                    for (ImGuiKey k : {ImGuiKey_LeftArrow, ImGuiKey_RightArrow, ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight})
                        ImGui::SetKeyOwner(k, own);
                }
#endif
                ImGui::SetCursorPosX(x0);
                if (g_refocus == SETTINGS) ImGui::SetKeyboardFocusHere(), g_refocus = MAIN;  // (back from Settings: it
                if (menu_item("SETTINGS", true)) {                                             //  stays selected)
                    static bool opened;
                    menu_tabs_focus(!opened);  // (first time this session: Prelaunch; later: the selected tab)
                    opened = true;
                    page = SETTINGS;
                }
                if (!status.empty() || busy) {  // (once set up, the game files are kept up in Settings > Prelaunch)
                    ImGui::SetCursorPosX(x0);
                    if (g_refocus == SETUP) ImGui::SetKeyboardFocusHere(), g_refocus = MAIN;
                    if (menu_item("SET UP GAME FILES", !busy)) page = SETUP;
                }
                ImGui::SetCursorPosX(x0);
                if (menu_item("QUIT", true)) plat_quit();
#ifdef __ANDROID__
                ImGui::Dummy(ImVec2(0, 0));
                ImGui::EndChild();
#endif
                g_menu_gap = 0.35f;
            } else if (page == SETTINGS) {
                SettingsThemeScope settings_theme;
                // the in-game menu's tabs (runtime/ui/menu.mm), in a window like the in-game one; tabs that need a
                // loaded game say so
                float sc = ds.y / 1080.0f, w = fminf(ds.x * 0.9f, 1500 * sc), h = ds.y - 2 * 18 * sc;
#ifdef __ANDROID__
                w = ds.x * 0.88f, h = ds.y * 0.88f;  // (centred, a margin on every side)
#endif
                ImGui::GetWindowDrawList()->AddRectFilled(ImGui::GetWindowPos(), ImVec2(ImGui::GetWindowPos().x + ds.x,
                                                          ImGui::GetWindowPos().y + ds.y), IM_COL32(0, 0, 0, 110));
                ImVec2 wp = ImGui::GetWindowPos();
                ImGui::SetCursorScreenPos(ImVec2(wp.x + (ds.x - w) * 0.5f, wp.y + (ds.y - h) * 0.5f));
                ImGui::PushStyleColor(ImGuiCol_ChildBg,
#ifdef __ANDROID__
                                      ImGui::GetStyleColorVec4(ImGuiCol_WindowBg));
#else
                                      ImVec4(0.06f, 0.09f, 0.08f, 0.96f));
#endif
                ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 14 * sc);
                ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(28 * sc, 24 * sc));
                ImGui::BeginChild("##settings", ImVec2(w, h), ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NavFlattened);
                ImGui::PopStyleVar(2);
                ImGui::PopStyleColor();
                settings_theme_frame(sc);
                ImGui::PushFont(g_font_small);
                ImGui::PushFont(g_font_menu);
                ImGui::TextColored(settings_title_color(), "%s", tr("Settings"));
                ImGui::PopFont();
                bool back;
                {  // close: a drawn X in the corner (B / Esc too)
                    float bx = 44 * sc;
                    ImGui::SameLine(ImGui::GetWindowWidth() - ImGui::GetStyle().WindowPadding.x - bx);
                    ImVec2 p = ImGui::GetCursorScreenPos();
                    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
                    back = ImGui::InvisibleButton("##close", ImVec2(bx, bx), ImGuiButtonFlags_EnableNav);
                    ImGui::PopStyleColor();
                    bool hot = ImGui::IsItemHovered() || ImGui::IsItemFocused();
                    ImU32 col = ImGui::GetColorU32(hot ? ImGuiCol_NavCursor : ImGuiCol_Text);
                    float m = bx * 0.3f, t = (hot ? 3.0f : 2.4f) * sc * 1.5f;
                    ImDrawList *dl = ImGui::GetWindowDrawList();
                    if (hot) dl->AddRectFilled(p, ImVec2(p.x + bx, p.y + bx), IM_COL32(255, 255, 255, 20), 8 * sc);
                    dl->AddLine(ImVec2(p.x + m, p.y + m), ImVec2(p.x + bx - m, p.y + bx - m), col, t);
                    dl->AddLine(ImVec2(p.x + bx - m, p.y + m), ImVec2(p.x + m, p.y + bx - m), col, t);
#ifdef __ANDROID__
                    {  // the project's Discord server (discord_button.h), before the X
                        float dh = 40 * sc, fs = ImGui::GetFontSize();
                        ImVec2 dsz = discord_size(ImGui::GetFont(), fs, dh, sc);
                        if (discord_button(ImVec2(p.x - 16 * sc - dsz.x, p.y + (bx - dh) * 0.5f), ImGui::GetFont(), fs, dh, sc))
                            SDL_OpenURL(DISCORD_INVITE);
                    }
#endif
                }
                bool popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId);  // (before the pages run, like the menu)
                menu_tabs_draw(sc, g_font_small, g_font_menu, false, prelaunch_tab);
#ifdef __ANDROID__
                extern bool menu_settings_back_requested();
                back |= menu_settings_back_requested();
#endif
                int cap_dev;
                bind_capture_active(&cap_dev, NULL, NULL);
                if (!popup && !typing && cap_dev < 0 && ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows) &&
                    (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) || ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
                    back = true;
                ImGui::PopFont();
                ImGui::EndChild();
                if (back) {
                    bind_capture_cancel();
                    settings_save();
                    page = MAIN, g_refocus = SETTINGS;
                    std::string cur = choices[choice];  // seeds made / renamed / deleted in the Randomizer tab
                    seeds = list_seeds();
                    choices = {"Vanilla"};
                    choices.insert(choices.end(), seeds.begin(), seeds.end());
                    choice = 0;
                    for (size_t i = 0; i < choices.size(); i++)
                        if (choices[i] == cur) choice = (int)i;
                }
            } else {
                // SETUP: the game files, in a window like Settings (option rows: runtime/ui/option_rows.h) - choose the
                // folder with the game files, set up; once set up, delete. Each row's explanation on the right.
#ifdef __ANDROID__
                SettingsThemeScope setup_theme;
#endif
                float sc = ds.y / 1080.0f, w = fminf(ds.x * 0.9f, 1500 * sc), h = ds.y - 2 * 18 * sc;
#ifdef __ANDROID__
                w = ds.x * 0.88f, h = ds.y * 0.88f;  // (as Settings: centred, a margin on every side)
#endif
                ImGui::GetWindowDrawList()->AddRectFilled(ImGui::GetWindowPos(), ImVec2(ImGui::GetWindowPos().x + ds.x,
                                                          ImGui::GetWindowPos().y + ds.y), IM_COL32(0, 0, 0, 110));
                ImVec2 wp = ImGui::GetWindowPos();
                ImGui::SetCursorScreenPos(ImVec2(wp.x + (ds.x - w) * 0.5f, wp.y + (ds.y - h) * 0.5f));
                ImGui::PushStyleColor(ImGuiCol_ChildBg, ImVec4(0.06f, 0.09f, 0.08f, 0.96f));
                ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 14 * sc);
                ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(28 * sc, 24 * sc));
                ImGui::BeginChild("##setup", ImVec2(w, h), ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NavFlattened);
                ImGui::PopStyleVar(2);
                ImGui::PopStyleColor();
#ifdef __ANDROID__
                settings_theme_frame(sc);
#endif
                ImGui::PushFont(g_font_small);
                ImGui::PushFont(g_font_menu);
                ImGui::TextColored(settings_title_color(), "%s", tr("Game Files"));
                ImGui::PopFont();
                bool back = false;
                if (!busy) {  // close: the drawn X in the corner, as Settings (B / Esc too)
                    float bx = 44 * sc;
                    ImGui::SameLine(ImGui::GetWindowWidth() - ImGui::GetStyle().WindowPadding.x - bx);
                    ImVec2 p = ImGui::GetCursorScreenPos();
                    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
                    back = ImGui::InvisibleButton("##close", ImVec2(bx, bx), ImGuiButtonFlags_EnableNav);
                    ImGui::PopStyleColor();
                    bool hot = ImGui::IsItemHovered() || ImGui::IsItemFocused();
                    ImU32 col = hot ? IM_COL32(236, 194, 84, 255) : IM_COL32(220, 216, 205, 255);
                    float m = bx * 0.3f, t = (hot ? 3.0f : 2.4f) * sc * 1.5f;
                    ImDrawList *dl = ImGui::GetWindowDrawList();
                    if (hot) dl->AddRectFilled(p, ImVec2(p.x + bx, p.y + bx), IM_COL32(255, 255, 255, 20), 8 * sc);
                    dl->AddLine(ImVec2(p.x + m, p.y + m), ImVec2(p.x + bx - m, p.y + bx - m), col, t);
                    dl->AddLine(ImVec2(p.x + bx - m, p.y + m), ImVec2(p.x + m, p.y + bx - m), col, t);
                }
                ImGui::Spacing();

                pthread_mutex_lock(&g_lock);
                std::string src = g_src, job = g_job, job_hint = g_job_hint;
                bool failed = g_job_failed;
                pthread_mutex_unlock(&g_lock);
                bool ready = status.empty() && !busy;  // (set up: the window offers to delete them)
                static double files_gb = -1;
                // chosen: "Selected" with a green check (long paths ran over the label); the path is in the
                // explanation, and choosing again opens the picker again
                std::string src_v = src.empty() ? "Choose..." : "Selected";
                auto check_left_of_value = [&](const std::string &v) {
                    if (v != "Selected") return;
                    ImVec2 rb = ImGui::GetItemRectMax(), ra = ImGui::GetItemRectMin();
                    float fs = ImGui::GetFontSize(), vw = ImGui::CalcTextSize(tr(v.c_str())).x;
                    float x = rb.x - 16 * sc - vw - fs * 0.95f, cy = (ra.y + rb.y) * 0.5f, u = fs * 0.62f;
                    ImU32 g = IM_COL32(120, 220, 120, 255);
                    ImDrawList *dl = ImGui::GetWindowDrawList();
                    dl->AddLine(ImVec2(x, cy), ImVec2(x + u * 0.35f, cy + u * 0.35f), g, fs * 0.11f);
                    dl->AddLine(ImVec2(x + u * 0.35f, cy + u * 0.35f), ImVec2(x + u, cy - u * 0.4f), g, fs * 0.11f);
                };
                std::string src_d = tr("The folder with your own game folders (exefs/romfs) of The Legend of Zelda: Link's "
                                       "Awakening for Nintendo Switch. The game isn't included with LAS Recomp.");
                if (!src.empty()) src_d += std::string(tr("\n\nChosen: ")) + src;
                // the step that's running / its result, under the rows and in the Set up row's explanation
                const std::string &job_line = job;
                std::string ex_d = tr("Copies the game files LAS Recomp needs and recompiles the game from them. This only "
                                      "needs to be done once and may take a while. Your own files aren't changed.");
#ifdef __ANDROID__
                if (native_wanted())
                    ex_d = tr("Copies the game files LAS Recomp needs (native game code: nothing to build). Your own files "
                              "aren't changed.");
#endif
                if (!job.empty()) ex_d += "\n\n" + std::string(tr(job.c_str())) + (job_hint.empty() ? "" : ".\n" + std::string(tr(job_hint.c_str())));

                // the controller's cursor starts on the first row (not the X), a few frames while the window lays out
                static int seen_frame = -10, focus_first;  // (not drawn last frame: the window has just opened)
                if (seen_frame != ImGui::GetFrameCount() - 1) focus_first = 4;
                seen_frame = ImGui::GetFrameCount();
                auto first_row = [&] {
                    if (focus_first > 0 && focus_first--) ImGui::SetFocusID(ImGui::GetItemID(), ImGui::GetCurrentWindow());
                };
                opt_begin("##files", sc);
                if (!ready) {
                    opt_section("Your copy of the game");
#ifdef __ANDROID__
                    {   // how the game's code runs - chosen before the folder (picking it sets the game up at once):
                        // built from the files (recompiled) or the game's own on the CPU (native: no build; runtime/native.c)
                        static const char *const modes[] = {"Recompiled", "Native (experimental)"};
                        int m = g_settings.native_code ? 1 : 0;
                        if (busy) opt_disable_next();
                        opt_choice("Game code", &m, modes, 2, 0,
                                   "Recompiled: the setup rebuilds the game's code for this phone from your files (once, it "
                                   "may take a while). Set up this way, the game can still run natively: Video > Native game "
                                   "code.\n\nNative: the game's own code runs directly on the phone's CPU, so the "
                                   "setup only copies the files - no build. An experiment. Switching to Recompiled later "
                                   "means building the game code then.");
                        if ((m == 1) != g_settings.native_code) {
                            g_settings.native_code = m == 1;
                            settings_save();
                            status = check_game_files(g_root);
                        }
                    }
#endif
#ifdef __ANDROID__
                    {   // copied, or read where they are (the romfs/ or romfs.bin: services/fs.c romfs.link; exefs/ is
                        // copied, small)
                        static const char *const ways[] = {"Copy them", "Use them in place"};
                        int w = g_settings.files_in_place ? 1 : 0;
                        if (busy) opt_disable_next();
                        opt_choice("Game files", &w, ways, 2, 0,
                                   "Copy them: the setup copies the game data into LAS Recomp's folder - your folder can "
                                   "be moved or deleted afterwards.\n\nUse them in place: the game reads its data from "
                                   "your folder (its romfs/ or romfs.bin), no copy - it saves the space and the wait. It "
                                   "needs the permission to access all files (Android asks), and the folder must stay "
                                   "where it is: moved or deleted, the game files have to be set up again.");
                        if ((w == 1) != g_settings.files_in_place) {
                            g_settings.files_in_place = w == 1;
                            settings_save();
                        }
                    }
#endif
                    if (busy) opt_disable_next();
#ifdef __ANDROID__
                    if (opt_action("Game files folder", tr(src_v.c_str()), src_d.c_str(), true))
                        android_call(g_settings.files_in_place ? "pickGameFolderInPlace" : "pickGameFolder");
#else
                    if (opt_action("Game files folder", src_v.c_str(), src_d.c_str(), true))
                        SDL_ShowOpenFolderDialog(picked, NULL, win, NULL, false);
#endif
                    check_left_of_value(src_v);
                    first_row();
                    opt_section("Set up");
                    if (busy || (src.empty() && !check_copied_files(g_root).empty())) opt_disable_next();
                    if (opt_action("Set up game files", busy ? tr("Working...") : "", ex_d.c_str(), true)) {
                        pthread_mutex_lock(&g_lock);
                        g_busy = true;
                        pthread_mutex_unlock(&g_lock);
                        pthread_t t;
                        pthread_create(&t, NULL, extract_thread, NULL);
                        pthread_detach(t);
                    }
                    files_gb = -1;  // (re-measured after a setup)
                } else {
                    // DELETE: frees LAS Recomp's copy (runtime/paths.c removes only what the setup made, only inside
                    // the data root). Saves, seeds, settings and the user's own files stay.
                    if (files_gb < 0) files_gb = rt_game_files_size(g_root.c_str()) / 1e9;
                    char gb[32];
                    snprintf(gb, sizeof gb, "%.1f GB", files_gb);
#ifdef __ANDROID__
                    {   // the releases installed (the start screen's PLAY ‹ › switches them), another one added from its
                        // folder, one put aside removed (a tap, then a confirmation)
                        static std::string confirm_rm;
                        std::vector<std::string> others = other_versions();
                        std::string have = versions_text(others);
                        opt_section("Game versions");
                        if (busy) opt_disable_next();
                        if (opt_action("Add another version", have.c_str(),
                                       "Sets up another release of the game (1.0.0, 1.0.1 or 1.1.0) from its own folder, next to "
                                       "the ones here: PLAY \xe2\x80\xb9 \xe2\x80\xba on the start screen then switches between them. "
                                       "Each release takes its own space and builds its own game code once; saves are shared. The "
                                       "same release set up again replaces its copy.", true))
                            android_call("pickGameFolder");
                        first_row();
                        for (const std::string &o : others) {
                            if (is_base_release(o)) continue;
                            char label[48];
                            bool asking = confirm_rm == o;
                            snprintf(label, sizeof label, tr(asking ? "Yes, remove v%s" : "Remove v%s"), o.c_str());
                            if (busy) opt_disable_next();
                            if (opt_action(label, "", asking ? "Deletes that release's copy of the game files and its game code now."
                                                             : "Frees the space that release takes. The release in play, saves and "
                                                               "your own game files stay.", true)) {
                                if (!asking) confirm_rm = o;
                                else {
                                    bool ok = remove_version_dir(o);
                                    set_job(ok ? "Game version removed." : "Couldn't remove that game version", !ok);
                                    confirm_rm.clear();
                                    g_version_epoch++;
                                }
                            }
                        }
                    }
#endif
                    opt_section("Game files");
                    if (!g_confirm_delete) {
#ifdef __ANDROID__
                        bool keep_base = base_kept();
                        if (keep_base) opt_disable_next();
#else
                        bool keep_base = false;
#endif
                        if (opt_action("Delete game files", gb, keep_base ? "The base release (1.0.0) stays while other "
                                       "versions are installed." : "Frees the space LAS Recomp's copy of the game files takes. "
                                       "Saves, seeds and settings are kept, and your own game files aren't touched: you can "
                                       "set the game files up again from them.", true))
                            g_confirm_delete = true;
                        first_row();
                    } else {
                        if (opt_action("Yes, delete them", gb, "Deletes the extracted game files now.", true)) {
                            bool ok = rt_remove_game_files(g_root.c_str());
#ifdef __ANDROID__
                            if (ok) {  // (the release in play gone: another one installed takes its place)
                                std::vector<std::string> others = other_versions();
                                if (!others.empty() && switch_version(others.back())) g_bg = 0;
                                if (!others.empty() && check_game_files(g_root).empty()) load_background(dev);
                            }
#endif
                            status = check_game_files(g_root);
                            if (ok) set_job("Game files deleted.");
                            else set_job("Couldn't delete the game files", true, "They aren't in LAS Recomp's data folder, "
                                         "so they were left alone.");
                            if (!status.empty()) g_bg = 0;
                            g_confirm_delete = false, files_gb = -1;
                        }
                        if (opt_action("Cancel", "", "Keeps the game files.", true)) g_confirm_delete = false;
                    }
                }
                if (!job_line.empty()) {  // the current step / result
                    ImGui::Dummy(ImVec2(0, 14 * sc));
                    ImGui::PushTextWrapPos(0);
                    ImGui::TextColored(failed ? ImVec4(1, 0.5f, 0.4f, 1) : busy ? ImVec4(0.93f, 0.76f, 0.33f, 1)
                                              : ImVec4(0.45f, 0.95f, 0.55f, 1), "%s", tr(job_line.c_str()));
                    if (failed && !job_hint.empty())  // (what to do next, in the rows' own text colour)
                        ImGui::TextColored(ImVec4(0.86f, 0.85f, 0.80f, 1), "%s", tr(job_hint.c_str()));
                    ImGui::PopTextWrapPos();
                }
                opt_end();
                if (g_confirm_delete && (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) ||
                                         ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
                    g_confirm_delete = false;  // (B / Esc: back out of the question first)
                else if (!busy && !typing && (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) ||
                                              ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
                    back = true;
                ImGui::PopFont();
                ImGui::EndChild();
                if (back && !busy) {
                    settings_save();
                    g_confirm_delete = false;
                    page = MAIN, g_refocus = SETUP;
                }
                static bool test_busy = getenv("LARECOMP_LAUNCHER_SHOT") && strstr(getenv("LARECOMP_LAUNCHER_SHOT"), ":extracting");
                if (busy || test_busy) {  // extracting: everything dimmed, a progress bar in front (input waits)
                    ImDrawList *fg = ImGui::GetForegroundDrawList();
                    ImVec2 o = ImGui::GetMainViewport()->Pos;
                    fg->AddRectFilled(o, ImVec2(o.x + ds.x, o.y + ds.y), IM_COL32(0, 0, 0, 170));
                    float f = test_busy ? 0.42f : extract_progress();
                    // (while the game code is built: what's happening, on whose files - runtime/gamebuild.c)
                    bool recompiling = g_build_frac >= 0;
                    const char *title = tr(recompiling ? "Recompiling the game" : "Setting up the game files");
                    const char *const notes[] = {tr("This only needs to be done once and may take a while.")};
                    int nnotes = recompiling ? 1 : 0;
                    float tfs = g_font_menu->FontSize * 0.75f, sfs = g_font_small->FontSize * 0.85f;
                    ImVec2 ts = g_font_menu->CalcTextSizeA(tfs, FLT_MAX, 0, title);
                    float line_h = g_font_small->CalcTextSizeA(sfs, FLT_MAX, 0, "A").y;
                    float pw = fminf(ds.x * 0.6f, 900 * sc), bar_y = 36 * sc + ts.y + 30 * sc;
                    for (int i = 0; i < nnotes; i++)  // (wide enough for its text, within the window)
                        pw = fmaxf(pw, g_font_small->CalcTextSizeA(sfs, FLT_MAX, 0, notes[i]).x + 96 * sc);
                    pw = fminf(fmaxf(pw, ts.x + 96 * sc), ds.x - 32 * sc);
                    float ph = bar_y + 24 * sc + 26 * sc + line_h + (nnotes ? 14 * sc + nnotes * line_h : 0) + 40 * sc;
                    ImVec2 a(o.x + (ds.x - pw) * 0.5f, o.y + (ds.y - ph) * 0.5f), b(a.x + pw, a.y + ph);
                    fg->AddRectFilled(a, b, IM_COL32(15, 23, 20, 250), 14 * sc);
                    fg->AddRect(a, b, IM_COL32(236, 194, 84, 140), 14 * sc, 0, 1.5f * sc);
                    fg->AddText(g_font_menu, tfs, ImVec2((a.x + b.x - ts.x) * 0.5f, a.y + 36 * sc), IM_COL32(236, 194, 84, 255), title);
                    ImVec2 ba(a.x + 48 * sc, a.y + bar_y), bb(b.x - 48 * sc, a.y + bar_y + 24 * sc);
                    fg->AddRectFilled(ba, bb, IM_COL32(255, 255, 255, 25), 12 * sc);
                    if (f > 0) fg->AddRectFilled(ba, ImVec2(ba.x + (bb.x - ba.x) * f, bb.y), IM_COL32(236, 194, 84, 255), 12 * sc);
                    char line[200];
                    snprintf(line, sizeof line, "%s   %d%%", tr(test_busy ? "Setting up the game files..." : job.c_str()),
                             (int)(f * 100));
                    ImVec2 ls = g_font_small->CalcTextSizeA(sfs, FLT_MAX, 0, line);
                    fg->AddText(g_font_small, sfs, ImVec2((a.x + b.x - ls.x) * 0.5f, bb.y + 26 * sc), IM_COL32(220, 216, 205, 255), line);
                    for (int i = 0; i < nnotes; i++) {
                        ImVec2 ns = g_font_small->CalcTextSizeA(sfs, FLT_MAX, 0, notes[i]);
                        fg->AddText(g_font_small, sfs, ImVec2((a.x + b.x - ns.x) * 0.5f, bb.y + 26 * sc + (i + 1) * line_h + 14 * sc),
                                    IM_COL32(150, 148, 140, 255), notes[i]);
                    }
                }
            }

            // status (lower left) and version (lower right) - not under the Settings / Game Files windows
            if (page == MAIN) {
            ImGui::PushFont(g_font_small);
#ifdef __ANDROID__
            ImGui::SetCursorPos(ImVec2(x0, ds.y - home_footer_h(hc)));
#else
            ImGui::SetCursorPos(ImVec2(x0, ds.y - 118 * s));
#endif
            if (status.empty()) {
#ifdef __ANDROID__
                const bool damaged = romfs_damaged(g_root);  // (romfs_check at setup: in place of "ready", in orange)
                if (damaged)
                    ImGui::TextColored(ImVec4(1, 0.72f, 0.4f, 1), "!  %s",
                                       tr("Game files damaged or changed: if the game crashes, dump it again"));
                if (!damaged)
#endif
                {  // a drawn check mark (the Switch font has no ✓)
                    ImVec2 p = ImGui::GetCursorScreenPos();
                    float u = ImGui::GetTextLineHeight();
                    ImU32 g = IM_COL32(140, 230, 140, 255);
                    ImGui::GetWindowDrawList()->AddLine(ImVec2(p.x + u * 0.1f, p.y + u * 0.55f), ImVec2(p.x + u * 0.35f, p.y + u * 0.8f), g, u * 0.12f);
                    ImGui::GetWindowDrawList()->AddLine(ImVec2(p.x + u * 0.35f, p.y + u * 0.8f), ImVec2(p.x + u * 0.85f, p.y + u * 0.2f), g, u * 0.12f);
                    ImGui::SetCursorPosX(x0 + u * 1.3f);
                }
#ifdef __ANDROID__
                if (!damaged)
#endif
                ImGui::TextColored(ImVec4(0.45f, 0.95f, 0.55f, 1), "%s", tr("Game files ready."));
                ImGui::SetCursorPosX(x0);
                static std::string version_label;  // (the copied files' release, "1.0.1": read again when they change)
                static long long label_of = -1;
                struct stat npdm;
                long long key = stat((g_root + "/exefs/main.npdm").c_str(), &npdm) == 0
                                    ? (long long)npdm.st_mtime * 4096 + (long long)npdm.st_size : -2;
#ifdef __ANDROID__
                key = key * 64 + g_version_epoch;  // (another release put in play: read again)
#endif
                if (key != label_of) {
                    label_of = key;
                    char label[32];
                    const char *v = game_release_label((g_root + "/exefs").c_str(), label, sizeof label);
                    version_label = v ? v : "?";
                }
#ifdef __ANDROID__
                if (g_prep_running.load()) {  // (shader preparation, in place of the version line meanwhile)
                    int d = g_prep_done.load(), t = g_prep_total.load();
                    ImGui::TextColored(ImVec4(0.98f, 0.85f, 0.45f, 1), "%s %d%%%s", tr("Preparing shaders:"),
                                       t > 0 ? (int)((long long)d * 100 / t) : 0,
                                       g_play_after_prep ? tr(" - the game starts when done (PLAY again: now)") : "");
                } else
#endif
                ImGui::TextColored(ImVec4(0.66f, 0.76f, 0.98f, 1), "Nintendo Switch  \xc2\xb7  v%s", version_label.c_str());
            } else {
                ImGui::TextColored(ImVec4(1, 0.72f, 0.4f, 1), "!  %s", tr(busy ? "Setting up the game files..." : status.c_str()));
                ImGui::SetCursorPosX(x0);
                ImGui::TextDisabled("%s", tr("Set up the game files to play."));
            }
            if (const char *f = getenv("LARECOMP_LAUNCHER_FONT")) {  // (test) which typeface this window shows
                const char *b = strrchr(f, '/');
                ImGui::GetWindowDrawList()->AddText(ImVec2(ImGui::GetWindowPos().x + 20 * s, ImGui::GetWindowPos().y + 16 * s),
                                                    IM_COL32(255, 255, 255, 255), b ? b + 1 : f);
            }
#ifdef __ANDROID__
            if (page == MAIN) {  // the project's Discord server (discord_button.h), at the top right across from the brand
                                 // (drawn after the cards: they keep the controller's first focus)
                float dh = 40 * hc.R, fs = 17 * hc.R;
                ImVec2 dsz = discord_size(g_font_small, fs, dh, hc.R), wp = ImGui::GetWindowPos();
                if (discord_button(ImVec2(wp.x + ds.x - 44 * hc.R - dsz.x, wp.y + 38 * hc.R), g_font_small, fs, dh, hc.R))
                    SDL_OpenURL(DISCORD_INVITE);
            }
#endif
            {  // version, and a newer release when the update check found one (lower right). The background is
               // always the title movie's still: bright clouds here, under a shadow banner from the right
                ImDrawList *dl = ImGui::GetWindowDrawList();
                ImFont *font = ImGui::GetFont();
                float fs = ImGui::GetFontSize(), right = ImGui::GetWindowPos().x + ds.x - 60 * s;
                auto text = [&](ImVec2 p, float size, ImU32 col, const char *t, bool bold) {
                    for (float d : {2.5f, 1.5f, 0.8f}) dl->AddText(font, size, ImVec2(p.x + d * s, p.y + d * s), IM_COL32(4, 8, 30, 150), t);
                    dl->AddText(font, size, p, col, t);
                    if (bold) dl->AddText(font, size, ImVec2(p.x + 0.7f * s, p.y), col, t);
                };
#ifdef __ANDROID__
#ifdef LAS_APP_VERSION
                std::string ver = "v" LAS_APP_VERSION;  // (this app's versionName: build.gradle.kts)
#else
                std::string ver;  // (the PC version's label: not this app's)
#endif
#else
                std::string ver = tag_label(LARECOMP_VERSION, true);
#endif
                float vs = fs * 1.4f, y = ImGui::GetWindowPos().y + ds.y - 134 * s;
                ImVec2 vsz = font->CalcTextSizeA(vs, FLT_MAX, 0, ver.c_str());
                text(ImVec2(right - vsz.x, y), vs, IM_COL32(255, 255, 255, 255), ver.c_str(), false);
                pthread_mutex_lock(&g_update_lock);
                std::string upd = g_update_tag;
                pthread_mutex_unlock(&g_update_lock);
                if (!upd.empty()) {
                    const char *arrow = font->FindGlyphNoFallback(0x2192) ? " \xe2\x86\x92" : " \xe2\x96\xb8";
                    std::string pre = "Update available!  ", link = "DOWNLOAD " + tag_label(upd, false) + arrow;
                    float wp = font->CalcTextSizeA(fs, FLT_MAX, 0, pre.c_str()).x;
                    ImVec2 lsz = font->CalcTextSizeA(fs, FLT_MAX, 0, link.c_str());
                    ImVec2 lp(right - lsz.x, y + vsz.y + 2 * s);
                    text(ImVec2(lp.x - wp, lp.y), fs, IM_COL32(200, 214, 250, 255), pre.c_str(), false);
                    ImGui::SetCursorScreenPos(lp);
                    bool click = ImGui::InvisibleButton("update", lsz);
                    bool hover = ImGui::IsItemHovered();
                    // the menu's hover colours (yellow to orange), lighter while the link itself is hovered
                    ImU32 col = hover ? IM_COL32(255, 238, 150, 255) : IM_COL32(255, 214, 64, 255);
                    ImU32 col_b = hover ? IM_COL32(255, 196, 110, 255) : IM_COL32(255, 160, 50, 255);
                    text_fx(dl, font, fs, lp, col, col_b, link.c_str(), 1.5f * s);
                    text_fx(dl, font, fs, ImVec2(lp.x + 0.7f * s, lp.y), col, col_b, link.c_str(), 0);  // (faux bold)
                    if (hover) {
                        dl->AddLine(ImVec2(lp.x, lp.y + lsz.y), ImVec2(lp.x + lsz.x, lp.y + lsz.y), col, 1.5f * s);
                        ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
                    }
                    if (click) SDL_OpenURL((RELEASE_PAGE + upd).c_str());
                }
            }
            ImGui::PopFont();
            }
            ImGui::End();
            ImGui::PopStyleColor();
            osk_draw(g_font_menu, s * 0.7f);  // (a text field activated with the controller)
            typed_before = ui_text_busy();

            ImGui::Render();
#ifdef __APPLE__
            ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cb, enc);
            [enc endEncoding];
            id<MTLTexture> shot = nil;
            if (shot_at && ++frame == shot_at) {
                MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:drawable.texture.pixelFormat
                                             width:drawable.texture.width height:drawable.texture.height mipmapped:NO];
                td.storageMode = MTLStorageModeShared;
                shot = [dev newTextureWithDescriptor:td];
                id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                [bl copyFromTexture:drawable.texture toTexture:shot];
                [bl endEncoding];
            }
            [cb presentDrawable:drawable];
            [cb commit];
            if (shot) {
                [cb waitUntilCompleted];
                save_png(shot, getenv("LARECOMP_SHOT_PATH") ? getenv("LARECOMP_SHOT_PATH") : "build/launcher.png");
                exit(0);
            }
#else
            ImGui_ImplVulkan_RenderDrawData(ImGui::GetDrawData(), (VkCommandBuffer)vk_frame_cmd());
            bool shot = shot_at && ++frame == shot_at;
            vk_frame_end(shot ? getenv("LARECOMP_SHOT_PATH") ? getenv("LARECOMP_SHOT_PATH") : "build/launcher.png" : NULL);
            if (shot) exit(0);
#endif
        }
#ifdef __ANDROID__
        // PLAY while the shaders are being prepared: the game starts once they are (the progress line says how far);
        // PLAY again: now - what isn't built yet is built at first use, as before, and the next start prepares again
        if (play && g_prep_running.load()) {
            if (g_play_after_prep) g_prep_cancel = 1;
            else play = false, g_play_after_prep = true;
        }
        if (g_play_after_prep && !g_prep_running.load()) g_play_after_prep = false, play = true;
#endif
    }
    // play: remember the choice, hand the window to the game
    snprintf(g_settings.rando_seed, sizeof g_settings.rando_seed, "%s", choice ? choices[choice].c_str() : "");
    settings_save();
#ifdef __APPLE__
    ImGui_ImplMetal_Shutdown();
#else
    vk_imgui_backend_shutdown();
#endif
    ImGui_ImplSDL3_Shutdown();
    ImGui::DestroyContext(ctx);
    ImGui::SetCurrentContext(prev_ctx);
    g_bg = 0;
    g_start_screen = 0;
}
