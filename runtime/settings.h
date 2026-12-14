// User settings (larecomp.ini next to the executable's working directory), edited from the in-game menu.
#pragma once
#include <stdbool.h>

enum { ASPECT_UNLOCKED = 0, ASPECT_ORIGINAL = 1 };
enum { RES_MATCH = 0, /* 1..8 = 1x..8x */ RES_DYNAMIC = 9, RES_Q75 = 10, RES_Q25 = 11, RES_Q50 = 12,
       RES_X125 = 13, RES_X150 = 14 /* Android: 1.25x / 1.5x (from LASRecomp-Android-Plus) */ };
// (11 was 67% of the display: larecomp.ini "67%" now loads as RES_Q75)
enum { UPSCALE_BILINEAR = 0, UPSCALE_METALFX = 1 /* macOS */, UPSCALE_FSR1 = 2 /* Windows: AMD FSR 1 */,
       UPSCALE_SGSR1 = 3 /* Android: Qualcomm Snapdragon Game Super Resolution 1 */,
       UPSCALE_NEAREST = 4, UPSCALE_BICUBIC = 5 /* Android: the present's own sampling (nvn/vulkan/exec.c vk_present_draw) */ };
#ifdef __APPLE__
#define UPSCALE_SHARP UPSCALE_METALFX  // each OS's non-bilinear upscaler (the default)
#else
#define UPSCALE_SHARP UPSCALE_FSR1
#endif
enum { AA_OFF = 0, AA_SMAA = 1 };
enum { PROMPTS_AUTO = 0, PROMPTS_NINTENDO = 1, PROMPTS_XBOX = 2, PROMPTS_PLAYSTATION = 3 };
enum { CHAOS_LETTERS_OFF = 0, CHAOS_LETTERS_EXPLORED = 1, CHAOS_LETTERS_MAP = 2 /* explored, all with the Map */ };
// System language served to the game (runtime/services/am.c GetDesiredLanguage, services/hid_set.c GetLanguageCode):
// the game picks its text language from it, as it would from the Switch's own system setting. LANG_AUTO follows the
// host locale ($LC_ALL / $LC_MESSAGES / $LANG); the rest are the codes of the languages the game has text for.
enum { LANG_AUTO = 0, N_LANGUAGES = 12 };
extern const char *const g_language_codes[N_LANGUAGES];  // what the game is told: "ja", "en-US", "es", ...
extern const char *const g_language_names[N_LANGUAGES];  // for the menu ("Auto", "Japanese", ..., "Spanish")

typedef struct {
    int aspect;          // ASPECT_*: unlocked = fill the window (wider/taller views), original = 16:9 with bars
    bool fullscreen;
    int res_mode;        // RES_MATCH, 1..4 (N x the Switch's 1080p), RES_DYNAMIC, RES_Q75/50/25 (share of the display)
    int upscaler;        // UPSCALE_*: how a lower internal resolution reaches the window (MetalFX: macOS, FSR 1: Windows)
    int antialias;       // AA_*: anti-aliasing of the game image before it is scaled to the window
    float volume;        // master volume, 1 = 100%
    bool reverb;         // room reverb effect
    bool movie_audio;
    bool show_fps;
#ifdef __ANDROID__
    bool touch_controls;  // on-screen controls while no controller is connected (ui/touch_controls.mm)
    int fps_mode;         // 0: the game's own choice (30 / 60, the frame pacer), 1: 30 fps, 2: 60 fps
                          // (what runs: fps_mode_now - 30 while the phone overheats, thermal_cap)
    bool thermal_cap;     // 60 fps drops to 30 while Android says the phone is too hot (hle/framepace.c)
    float stick_deadzone;       // a controller's sticks: a round dead zone (share of the travel, 0-0.4), rescaled past it
                                // (hle/input.c), for worn sticks that drift; 0: the game's own only
    float stick_anti_deadzone;  // 0-0.3: past the dead zone a controller's stick reads at least this much, for a game
                                // that ignores small stick movements; 0: off
    bool shader_int32;    // shader address math in 32-bit words even where the driver offers 64-bit (vulkan/exec.c)
    bool frame_gen;       // 60 on the screen from the game's 30: an in-between frame by reprojection (vulkan/framegen.c)
    bool frame_gen_flow;  // ... characters' own movement too, by block matching (experimental; framegen.c build_flow)
    bool frame_gen_120;   // ... with the display at 120 Hz: the game's 60 become 120 (off: 60 Hz, its 30 become 60)
    bool native_code;     // the game's own code on the CPU, no build of it (runtime/native.c); off by default
    bool files_in_place;  // a setup reads the picked romfs/ or romfs.bin where it is, no copy (services/fs.c); off by default
    int overlay_style;    // Show FPS's overlay (ui/perf_overlay.mm): 0 full, 1 compact (one line), 2 the frame rate alone
    float overlay_pos[2]; // its top left, a share of the screen, dragged there with a finger (negative: the corner)
    int overlay_scale;    // its size, 40-150 % (100: the other ports' 75 %, Swap2-Native's), and its opacity, 20-100 %
    int overlay_opacity;
    int overlay_bg;       // its panels' opacity, % (0-100; 0: the text alone, outlined in black), under overlay_opacity
    bool overlay_fps_color;  // the frame rate green / yellow / red against the rate aimed at (Frame rate); off: white
    bool rumble;          // the game's vibration on the controller (upstream's Rumble; hle/input.c)
    int rumble_strength;  // its intensity, percent (25 / 50 / 75 / 100)
    bool rumble_phone;    // ... on the phone's own motor when the controller shows Android none, or with no controller
    int overlay_items;    // what it shows: OVERLAY_* bits (an item switched off isn't drawn; the compact line: FPS,
                          // MEMORY and BATTERY)
#define OVERLAY_FPS 1      // frame rate and frame time, their graph and 48 s charts
#define OVERLAY_GPU 2      // the GPU's time a frame (and its clock, where the phone lets an app read it)
#define OVERLAY_CPU 4      // the CPU clusters' clock caps
#define OVERLAY_MEMORY 8   // the app's RAM (and its chart), the phone's free memory
#define OVERLAY_BATTERY 16 // temperatures and battery level
#define OVERLAY_THERMAL 32 // Android's thermal state
#define OVERLAY_ALL 63
#define OVERLAY_LOW1 64     // the 1% low (both styles); off by default - outside OVERLAY_ALL, so a saved 63 keeps it off
    char mods_off[512];   // the game mods turned off in the menu (runtime/mods.c), their folder names separated by '|'
    // Driver compatibility (the start screen's Saves & files tab, ui/launcher.mm), for GPUs where a Turnip path draws
    // wrong: read when the game starts (gpu_heap) or when the app starts (turnip_lrz, log_file). -1 Automatic: on for
    // the Adreno 8xx GPUs these paths were made on, off elsewhere (vulkan/device.c vk_adreno_8xx); 1 on, 0 off.
    int gpu_heap;         // Turnip: the game's memory mapped as GPU memory (vulkan/exec.c vk_heap_place); off: CPU copies
    int turnip_lrz;       // Turnip's low-resolution Z; off: TU_DEBUG=nolrz before the driver loads (vulkan/device.c)
    int present_fifo;     // the swapchain's present mode: 1 FIFO (each image waits for the screen), 0 MAILBOX; -1
                          // Automatic: FIFO on Adreno 7xx (with MAILBOX the picture froze for seconds while the game
                          // ran on), MAILBOX elsewhere (vulkan/device.c present_mode; LARECOMP_VK_PRESENT over it)
    bool log_file;        // the log in a file as well (platform/android.c), to send with a report
    char gpu_model[64];   // the GPU of the last start ("Adreno (TM) 830v1"): turnip_lrz's Automatic, before the driver
    char driver_env[256]; // the driver's own switches, NAME=value separated by spaces, ';' or a ',' before another NAME=
                          // (Turnip's TU_DEBUG, FD_DEV_FEATURES...): set when the app starts, before the driver loads
#define TOUCH_NCTL 12
    float touch_pos[TOUCH_NCTL][2];  // each on-screen control's place, a share of the screen (negative: default)
    float touch_scale, touch_opacity;
    bool touch_stick_fixed;  // the touch stick stays at its place (else its base comes to the thumb)
    bool touch_context;      // only the buttons the game uses now (B, R, L, X / Y once Link has their items; no ZL / ZR)
    bool touch_icons;        // the controls as blue bubbles with the game's item icons on them (else the island look)
    bool black_bars;         // the bars around a picture narrower than the screen plain black (else its blurred edges)
#endif
    bool dpad_move;      // the d-pad (and arrow keys) move Link like the stick
    bool move_360;       // analog movement in any direction (the game snaps the stick to 8): runtime/hle/qol.c
    bool blur_removal;   // no tilt-shift blur at the top / bottom of the screen
    bool hide_hero_icon; // no Hero Mode icon on the HUD
    bool mirror_mode;    // the world mirrored left to right (Gameplay tab): renderers + runtime/hle/input.c
    int language;        // LANG_AUTO or an index into g_language_codes: the game's text language
    int prompts;         // PROMPTS_*: button glyphs (auto = follow the controller SDL reports): runtime/nvn/texpatch.c
    bool inv_keys;       // randomizer: show every dungeon's keys on the pause menu's Items page
    bool tracker;        // randomizer: check tracker on the pause menu's Map page
    int chaos_letters;   // CHAOS_LETTERS_*: room-shuffle doorway letters on the dungeon map
    bool aspect_asked;   // the start screen's one-time "authentic 16:9 or unlocked?" question was answered
    bool menu_tip_seen;  // the start screen's one-time "how to open the menu" note was shown (first PLAY ever)
    // cheats (runtime/ui/cheats.mm), applied every frame while a save is loaded
    bool cheat_hearts;   // health kept full
    bool cheat_ammo;     // bombs / arrows / magic powder kept full (for the bags Link owns)
    bool cheat_rupees;   // rupees kept at 999
    bool cheat_hookshot; // hookshot latches onto any surface (Gameplay tab; runtime/hle/hookshot.c; seeds made with it: always)
    bool no_buff_drops;  // no Guardian Acorns / Pieces of Power (Gameplay tab; runtime/hle/qol.c; seeds made with it: always)
    // difficulty (runtime/ui/difficulty.mm)
    float diff_damage;   // damage taken multiplier (1 = normal)
    bool diff_ohko;      // any hit kills
    bool diff_hero;      // Hero Mode flag forced on in the loaded save (2x damage, no recovery hearts)
    // cosmetics (runtime/ui/cosmetics.mm; applied live by runtime/nvn/texpatch.c), never part of a seed
    int tunic;           // index into g_tunic_colours (0 = Default: the game's / the seed's own)
    int hearts;          // index into g_heart_colours (0 = Default red)
    char rando_seed[128];  // active randomizer seed (rando/<name>/), empty = vanilla
} Settings;

enum { N_TUNIC_COLOURS = 13, N_HEART_COLOURS = 9 };
extern const char *const g_tunic_colours[N_TUNIC_COLOURS];
extern const char *const g_heart_colours[N_HEART_COLOURS];

extern Settings g_settings;

void settings_load(void);
void settings_save(void);
// The language code to serve the game ("es", "en-US", ...): the setting, or the host locale for LANG_AUTO
const char *settings_language(void);
#ifdef __ANDROID__
const char *settings_game_language(void);  // settings_language as the game is told it (Chinese: zh-Hans / zh-Hant)
// The frame rate mode in effect (hle/framepace.c): g_settings.fps_mode, or 1 (30 fps) while the thermal cap holds 60
// fps down. What the pacer, the present and the resolution go by; the menu shows the setting.
int fps_mode_now(void);
bool framepace_thermal_capped(void);
void framepace_thermal_sample(int thermal, float headroom);  // (once a second, from the activity: platform/android.c)
#endif
// That code's name for the menu ("Spanish")
const char *settings_language_name(void);
// Android: the phone's language is Portuguese (the menus' own text: ui/i18n.mm). LARECOMP_HOST_LANG=pt|en (tests)
bool settings_host_portuguese(void);
// (Android) the phone's language among the menus' others: 0 none, 1 Spanish, 2 French, 3 German, 4 Italian, 5 Dutch
int settings_host_language(void);
