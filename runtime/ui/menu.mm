// In-game overlay menu built with Dear ImGui (Metal renderer on macOS, Vulkan elsewhere; input fed from SDL events).
//
// Threads: SDL events arrive on the main thread and are queued; the menu is laid out and drawn on the
// render thread inside backend_present, after the game image, into the same drawable.
#ifdef __APPLE__
#import <Metal/Metal.h>
#endif
#include <SDL3/SDL.h>
#include <math.h>
#include <pthread.h>
#include <atomic>
#include <vector>

#include "imgui.h"
#include "i18n.h"
#include "discord_button.h"
#include "option_rows.h"
#include "settings_theme.h"
#include "imgui_internal.h"  // (NavCursorVisible)
#include "osk.h"
#ifdef __APPLE__
#include "imgui_impl_metal.h"
#else
#include "imgui_impl_vulkan.h"
extern "C" bool vk_imgui_backend_init(void);  // runtime/nvn/vulkan/imgui_glue.cpp
#endif

extern "C" {
#include "../hle.h"
#include "../settings.h"
#include "menu.h"
void input_reset(void);
void save_editor_draw(float scale);  // save_editor.mm
extern "C" int game_in_play(void);  // hle/warp.c
void save_editor_on_open(void);
void rando_tab_draw(float scale);
bool warp_tab_draw(float scale);  // warp_tab.mm: true when a warp started
extern "C" void cheats_draw(float scale);  // cheats.mm
extern "C" void difficulty_draw(float scale);  // difficulty.mm
#ifdef __ANDROID__
void mods_tab_draw(float scale);  // mods_tab.mm
#endif
void controls_bindings_draw(float scale);  // controls_ui.mm
#include "../input_bind.h"
#include "../paths.h"
}

// ------------------------------------------------------------------ state shared with the main thread
static std::atomic<bool> g_open{false};
static std::atomic<bool> g_text_busy{false};  // a text field / the on-screen keyboard has the keys (render thread: ui_text_busy)
static std::atomic<bool> g_want_fullscreen_apply{false};

struct QEvent {
    enum { KEY, ANALOG, MOUSE_POS, MOUSE_BUTTON, WHEEL, TEXT } kind;
    ImGuiKey key;
    bool down;
    float value, x, y;
    int button;
    bool touch;
    char text[32];
};
static pthread_mutex_t q_lock = PTHREAD_MUTEX_INITIALIZER;
static std::vector<QEvent> q_events;
static float g_pixel_density = 1;
#ifdef __ANDROID__
float g_screen_dp = 0;  // the screen's density (Android: px a dp) and height in pixels, for ui/perf_overlay.mm
int g_screen_h_px = 0;
ImFont *g_overlay_font;  // the performance overlay's text: Android's Roboto, as Swap2-Native's (ui/perf_overlay.mm)
#endif

static void push(const QEvent &e) {
    pthread_mutex_lock(&q_lock);
    q_events.push_back(e);
    pthread_mutex_unlock(&q_lock);
}

bool menu_is_open(void) { return g_open.load(); }
#ifdef __ANDROID__
extern "C" bool touch_controls_visible(void);  // ui/touch_controls.mm
extern "C" void touch_controls_draw(ImVec2 display, ImFont *font);
#endif
static void set_open(bool open);
extern "C" void menu_test_open(void) {
    set_open(true);
    if (getenv("LARECOMP_MENU_TAB")) { extern int g_tab_request_ext; g_tab_request_ext = atoi(getenv("LARECOMP_MENU_TAB")); }
}

void menu_tabs_focus(bool first_tab);
#ifdef __ANDROID__
static void set_open(bool open);
extern "C" void menu_request_close(void) { set_open(false); }  // (ui/touch_controls.mm: editing the layout)
#endif
static void set_open(bool open) {
    if (open == g_open.load()) return;
    g_open.store(open);
    input_reset();  // nothing held while the menu had focus leaks into the game
    bind_capture_cancel();
    if (open) {
        save_editor_on_open();
        static bool opened;  // the controller's cursor: the first tab (Controls) the first time this session, later the
        menu_tabs_focus(!opened);  // selected one
        opened = true;
    }
    else { settings_save(); osk_cancel(); g_text_busy = false; }
}

static ImGuiKey key_from_scancode(SDL_Scancode sc) {
    switch (sc) {
    case SDL_SCANCODE_UP: return ImGuiKey_UpArrow;
    case SDL_SCANCODE_DOWN: return ImGuiKey_DownArrow;
    case SDL_SCANCODE_LEFT: return ImGuiKey_LeftArrow;
    case SDL_SCANCODE_RIGHT: return ImGuiKey_RightArrow;
    case SDL_SCANCODE_RETURN: return ImGuiKey_Enter;
    case SDL_SCANCODE_KP_ENTER: return ImGuiKey_KeypadEnter;
    case SDL_SCANCODE_SPACE: return ImGuiKey_Space;
    case SDL_SCANCODE_TAB: return ImGuiKey_Tab;
    case SDL_SCANCODE_BACKSPACE: return ImGuiKey_Backspace;
    case SDL_SCANCODE_DELETE: return ImGuiKey_Delete;
    case SDL_SCANCODE_HOME: return ImGuiKey_Home;
    case SDL_SCANCODE_END: return ImGuiKey_End;
    case SDL_SCANCODE_PAGEUP: return ImGuiKey_PageUp;
    case SDL_SCANCODE_PAGEDOWN: return ImGuiKey_PageDown;
    case SDL_SCANCODE_LSHIFT: return ImGuiKey_LeftShift;
    case SDL_SCANCODE_RSHIFT: return ImGuiKey_RightShift;
    case SDL_SCANCODE_LCTRL: return ImGuiKey_LeftCtrl;
    case SDL_SCANCODE_RCTRL: return ImGuiKey_RightCtrl;
    case SDL_SCANCODE_LGUI: return ImGuiKey_LeftSuper;
    case SDL_SCANCODE_RGUI: return ImGuiKey_RightSuper;
    case SDL_SCANCODE_A: return ImGuiKey_A;
    case SDL_SCANCODE_C: return ImGuiKey_C;
    case SDL_SCANCODE_V: return ImGuiKey_V;
    case SDL_SCANCODE_X: return ImGuiKey_X;
    case SDL_SCANCODE_Z: return ImGuiKey_Z;
    case SDL_SCANCODE_Q: return ImGuiKey_Q;  // previous tab
    case SDL_SCANCODE_E: return ImGuiKey_E;  // next tab
    default: return ImGuiKey_None;
    }
}

// Nintendo layout: the right face button (A) confirms, the bottom one (B) goes back.
static ImGuiKey key_from_pad(Uint8 b) {
    switch (b) {
    case SDL_GAMEPAD_BUTTON_EAST: return ImGuiKey_GamepadFaceDown;   // activate
    case SDL_GAMEPAD_BUTTON_SOUTH: return ImGuiKey_GamepadFaceRight; // cancel / back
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

// ---- software keyboard (runtime/hle/swkbd.c: the game's name entry etc.) --------------------------------------
// The game thread waits in menu_keyboard_run (re-presenting the last frame); this dialog takes the text: typed
// directly when the player last used a keyboard, an on-screen keyboard (d-pad + A, B deletes, Start / + OK) when
// they last used a controller.
static std::atomic<int> g_kbd{0};  // 1 open, 2 confirmed, 3 cancelled
static std::atomic<bool> g_last_pad{false};
static char g_kbd_text[96];
static int g_kbd_max = 8;
static bool capturing() { return g_open.load() || g_kbd.load() == 1; }
// The game's name limit counts characters as the console's keyboard does, in UTF-16 units (a character past U+FFFF
// takes two); the text is UTF-8. Cuts s after max_units of them, only between characters (a character left incomplete
// - a cut inside it, or bytes that are no character - goes too, with the rest), and returns how many units are left.
static int kbd_cut(char *s, int max_units) {
    int units = 0;
    for (unsigned char *p = (unsigned char *)s; *p;) {
        int n = *p < 0x80 ? 1 : *p >= 0xc2 && *p <= 0xdf ? 2 : *p >= 0xe0 && *p <= 0xef ? 3 : *p >= 0xf0 && *p <= 0xf4 ? 4 : 0;
        int i = 1;
        while (i < n && (p[i] & 0xc0) == 0x80) i++;
        if (i == n && n > 2 && ((*p == 0xe0 && p[1] < 0xa0) || (*p == 0xed && p[1] > 0x9f) || (*p == 0xf0 && p[1] < 0x90) ||
                                (*p == 0xf4 && p[1] > 0x8f)))
            n = 0;  // (overlong, a surrogate or past U+10FFFF: the game's UTF-8 conversion refuses those too)
        int u = n == 4 ? 2 : 1;
        if (!n || i < n || units + u > max_units) { *p = 0; break; }
        units += u, p += n;
    }
    return units;
}
// The game gets no input while this is true (runtime/hle/input.c): menu or name entry up.
extern "C" bool menu_input_captured(void) { return capturing(); }

bool menu_handle_event(const SDL_Event *e) {
    static bool back_down, start_down;
    if (g_open.load() && bind_capture_event(e)) return true;  // Controls tab waiting for a new binding: it takes the press
    if (e->type == SDL_EVENT_KEY_DOWN) g_last_pad = false;
    if (e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN) g_last_pad = true;
    if (g_kbd.load() == 1 && e->type == SDL_EVENT_KEY_DOWN && !e->key.repeat) {  // Enter confirms, Esc cancels
        if (e->key.scancode == SDL_SCANCODE_RETURN || e->key.scancode == SDL_SCANCODE_KP_ENTER) { g_kbd = 2; return true; }
        if (e->key.scancode == SDL_SCANCODE_ESCAPE) { g_kbd = 3; return true; }
    }
    if (g_kbd.load() == 1 && e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN && e->gbutton.button == SDL_GAMEPAD_BUTTON_START) {
        g_kbd = 2;
        return true;
    }
    // typing (a text field, the on-screen keyboard, the name entry): keys are text, not menu shortcuts
    bool typing = g_kbd.load() == 1 || (g_open.load() && g_text_busy.load());
    switch (e->type) {
    case SDL_EVENT_KEY_DOWN:
        if (!e->key.repeat && (e->key.scancode == SDL_SCANCODE_F1 ||
                               (e->key.scancode == SDL_SCANCODE_ESCAPE && !g_open.load()))) {
            if (!typing) set_open(!g_open.load());  // (Esc with the menu open goes to ImGui below: it cancels a field)
            return true;
        }
        if (!e->key.repeat && (e->key.scancode == SDL_SCANCODE_F11 ||
                               (e->key.scancode == SDL_SCANCODE_RETURN && (e->key.mod & (SDL_KMOD_ALT | SDL_KMOD_GUI))) ||
                               (e->key.scancode == SDL_SCANCODE_F && (e->key.mod & SDL_KMOD_GUI) && (e->key.mod & SDL_KMOD_CTRL)))) {
            g_settings.fullscreen = !g_settings.fullscreen;
            g_want_fullscreen_apply.store(true);
            settings_save();
            return true;
        }
        /* fallthrough */
    case SDL_EVENT_KEY_UP: {
        if (!capturing()) return false;
        bool down = e->type == SDL_EVENT_KEY_DOWN;
        if (down && e->key.scancode == SDL_SCANCODE_ESCAPE) {  // Esc: back out of popups, else close
            QEvent q = {};
            q.kind = QEvent::KEY; q.key = ImGuiKey_Escape; q.down = true; push(q);
            q.down = false; push(q);
            return true;
        }
        ImGuiKey k = key_from_scancode(e->key.scancode);
        if (k != ImGuiKey_None) { QEvent q = {}; q.kind = QEvent::KEY; q.key = k; q.down = down; push(q); }
        return true;
    }
    case SDL_EVENT_TEXT_INPUT:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::TEXT; strlcpy(q.text, e->text.text, sizeof q.text); push(q); }
        return true;
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN: case SDL_EVENT_GAMEPAD_BUTTON_UP: {
        bool down = e->type == SDL_EVENT_GAMEPAD_BUTTON_DOWN;
        if (e->gbutton.button == SDL_GAMEPAD_BUTTON_BACK) back_down = down;
        if (e->gbutton.button == SDL_GAMEPAD_BUTTON_START) start_down = down;
        if (down && !typing && ((back_down && start_down) || e->gbutton.button == SDL_GAMEPAD_BUTTON_GUIDE)) {
            set_open(!g_open.load());
            return true;
        }
        if (!capturing()) return false;
        ImGuiKey k = key_from_pad(e->gbutton.button);
        if (k != ImGuiKey_None) { QEvent q = {}; q.kind = QEvent::KEY; q.key = k; q.down = down; push(q); }
        return true;
    }
    case SDL_EVENT_GAMEPAD_AXIS_MOTION: {
        if (!capturing()) return false;
        float v = e->gaxis.value / 32767.0f;
        QEvent q = {};
        q.kind = QEvent::ANALOG;
        switch (e->gaxis.axis) {
        case SDL_GAMEPAD_AXIS_LEFTX:
            q.key = ImGuiKey_GamepadLStickLeft; q.value = v < -0.3f ? -v : 0; push(q);
            q.key = ImGuiKey_GamepadLStickRight; q.value = v > 0.3f ? v : 0; push(q);
            break;
        case SDL_GAMEPAD_AXIS_LEFTY:
            q.key = ImGuiKey_GamepadLStickUp; q.value = v < -0.3f ? -v : 0; push(q);
            q.key = ImGuiKey_GamepadLStickDown; q.value = v > 0.3f ? v : 0; push(q);
            break;
        case SDL_GAMEPAD_AXIS_LEFT_TRIGGER: q.key = ImGuiKey_GamepadL2; q.value = v; push(q); break;
        case SDL_GAMEPAD_AXIS_RIGHT_TRIGGER: q.key = ImGuiKey_GamepadR2; q.value = v; push(q); break;
        default: break;
        }
        return true;
    }
    case SDL_EVENT_MOUSE_MOTION:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::MOUSE_POS; q.touch = e->motion.which == SDL_TOUCH_MOUSEID; q.x = e->motion.x * g_pixel_density; q.y = e->motion.y * g_pixel_density; push(q); }
        return true;
    case SDL_EVENT_MOUSE_BUTTON_DOWN: case SDL_EVENT_MOUSE_BUTTON_UP:
        if (!capturing()) return false;
        {
            QEvent q = {};
            q.kind = QEvent::MOUSE_BUTTON;
            q.touch = e->button.which == SDL_TOUCH_MOUSEID;
            q.button = e->button.button == SDL_BUTTON_LEFT ? 0 : e->button.button == SDL_BUTTON_RIGHT ? 1 : 2;
            q.down = e->type == SDL_EVENT_MOUSE_BUTTON_DOWN;
            push(q);
        }
        return true;
    case SDL_EVENT_MOUSE_WHEEL:
        if (!capturing()) return false;
        { QEvent q = {}; q.kind = QEvent::WHEEL; q.x = e->wheel.x; q.y = e->wheel.y; push(q); }
        return true;
    default:
        return false;
    }
}

void menu_apply_window_requests(void *win) {
    SDL_Window *w = (SDL_Window *)win;
    g_pixel_density = SDL_GetWindowPixelDensity(w);
#ifdef __ANDROID__
    {  // (the performance overlay sizes itself in Android's dp, as the other ports' and Swap2-Native's: ui/perf_overlay.mm)
        int pw = 0, ph = 0;
        SDL_GetWindowSizeInPixels(w, &pw, &ph);
        g_screen_h_px = ph;
        g_screen_dp = SDL_GetDisplayContentScale(SDL_GetDisplayForWindow(w));
    }
#endif
    static bool text_input;
    bool want_text = capturing();
#ifdef __ANDROID__
    // With a controller, the in-app keyboard only: Android's own keyboard would open over it, and while it is up it
    // takes the controller's stick and d-pad (after naming Link the stick no longer moved him; buttons still worked)
    if (want_text && SDL_HasGamepad()) want_text = false;
    // ... and otherwise only while a text field is being typed in, without the in-app keyboard (the name entry has
    // it): with the menu merely open, Android's keyboard came up over it every time
    extern bool osk_is_open(void);
    if (want_text && (!g_text_busy.load() || osk_is_open())) want_text = false;
#endif
    if (want_text != text_input) {
        if (want_text) SDL_StartTextInput(w);
        else SDL_StopTextInput(w);
        text_input = want_text;
    }
    static bool first = true;
    if (first || g_want_fullscreen_apply.exchange(false)) {
        first = false;
#ifdef __ANDROID__
        SDL_SetWindowFullscreen(w, true);  // (always: there is no window to go back to)
#else
        SDL_SetWindowFullscreen(w, g_settings.fullscreen);
#endif
    }
}

// ------------------------------------------------------------------ render thread
static bool g_inited;
static ImGuiContext *g_ctx;  // ours: the start screen (back to it after a reboot) has its own context
static ImFont *g_font, *g_font_big;
static ImFont *g_menu_font, *g_menu_font_big;  // the menu window (Baloo 2); everything else keeps g_font
static int g_tab, g_tab_request = -2;  // (-2: no request; -1 is the Prelaunch tab)
static int g_focus_tab = -99;  // put the nav cursor on this tab next frame (-100: the selected one; -99: none)
static int g_focus_frames;

// The start screen's Settings opening: the controller's cursor starts on the first tab the first time in a session,
// later on the tab that's selected
void menu_tabs_focus(bool first_tab) { g_focus_tab = first_tab ? -1 : -100, g_focus_frames = 0; }
int g_tab_request_ext = -1;

static void style_init(void) {
    ImGuiStyle &s = ImGui::GetStyle();
    ImGui::StyleColorsDark();
    s.WindowRounding = 14; s.FrameRounding = 8; s.GrabRounding = 8; s.TabRounding = 8; s.ChildRounding = 10;
    s.WindowPadding = ImVec2(28, 24); s.FramePadding = ImVec2(14, 8); s.ItemSpacing = ImVec2(14, 12);
    s.WindowBorderSize = 0; s.ScrollbarSize = 18;
    ImVec4 *c = s.Colors;
    ImVec4 gold(0.93f, 0.76f, 0.33f, 1), gold_dim(0.62f, 0.49f, 0.20f, 1), green(0.15f, 0.36f, 0.25f, 1);
    c[ImGuiCol_WindowBg] = ImVec4(0.06f, 0.09f, 0.08f, 0.94f);
    c[ImGuiCol_ChildBg] = ImVec4(0.09f, 0.13f, 0.11f, 0.85f);
    c[ImGuiCol_PopupBg] = ImVec4(0.07f, 0.10f, 0.09f, 0.98f);
    c[ImGuiCol_Text] = ImVec4(0.96f, 0.94f, 0.88f, 1);
    c[ImGuiCol_TextDisabled] = ImVec4(0.62f, 0.64f, 0.58f, 1);
    c[ImGuiCol_FrameBg] = ImVec4(0.13f, 0.19f, 0.16f, 1);
    c[ImGuiCol_FrameBgHovered] = green;
    c[ImGuiCol_FrameBgActive] = ImVec4(0.19f, 0.45f, 0.31f, 1);
    c[ImGuiCol_Button] = ImVec4(0.14f, 0.22f, 0.18f, 1);
    c[ImGuiCol_ButtonHovered] = green;
    c[ImGuiCol_ButtonActive] = ImVec4(0.21f, 0.50f, 0.34f, 1);
    c[ImGuiCol_Header] = green;
    c[ImGuiCol_HeaderHovered] = ImVec4(0.19f, 0.45f, 0.31f, 1);
    c[ImGuiCol_HeaderActive] = ImVec4(0.21f, 0.50f, 0.34f, 1);
    c[ImGuiCol_Tab] = ImVec4(0.12f, 0.18f, 0.15f, 1);
    c[ImGuiCol_TabHovered] = green;
    c[ImGuiCol_TabSelected] = ImVec4(0.21f, 0.44f, 0.31f, 1);
    c[ImGuiCol_TabSelectedOverline] = gold;
    c[ImGuiCol_CheckMark] = gold;
    c[ImGuiCol_SliderGrab] = gold_dim;
    c[ImGuiCol_SliderGrabActive] = gold;
    c[ImGuiCol_NavCursor] = gold;
    c[ImGuiCol_Separator] = ImVec4(0.30f, 0.36f, 0.30f, 1);
    c[ImGuiCol_TitleBg] = c[ImGuiCol_TitleBgActive] = c[ImGuiCol_WindowBg];
}


#ifdef __APPLE__
static void init(id<MTLDevice> dev) {
#else
static void init(void) {
#endif
    IMGUI_CHECKVERSION();
    g_ctx = ImGui::CreateContext();
    ImGui::SetCurrentContext(g_ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard | ImGuiConfigFlags_NavEnableGamepad;
    io.BackendFlags |= ImGuiBackendFlags_HasGamepad;
    io.IniFilename = NULL;
    ImFontConfig cfg;
    cfg.OversampleH = 2;
    const char *paths[] = {"/System/Library/Fonts/Avenir Next.ttc", "/System/Library/Fonts/Helvetica.ttc",
                           "C:/Windows/Fonts/segoeui.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                           "/usr/share/fonts/TTF/DejaVuSans.ttf", "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf"};
    for (const char *p : paths) {
        if (FILE *f = fopen(p, "rb")) fclose(f);  // a missing file is an assertion in ImGui, not a NULL return
        else continue;
        if (!g_font) g_font = io.Fonts->AddFontFromFileTTF(p, 34, &cfg);
        if (g_font && !g_font_big) { ImFontConfig b = cfg; b.FontNo = 0; g_font_big = io.Fonts->AddFontFromFileTTF(p, 56, &b); }
    }
    // the menu window itself: Baloo 2 SemiBold, as on the start screen (shipped, OFL), at its Settings window's sizes; the
    // FPS counter, overlays and on-screen keyboard keep the fonts above
    char baloo[1024];
    if (const char *f = getenv("LARECOMP_MENU_FONT")) strlcpy(baloo, f, sizeof baloo);  // (test) another weight / face
    if (getenv("LARECOMP_MENU_FONT") || rt_resource("Baloo2-SemiBold.ttf", "third_party/fonts/Baloo2/Baloo2-SemiBold.ttf", baloo, sizeof baloo)) {
        g_menu_font = io.Fonts->AddFontFromFileTTF(baloo, 39, &cfg);
        g_menu_font_big = io.Fonts->AddFontFromFileTTF(baloo, 72, &cfg);
    }
#ifdef __ANDROID__
    for (const char *p : {"/system/fonts/RobotoStatic-Regular.ttf", "/system/fonts/Roboto-Regular.ttf"}) {
        if (FILE *f = fopen(p, "rb")) fclose(f);
        else continue;
        g_overlay_font = io.Fonts->AddFontFromFileTTF(p, 48, &cfg);
        break;
    }
#endif
    if (!g_font) g_font = io.Fonts->AddFontDefault();
    if (!g_font_big) g_font_big = g_font;
    if (!g_menu_font || !g_menu_font_big) g_menu_font = g_font, g_menu_font_big = g_font_big;
    style_init();
#ifdef __APPLE__
    ImGui_ImplMetal_Init(dev);
#else
    vk_imgui_backend_init();
#endif
    g_inited = true;
}

static void drain_events(ImGuiIO &io) {
    pthread_mutex_lock(&q_lock);
    std::vector<QEvent> ev;
    ev.swap(q_events);
    pthread_mutex_unlock(&q_lock);
    for (const QEvent &q : ev) {
        switch (q.kind) {
        case QEvent::KEY:
#ifdef __ANDROID__
            // (ImGui takes a first controller press with its nav cursor hidden only to show it: A did nothing, the
            // d-pad's first step went nowhere - as on the start screen, launcher.mm launcher_pad_event)
            if (q.down && q.key >= ImGuiKey_GamepadStart && q.key <= ImGuiKey_GamepadR3) ImGui::SetNavCursorVisible(true);
#endif
            io.AddKeyEvent(q.key, q.down);
            break;
        case QEvent::ANALOG: io.AddKeyAnalogEvent(q.key, q.value > 0.1f, q.value); break;
        case QEvent::MOUSE_POS: io.AddMouseSourceEvent(q.touch ? ImGuiMouseSource_TouchScreen : ImGuiMouseSource_Mouse); io.AddMousePosEvent(q.x, q.y); break;
        case QEvent::MOUSE_BUTTON: io.AddMouseSourceEvent(q.touch ? ImGuiMouseSource_TouchScreen : ImGuiMouseSource_Mouse); io.AddMouseButtonEvent(q.button, q.down); break;
        case QEvent::WHEEL: io.AddMouseWheelEvent(q.x, q.y); break;
        case QEvent::TEXT: io.AddInputCharactersUTF8(q.text); break;
        }
    }
}

// Section header in the big font.
static void header(const char *t) {
    ImGui::PushFont(g_font_big);
    ImGui::TextColored(settings_title_color(), "%s", tr(t));
    ImGui::PopFont();
    ImGui::Separator();
    ImGui::Spacing();
}

static void hint(const char *t) {
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr(t));
    ImGui::PopTextWrapPos();
}

// A row with a label on the left and a choice of options on the right (dpad left/right cycles).
// reserve: room kept free right of the combo (a button on the same line)
static bool choice(const char *label, int *value, const char *const *names, int n, float reserve = 0) {
    ImGui::PushID(label);
    ImGui::AlignTextToFramePadding();
    ImGui::TextUnformatted(tr(label));
    ImGui::SameLine(ImGui::GetContentRegionAvail().x * 0.45f);
    bool changed = false;
    ImGui::SetNextItemWidth(reserve > 0 ? -reserve : -1);
    if (ImGui::BeginCombo("##c", tr(names[*value]))) {
        for (int i = 0; i < n; i++) {
            if (ImGui::Selectable(tr(names[i]), i == *value)) { *value = i; changed = true; }
            if (i == *value) ImGui::SetItemDefaultFocus();
        }
        ImGui::EndCombo();
    }
    if (ImGui::IsItemFocused() && !ImGui::IsPopupOpen("##c")) {
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight) || ImGui::IsKeyPressed(ImGuiKey_RightArrow)) {
            *value = (*value + 1) % n; changed = true;
        }
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft) || ImGui::IsKeyPressed(ImGuiKey_LeftArrow)) {
            *value = (*value + n - 1) % n; changed = true;
        }
    }
    ImGui::PopID();
    return changed;
}

static bool toggle(const char *label, bool *v) {
    const char *names[] = {"Off", "On"};
    int i = *v;
    bool ch = choice(label, &i, names, 2);
    *v = i;
    return ch;
}

extern "C" void renderer_get_scale(float *sx, float *sy);
extern "C" int input_pad_family(void);  // runtime/hle/input.c
extern "C" double output_scale_dynamic_factor(void);

static void tab_display(void) {
    float scale = ImGui::GetFontSize() / 34;
    opt_begin("##video", scale);
    opt_section("Display");
    const char *aspects[] = {"Unlocked", "Original 16:9"};
    opt_choice("Aspect ratio", &g_settings.aspect, aspects, 2, ASPECT_UNLOCKED,
               "Unlocked: the view fills the window, so wider (or taller) windows show more of the island - up to "
               "ultrawide; houses and dungeons keep their framing. Original 16:9: the game's own framing, with bars.");
#ifndef __ANDROID__  // (Android: always the whole screen)
    bool fs = g_settings.fullscreen;
    if (opt_toggle("Fullscreen", &fs, false, "Fills the screen. Also: F11, Alt+Enter or Cmd+Ctrl+F.")) {
        g_settings.fullscreen = fs;
        g_want_fullscreen_apply.store(true);
    }
#endif
    opt_toggle("Show FPS", &g_settings.show_fps, false, "Shows the frame rate in the top right corner.");
#ifdef __ANDROID__
    if (g_settings.show_fps) {  // (ui/perf_overlay.mm: its settings folded under one row)
        static bool overlay_open;
        opt_indent(1);
        if (opt_action("Overlay settings", overlay_open ? tr("Hide") : tr("Show"),
                       "The overlay's style, size, opacity and background, and what it shows. Double-tap the overlay "
                       "to switch full / compact / frame rate only; drag it to move it."))
            overlay_open = !overlay_open;
        if (overlay_open) {
            static const char *styles[] = {"Full", "Compact", "Frame rate only"};
            if (g_settings.overlay_style < 0 || g_settings.overlay_style > 2) g_settings.overlay_style = 0;
            opt_choice("Overlay style", &g_settings.overlay_style, styles, 3, 0,
                       "Full: the GPU, frame rate and frame time with 48 s charts, CPU clock caps, temperatures, battery, "
                       "free memory and thermal state. Compact: one line - frame rate, frame time, RAM and temperatures, "
                       "each of them can be hidden below. Frame rate only: just the number. Double-tap the overlay to "
                       "switch; drag it to move it.");
            if (g_settings.overlay_scale < 40 || g_settings.overlay_scale > 150) g_settings.overlay_scale = 100;
            if (g_settings.overlay_opacity < 20 || g_settings.overlay_opacity > 100) g_settings.overlay_opacity = 100;
            opt_int("Overlay size", &g_settings.overlay_scale, 40, 150, 5, 100, "%d%%", "How big the overlay is.");
            opt_int("Overlay opacity", &g_settings.overlay_opacity, 20, 100, 5, 100, "%d%%",
                    "How see-through the overlay is: lower lets more of the game show through.");
            if (g_settings.overlay_bg < 0 || g_settings.overlay_bg > 100) g_settings.overlay_bg = 100;
            opt_int("Overlay background", &g_settings.overlay_bg, 0, 100, 10, 100, "%d%%",
                    "The panel behind the text: 0% leaves the text alone over the game, with a dark outline to keep it "
                    "readable. The opacity above still applies to all of it.");
            opt_toggle("Color the frame rate", &g_settings.overlay_fps_color, true,
                       "The frame rate in green while it holds the rate chosen in Frame rate, yellow a little below it, "
                       "red well below it.");
            static const struct { int bit; const char *label, *desc; } items[] = {
                {OVERLAY_FPS, "Frame rate and frame time", "The game's frames a second and the time of one; with frame "
                                                           "generation, the game's > the shown rate."},
                {OVERLAY_THERMAL, "Thermal state", "Android's thermal state, T: 0 (none) to 6 (shutdown): how much the "
                                                   "phone is holding back for heat."},
                {OVERLAY_GPU, "GPU time", "The GPU's time for one frame, and its clock where the phone lets an app read it."},
                {OVERLAY_CPU, "CPU clock caps", "Each CPU cluster's current top clock against its highest."},
                {OVERLAY_BATTERY, "Battery and temperatures", "The SoC's and the battery's temperature, and the battery's "
                                                              "level."},
                {OVERLAY_MEMORY, "Memory", "The game's memory (and its chart) and the phone's free memory."},
            };
            if (g_settings.overlay_style != 2)  // (the full style's six, the compact line's three; the frame rate alone: none)
                for (const auto &it : items) {
                    if (g_settings.overlay_style == 1 && !(it.bit & (OVERLAY_FPS | OVERLAY_MEMORY | OVERLAY_BATTERY)))
                        continue;
                    bool on = (g_settings.overlay_items & it.bit) != 0;
                    if (opt_toggle(it.label, &on, true, it.desc))
                        g_settings.overlay_items = on ? g_settings.overlay_items | it.bit : g_settings.overlay_items & ~it.bit;
                }
            if (g_settings.overlay_style != 2) {  // (both styles - the compact line shows it after the frame time - and
                                                  // off by default: settings.h)
                bool on = (g_settings.overlay_items & OVERLAY_LOW1) != 0;
                if (opt_toggle("1% Low", &on, false,
                               "The frame rate of the slowest 1% of the game's frames over the last 10 s: it drops with "
                               "the stutters a steady average hides. Shows -- until 100 frames; starts over after the "
                               "menu, the background or a restart."))
                    g_settings.overlay_items = on ? g_settings.overlay_items | OVERLAY_LOW1 : g_settings.overlay_items & ~OVERLAY_LOW1;
            }
        }
        opt_indent(-1);
    }
    opt_toggle("Touch controls", &g_settings.touch_controls, false,
               "On-screen buttons and stick while no controller is connected. The back button opens this menu.");
    {   // (vulkan/device.c bars_backdrop; from LASRecomp-Android-Plus)
        static const char *barn[] = {"Blurred picture", "Black"};
        int v = g_settings.black_bars ? 1 : 0;
        if (opt_choice("Side bars", &v, barn, 2, 0,
                       "What fills the screen around a picture narrower (or taller) than it - movies, menus, the file "
                       "select, Original 16:9: the picture's own edges, blurred and dimmed, or plain black."))
            g_settings.black_bars = v != 0;
    }
    {
        static const char *fr[] = {"Auto (30 / 60)", "30 fps", "60 fps"};
#ifdef __ANDROID__
        opt_choice("Frame rate", &g_settings.fps_mode, fr, 3, 1,
                   "The game runs in steps of a 60 Hz clock: at 60 fps one step per frame, at 30 fps two. Auto: the "
                   "game picks, as on the Switch, and drops to 30 where 60 doesn't fit. 30 fps: targets a fixed 30; "
                   "actual performance depends on your device and settings. "
                   "60 fps: always 60 - where a frame takes longer, the game runs in slow motion (it can't run above "
                   "60: it would speed up).");
        if (g_settings.fps_mode == 2)  // (hle/framepace.c fps_mode_now)
            opt_toggle("30 fps when the phone overheats", &g_settings.thermal_cap, true,
                       framepace_thermal_capped()
                           ? "On now: Android says the phone is too hot, so the game runs at 30 fps until it has cooled for 30 "
                             "seconds, then at 60 again."
                           : "While Android says the phone is too hot (its thermal status, or the heat it expects in the next "
                             "seconds), 30 fps instead of a frame rate that jumps as the clocks drop; 60 again once it has "
                             "cooled for 30 seconds.");
#else
        opt_choice("Frame rate", &g_settings.fps_mode, fr, 3, 0,
                   "The game runs in steps of a 60 Hz clock: at 60 fps one step per frame, at 30 fps two. Auto: the "
                   "game picks, as on the Switch, and drops to 30 where 60 doesn't fit. 30 fps: always 30, steady. "
                   "60 fps: always 60 - where a frame takes longer, the game runs in slow motion (it can't run above "
                   "60: it would speed up).");
#endif
    }
#endif

    opt_section("Rendering");
    // display order -> RES_* (the ini / enum order predates the menu order)
    // (up to 4x: 7680 x 4320, 8K - more only ran out of GPU memory, and sat next to 75% in the list)
    // (Match display in the middle: left from it 75% / 50% / 25%, right Dynamic then 1x-4x; user 2026-10-11)
#ifdef __ANDROID__  // (3x / 4x: 4K / 8K, beyond a phone)
    static const char *res[] = {"25%", "50%", "75%", "Match display", "Dynamic", "1x", "1.25x", "1.5x", "2x"};
    static const int res_mode[] = {RES_Q25, RES_Q50, RES_Q75, RES_MATCH, RES_DYNAMIC, 1, RES_X125, RES_X150, 2};
    enum { RES_DEFAULT_AT = 1 };
#else
    static const char *res[] = {"25%", "50%", "75%", "Match display", "Dynamic", "1x", "2x", "3x", "4x"};
    static const int res_mode[] = {RES_Q25, RES_Q50, RES_Q75, RES_MATCH, RES_DYNAMIC, 1, 2, 3, 4};
    enum { RES_DEFAULT_AT = 3 };
#endif
    enum { RES_MATCH_AT = 3 };
    enum { NRES = sizeof res_mode / sizeof res_mode[0] };
    {
        int ri = RES_MATCH_AT;
        for (int i = 0; i < NRES; i++) if (res_mode[i] == g_settings.res_mode) ri = i;
        float sx, sy;
        renderer_get_scale(&sx, &sy);
        char d[700];
        int n = snprintf(d, sizeof d, tr("How sharp the 3D image is. Match display: your screen's own resolution. Dynamic: "
                                      "as sharp as your GPU keeps at full speed. 1x-4x: the Switch's 1080p times that. "
                                      "75%% / 50%% / 25%%: a share of the display, for slower machines.\n\nRendering at "
                                      "%.0f x %.0f."), 1920.0 * sx, 1080.0 * sy);
        if (g_settings.res_mode == RES_DYNAMIC)
            snprintf(d + n, sizeof d - n, tr(" Dynamic: %.0f%% of the display right now."), output_scale_dynamic_factor() * 100);
        if (opt_choice("Internal resolution", &ri, res, NRES, RES_DEFAULT_AT, d, false)) g_settings.res_mode = res_mode[ri];
    }
    {   // each OS's own upscaler next to bilinear (UPSCALE_SHARP: MetalFX on macOS, AMD FSR 1 on Windows)
#ifdef __APPLE__
        static const char *ups[] = {"Bilinear", "MetalFX"};
        const char *ud = "How the image is scaled up to the window when it renders at a lower resolution. MetalFX: Apple's "
                         "upscaler, sharper. Bilinear: plain and soft.";
#else
        static const char *ups[] = {"Bilinear", "AMD FSR 1"};
        const char *ud = "How the image is scaled up to the window when it renders at a lower resolution. AMD FSR 1: "
                         "edge-aware upscaling and sharpening, sharper. Bilinear: plain and soft.";
#endif
#ifdef __ANDROID__  // (+ Qualcomm's Snapdragon GSR 1: one pass, made for phones - exec.c post_process)
        // (+ Nearest neighbor and Bicubic: the present's own sampling, exec.c vk_present_draw)
        static const char *ups_a[] = {"Nearest neighbor", "Bilinear", "Bicubic", "AMD FSR 1", "Snapdragon GSR 1"};
        static const int ups_mode[] = {UPSCALE_NEAREST, UPSCALE_BILINEAR, UPSCALE_BICUBIC, UPSCALE_FSR1, UPSCALE_SGSR1};
        ud = "How the image is scaled up to the window when it renders at a lower resolution. Nearest neighbor: each "
             "pixel just made bigger, blocky. Bilinear: plain and soft. Bicubic: a little sharper than bilinear, but heavier "
             "on the GPU (about 9 ms a frame on a Mali-G68). AMD FSR 1: edge-aware upscaling and sharpening, sharper. Snapdragon GSR 1: "
             "Qualcomm's upscaler made for phones, in a single pass - sharp edges, lighter on the GPU.";
        int ui = 3;  // (AMD FSR 1: anything else)
        for (int i = 0; i < 5; i++)
            if (g_settings.upscaler == ups_mode[i]) ui = i;
#else
        int ui = g_settings.upscaler == UPSCALE_BILINEAR ? 0 : 1;
#endif
        char udm[1024];
        if (g_settings.res_mode == RES_MATCH) {  // (renders at the window's size: nothing to scale up)
            snprintf(udm, sizeof udm, tr("%s\n\nNot used at Match display: the game already renders at your display's resolution."), tr(ud));
            ud = udm;
            opt_disable_next();
        }
#ifdef __ANDROID__
        if (opt_choice("Upscaler", &ui, ups_a, 5, 3, ud)) g_settings.upscaler = ups_mode[ui];
#else
        if (opt_choice("Upscaler", &ui, ups, 2, 1, ud)) g_settings.upscaler = ui ? UPSCALE_SHARP : UPSCALE_BILINEAR;
#endif
    }
    static const char *aa[] = {"Off", "SMAA"};
    opt_choice("Anti-aliasing", &g_settings.antialias, aa, 2, AA_OFF,
               "Smooths jagged edges of the game image before it is scaled to the window. SMAA: finds the edges and "
               "blends only along them, so textures stay sharp. Most useful at a lower internal resolution.");
#ifdef __ANDROID__
    opt_toggle("32-bit shader math", &g_settings.shader_int32, false,
               "Translates the game's shaders with 32-bit address math, the path used for drivers without 64-bit "
               "integers. Try it if lighting, grass or text are missing or wrong on your GPU. Applies to shaders "
               "translated from now on: restart the app for all of them.");
    opt_toggle("Frame generation", &g_settings.frame_gen, false,
               "In-between frames made from the picture, the scene's depth and the camera's movement, shown between the "
               "game's own: its 30 fps become 60, or with 120 Hz on, its 60 become 120. Characters' own movement stays "
               "at the game's rate unless Objects' own movement is on. Pauses by itself when the game can't hold its "
               "frame rate. Takes effect at the next start of the app.");
    if (!g_settings.frame_gen) opt_disable_next();
    opt_toggle("120 Hz", &g_settings.frame_gen_120, false,
               "Asks for the display's fastest mode (on a 120 Hz screen): the game's 60 fps become 120, and its 30 "
               "become 120 too, with three in-between frames - heavier on the GPU. Off: the display at 60 Hz, the "
               "game's 30 become 60. Where the phone's own setting keeps the display faster (Settings > Display > "
               "Refresh rate), the in-between frames follow it.");
    if (!g_settings.frame_gen) opt_disable_next();
    opt_toggle("Objects' own movement", &g_settings.frame_gen_flow, false,
               "Experimental: the in-between frames also move characters and objects that moved on their own, found by "
               "comparing each frame with the one before. Costs some GPU time; off, they stay at the game's frame rate.");
#endif

    opt_section("Game");
    opt_toggle("Remove blur", &g_settings.blur_removal, false,
               "Turns off the tilt-shift blur at the top and bottom of the screen.");
    opt_toggle("Hide Hero Mode icon", &g_settings.hide_hero_icon, false,
               "Hides the Hero Mode emblem in the corner of the screen while playing a Hero Mode file.");
#ifdef __ANDROID__
    opt_toggle("Native game code (experimental)", &g_settings.native_code, false,
               "Runs the game's own code directly on the phone's CPU instead of the game code built at setup: no build "
               "needed. An experiment - report what goes wrong. Applies the next time the game starts.");
#endif
    opt_end();
}

// Cosmetics: tunic / heart colours, live (runtime/nvn/texpatch.c); never part of a seed
static void tab_cosmetics(void) {
    opt_begin("##cosmetics", ImGui::GetFontSize() / 34);
    opt_section("Colors");
#ifdef __ANDROID__
    opt_choice("Tunic color", &g_settings.tunic, g_tunic_colours, N_TUNIC_COLOURS, 0,
               "Link's tunic color. Default: the game's own.");
#else
    opt_choice("Tunic color", &g_settings.tunic, g_tunic_colours, N_TUNIC_COLOURS, 0,
               "Link's tunic color. Default: the game's own (or the randomizer seed's).");
#endif
    opt_choice("Heart color", &g_settings.hearts, g_heart_colours, N_HEART_COLOURS, 0,
               "The color of the hearts on the HUD.");
    if (opt_action("Random colors", "", "Picks a random tunic and heart color (any other color, Default included).")) {
        g_settings.tunic = (g_settings.tunic + 1 + rand() % (N_TUNIC_COLOURS - 1)) % N_TUNIC_COLOURS;
        g_settings.hearts = (g_settings.hearts + 1 + rand() % (N_HEART_COLOURS - 1)) % N_HEART_COLOURS;
    }
    opt_end();
}

static void tab_audio(void) {
    opt_begin("##audio", ImGui::GetFontSize() / 34);
    opt_section("Sound");
    float pct = roundf(g_settings.volume * 100);
    if (opt_slider("Volume", &pct, 0, 200, 5, 100, "%g%%",
                   "The game's volume. 100% is the game's own level; above it, louder."))
        g_settings.volume = pct / 100.0f;
    opt_toggle("Room reverb", &g_settings.reverb, true,
               "The game's echo in caves, dungeons and big rooms.");
    opt_toggle("Movie audio", &g_settings.movie_audio, true,
               "Sound in the game's movies (the opening and the ending). Applies the next time a movie starts.");
    opt_end();
}

// Quit: back to the start screen (in game: the game reboots to it) or out to the desktop. Each asks first (progress
// since the last save is lost); B / Esc or Cancel backs out.
extern "C" void rt_request_reboot(int kind);  // runtime/main.c (RT_REBOOT_TITLE = 2: the start screen)
static void tab_quit(float scale, bool in_game) {
    static int ask;  // 0: the two choices; 1: start screen?; 2: desktop?
    if (ask && (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) || ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
        ask = 0;
    const char *lost = in_game ? tr("\n\nProgress since your last save is lost.") : "";
    char d1[300], d2[300];
    snprintf(d1, sizeof d1, tr("Leaves the game and goes back to the LAS Recomp start screen.%s"), lost);
    snprintf(d2, sizeof d2, tr("Closes LAS Recomp.%s"), lost);
#ifdef __ANDROID__
    const char *quit_app = "Close app", *quit_app_yes = "Close app";
    const char *quit_start = "Return to start", *quit_start_yes = "Return to start";
#else
    const char *quit_app = "Quit to Desktop", *quit_app_yes = "Yes, quit to Desktop";
    const char *quit_start = "Quit to Start Screen", *quit_start_yes = "Yes, quit to Start Screen";
#endif
    opt_begin("##quit", scale);
    opt_section(ask ? "Confirm exit" : "Quit");
    if (!ask) {
        if (!in_game) opt_disable_next();  // (already on it)
        if (opt_action(quit_start, "", in_game ? d1 : "You're on the start screen.")) ask = 1;
        if (opt_action(quit_app, "", d2)) ask = 2;
    } else {
        if (opt_action(ask == 1 ? quit_start_yes : quit_app_yes, "", ask == 1 ? d1 : d2)) {
            settings_save();
            if (ask == 1) {
                rt_request_reboot(2);
                set_open(false);
            } else {
                SDL_Event q = {};
                q.type = SDL_EVENT_QUIT;
                SDL_PushEvent(&q);
            }
            ask = 0;
        }
        if (opt_action("Cancel", "", "Stays where you are.")) ask = 0;
    }
    opt_end();
}

#ifdef __ANDROID__
// Controls, as the other pages: one card per option (docs/ui/IMPLEMENTATION-SPEC.md) - the same settings, their
// hints as the cards' descriptions; the bindings / touch layout (controls_ui.mm) and the menu's keys in cards too
static void tab_about(void) {
    opt_begin("##controls", ImGui::GetFontSize() / 34);
    opt_section("Movement");
    opt_toggle("D-pad moves Link", &g_settings.dpad_move, false, "");
    opt_toggle("360-degree movement", &g_settings.move_360, false,
               "Link walks in the exact direction of the stick instead of snapping to 8 directions.");
    opt_section("Controller");  // (the game's vibration: hle/input.c input_rumble_poll; upstream's Rumble and Intensity)
    opt_toggle("Rumble", &g_settings.rumble, true, "The game's vibration on the controller's motors.");
    if (g_settings.rumble) {
        static const char *const pct[] = {"25%", "50%", "75%", "100%"};
        int i = g_settings.rumble_strength / 25 - 1;
        if (i < 0 || i > 3) i = 3;
        if (opt_choice("Intensity", &i, pct, 4, 3, "")) g_settings.rumble_strength = (i + 1) * 25;
        opt_toggle("Phone's motor when the controller has none", &g_settings.rumble_phone, false,
                   "Some controllers don't show their motors to Android, and handhelds' built-in controls vibrate through "
                   "the device's motor: this plays the rumble there instead (touch play too).");
    }
    {   // (hle/input.c recompute_pad: the controller's sticks; the touch stick keeps its own)
        static const char *const dzn[] = {"Off", "5%", "10%", "15%", "20%", "25%", "30%", "40%"};
        static const int dzv[] = {0, 5, 10, 15, 20, 25, 30, 40};
        int i = 0, v = (int)lroundf(g_settings.stick_deadzone * 100);
        for (int j = 0; j < 8; j++)
            if (abs(dzv[j] - v) < abs(dzv[i] - v)) i = j;
        if (opt_choice("Stick dead zone", &i, dzn, 8, 0,
                       "A stick held this close to the centre counts as centred, for worn sticks that move Link or the "
                       "camera on their own (drift). Off: only the game's own."))
            g_settings.stick_deadzone = dzv[i] / 100.0f;
        static const char *const adn[] = {"Off", "5%", "10%", "15%", "20%", "25%", "30%"};
        i = 0, v = (int)lroundf(g_settings.stick_anti_deadzone * 100);
        for (int j = 0; j < 7; j++)
            if (abs(j * 5 - v) < abs(i * 5 - v)) i = j;
        if (opt_choice("Stick anti dead zone", &i, adn, 7, 0,
                       "For games that ignore small stick movements: a controller's stick that moves past its dead zone "
                       "starts at this much of its travel instead of at nothing. Off: the stick reads as it is. Not used "
                       "by the touch stick."))
            g_settings.stick_anti_deadzone = i * 5 / 100.0f;
    }
    opt_section("Button prompts");
    {
        static const char *const fam[] = {"Nintendo", "Xbox", "PlayStation"};
        char autol[64];
        snprintf(autol, sizeof autol, tr("Auto (%s)"), fam[input_pad_family() % 3]);
        const char *names[] = {autol, "Nintendo", "Xbox", "PlayStation"};
        opt_choice("Button icons", &g_settings.prompts, names, 4, 0, "");
    }
    opt_section("System language");
    {
        // what the game is told the console's language is: its text follows this (runtime/settings.c)
        char autol[64];
        snprintf(autol, sizeof autol, tr("Auto (%s)"), tr(settings_language_name()));
        const char *names[N_LANGUAGES];
        names[0] = autol;
        for (int i = 1; i < N_LANGUAGES; i++) names[i] = g_language_names[i];
        if (opt_choice("Language", &g_settings.language, names, N_LANGUAGES, 0,
                       "The game's text language, as its own system setting. Applies when the game restarts: Quit -> "
                       "Title screen, then Play."))
            settings_save();
    }
    opt_section("Controls");
    controls_bindings_draw(ImGui::GetFontSize() / 34);
    opt_section("Menu");
    opt_card_begin("##menukeys");
    ImGui::TextUnformatted(tr("Open / close this menu:  the menu button on the screen, the back button, or the controller's "
                              "Home / Xbox / PlayStation button, or Back + Start"));
    ImGui::TextUnformatted(tr("Switch tabs:  L / R        Back:  B"));
    opt_card_end();
    opt_end();
}
#else
static void tab_about(void) {
    header("Movement");
    toggle("D-pad moves Link", &g_settings.dpad_move);
    toggle("360-degree movement", &g_settings.move_360);
    hint("Link walks in the exact direction of the stick instead of snapping to 8 directions.");
    ImGui::Spacing();
#ifdef __ANDROID__
    header("Controller");  // (the game's vibration: hle/input.c input_rumble_poll; upstream's Rumble and Intensity)
    toggle("Rumble", &g_settings.rumble);
    hint("The game's vibration on the controller's motors.");
    if (g_settings.rumble) {
        static const char *const pct[] = {"25%", "50%", "75%", "100%"};
        int i = g_settings.rumble_strength / 25 - 1;
        if (i < 0 || i > 3) i = 3;
        if (choice("Intensity", &i, pct, 4)) g_settings.rumble_strength = (i + 1) * 25;
        toggle("Phone's motor when the controller has none", &g_settings.rumble_phone);
        hint("Some controllers don't show their motors to Android, and handhelds' built-in controls vibrate through the "
             "device's motor: this plays the rumble there instead (touch play too).");
    }
    {   // (hle/input.c recompute_pad: the controller's sticks; the touch stick keeps its own)
        static const char *const dzn[] = {"Off", "5%", "10%", "15%", "20%", "25%", "30%", "40%"};
        static const int dzv[] = {0, 5, 10, 15, 20, 25, 30, 40};
        int i = 0, v = (int)lroundf(g_settings.stick_deadzone * 100);
        for (int j = 0; j < 8; j++)
            if (abs(dzv[j] - v) < abs(dzv[i] - v)) i = j;
        if (choice("Stick dead zone", &i, dzn, 8)) g_settings.stick_deadzone = dzv[i] / 100.0f;
        hint("A stick held this close to the centre counts as centred, for worn sticks that move Link or the camera on "
             "their own (drift). Off: only the game's own.");
        static const char *const adn[] = {"Off", "5%", "10%", "15%", "20%", "25%", "30%"};
        i = 0, v = (int)lroundf(g_settings.stick_anti_deadzone * 100);
        for (int j = 0; j < 7; j++)
            if (abs(j * 5 - v) < abs(i * 5 - v)) i = j;
        if (choice("Stick anti dead zone", &i, adn, 7)) g_settings.stick_anti_deadzone = i * 5 / 100.0f;
        hint("For games that ignore small stick movements: a controller's stick that moves past its dead zone starts at "
             "this much of its travel instead of at nothing. Off: the stick reads as it is. Not used by the touch stick.");
    }
    ImGui::Spacing();
#endif
    header("Button prompts");
    {
        static const char *const fam[] = {"Nintendo", "Xbox", "PlayStation"};
        char autol[64];
        snprintf(autol, sizeof autol, tr("Auto (%s)"), fam[input_pad_family() % 3]);
        const char *names[] = {autol, "Nintendo", "Xbox", "PlayStation"};
        choice("Button icons", &g_settings.prompts, names, 4);
    }
    ImGui::Spacing();
    header("System language");
    {
        // what the game is told the console's language is: its text follows this (runtime/settings.c)
        char autol[64];
        snprintf(autol, sizeof autol, tr("Auto (%s)"), tr(settings_language_name()));
        const char *names[N_LANGUAGES];
        names[0] = autol;
        for (int i = 1; i < N_LANGUAGES; i++) names[i] = g_language_names[i];
        if (choice("Language", &g_settings.language, names, N_LANGUAGES)) settings_save();
    }
    hint("The game's text language, as its own system setting. Applies when the game restarts: Quit -> Title "
         "screen, then Play.");
    ImGui::Spacing();
    header("Controls");
    controls_bindings_draw(ImGui::GetFontSize() / 34);
    ImGui::Spacing();
    header("Menu");
#ifdef __ANDROID__
    ImGui::TextUnformatted(tr("Open / close this menu:  the menu button on the screen, the back button, or the controller's "
                              "Home / Xbox / PlayStation button, or Back + Start"));
    ImGui::TextUnformatted(tr("Switch tabs:  L / R        Back:  B"));
#else
    ImGui::TextUnformatted("Open / close this menu:  F1, Esc, the controller's Home / Xbox / PlayStation button, or Back + Start");
    ImGui::TextUnformatted("Switch tabs:  L / R  (Q / E)        Back:  B  (Esc)");
    ImGui::TextUnformatted("Fullscreen:  F11 / Alt+Enter");
#endif
}
#endif

extern "C" bool inventory_overlay_wanted(void);
extern "C" bool tracker_overlay_wanted(void);
extern "C" void tracker_overlay_draw(ImVec2 display, ImFont *font);
extern "C" bool chaos_overlay_wanted(void);
extern "C" void chaos_overlay_draw(ImVec2 display, ImFont *font);
extern "C" void inventory_overlay_draw(ImVec2 display, ImFont *font);

// Reboot (runtime/main.c): the game is gone - menu and name dialog close; the ImGui context stays.
RT_ON_RESET(menu_reset) {
    set_open(false);
    g_kbd = 0;
    osk_cancel();
    pthread_mutex_lock(&q_lock);
    q_events.clear();
    pthread_mutex_unlock(&q_lock);
}

static int name_filter(ImGuiInputTextCallbackData *d) { return d->EventChar < 0x20 ? 1 : 0; }

#ifdef __ANDROID__
// Touch (no controller): typed with Android's keyboard, which covers the lower half - so at the top, in the menu's
// larger font, with OK / Cancel buttons (there's no Enter / Esc to press; the keyboard's own Enter still confirms)
static void keyboard_draw_touch(ImGuiIO &io, float scale, bool appearing) {
    float w = fminf(io.DisplaySize.x * 0.8f, 1700 * scale);
    ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.04f), ImGuiCond_Always, ImVec2(0.5f, 0));
    ImGui::SetNextWindowSize(ImVec2(w, 0), ImGuiCond_Always);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(36 * scale, 28 * scale));
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(24 * scale, 14 * scale));
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(24 * scale, 20 * scale));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 18 * scale);
    ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, 12 * scale);
    ImGui::Begin("##kbd", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings |
                                    ImGuiWindowFlags_AlwaysAutoResize);
    ImFont *big = g_menu_font_big ? g_menu_font_big : g_font_big, *small = g_menu_font ? g_menu_font : g_font;
    ImGui::PushFont(big);
    ImGui::TextColored(ImVec4(0.93f, 0.76f, 0.33f, 1), "%s", tr("Enter your name"));
    if (appearing) ImGui::SetKeyboardFocusHere();
    ImGui::SetNextItemWidth(-1);
    ImGui::InputText("##name", g_kbd_text, (size_t)(g_kbd_max * 4 + 1 < (int)sizeof g_kbd_text ? g_kbd_max * 4 + 1 : sizeof g_kbd_text),
                     ImGuiInputTextFlags_CallbackCharFilter, name_filter);
    ImGui::PopFont();
    int units = kbd_cut(g_kbd_text, g_kbd_max);  // (whole characters, as the keyboard dialog below: a cut inside an
                                                 // accented one crashed the file select)
    float bw = 340 * scale, bh = 120 * scale, sp = ImGui::GetStyle().ItemSpacing.x;
    // one row: the count at the left, the buttons at the right (placed, not SameLine: the same top for both)
    float y = ImGui::GetCursorPosY(), x0 = ImGui::GetCursorPosX(), xr = ImGui::GetWindowWidth() - ImGui::GetStyle().WindowPadding.x;
    ImGui::PushFont(big);
    ImGui::SetCursorPos(ImVec2(xr - 2 * bw - sp, y));
    if (ImGui::Button(tr("Cancel"), ImVec2(bw, bh))) g_kbd = 3;
    ImGui::SetCursorPos(ImVec2(xr - bw, y));
    if (ImGui::Button(tr("OK"), ImVec2(bw, bh))) g_kbd = 2;
    ImGui::PopFont();
    ImGui::PushFont(small);
    ImGui::SetCursorPos(ImVec2(x0, y + (bh - ImGui::GetTextLineHeight()) * 0.5f));
    ImGui::TextDisabled("%d / %d", units, g_kbd_max);
    ImGui::PopFont();
    ImGui::End();
    ImGui::PopStyleVar(5);
}
#endif

static void keyboard_draw(ImGuiIO &io, float scale) {
    ImGui::GetBackgroundDrawList()->AddRectFilled(ImVec2(0, 0), io.DisplaySize, IM_COL32(0, 0, 0, 120));
    static bool was_open, was_pad;
    bool pad = g_last_pad.load(), appearing = !was_open || pad != was_pad;  // (switching device: focus the new one)
    was_open = true, was_pad = pad;
#ifdef __ANDROID__
    if (!pad) {
        keyboard_draw_touch(io, scale, appearing);
        if (g_kbd.load() != 1) was_open = false;
        return;
    }
#endif
    float w = fminf(io.DisplaySize.x * 0.9f, 1100 * scale);
    ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(w, 0), ImGuiCond_Always);
    ImGui::Begin("##kbd", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings |
                                    ImGuiWindowFlags_AlwaysAutoResize);
    ImGui::PushFont(g_font_big);
    ImGui::TextColored(ImVec4(0.93f, 0.76f, 0.33f, 1), "Enter your name");
    ImGui::PopFont();
    if (!pad) {  // keyboard: type straight into the field
        if (appearing) ImGui::SetKeyboardFocusHere();
        ImGui::SetNextItemWidth(-1);
        ImGui::PushFont(g_font_big);
        ImGui::InputText("##name", g_kbd_text, (size_t)(g_kbd_max * 4 + 1 < (int)sizeof g_kbd_text ? g_kbd_max * 4 + 1 : sizeof g_kbd_text),
                         ImGuiInputTextFlags_CallbackCharFilter, name_filter);
        ImGui::PopFont();
        int units = kbd_cut(g_kbd_text, g_kbd_max);
        ImGui::TextDisabled("Enter  confirm      Esc  cancel      (%d / %d)", units, g_kbd_max);
    } else {  // controller: on-screen keyboard (osk.mm, shared with our menus' text fields)
        int r = osk_keys(g_kbd_text, sizeof g_kbd_text, g_kbd_max, appearing, scale, g_font_big);
        if (r) g_kbd = r > 0 ? 2 : 3;  // (Start / + confirms in menu_handle_event too)
    }
    ImGui::End();
    if (g_kbd.load() != 1) was_open = false;
}

// Game thread (runtime/hle/swkbd.c): show the dialog, re-present the last frame until it's answered.
// Returns 1 confirmed (out = text, UTF-8), 0 cancelled.
extern "C" int menu_keyboard_run(const char *initial, int max_len, char *out, int cap) {
    extern void backend_represent(void);
    snprintf(g_kbd_text, sizeof g_kbd_text, "%s", initial ? initial : "");
    g_kbd_max = max_len > 0 && max_len < (int)sizeof g_kbd_text / 4 ? max_len : 8;
    input_reset();
    g_kbd = 1;
    // (test) LARECOMP_KBD_AUTO=<text>: answer at once
    if (getenv("LARECOMP_KBD_AUTO")) { snprintf(g_kbd_text, sizeof g_kbd_text, "%s", getenv("LARECOMP_KBD_AUTO")); g_kbd = 2; }
    while (g_kbd.load() == 1 && !g_rt_unwind) {  // ~60 Hz (a reboot cancels)
        uint64_t t0 = SDL_GetTicks();
        backend_represent();
        uint64_t dt = SDL_GetTicks() - t0;
        if (dt < 16) SDL_Delay((uint32_t)(16 - dt));
    }
    kbd_cut(g_kbd_text, g_kbd_max);  // (whatever entered it: typed, on-screen keys, the test hook)
    bool ok = g_kbd.load() == 2 && g_kbd_text[0];
    if (ok) snprintf(out, cap, "%s", g_kbd_text);
    g_kbd = 0;
    input_reset();
    return ok;
}

// The tab bar and its pages, into the current window: the in-game menu, and the start screen's Settings (in_game
// false: nothing of the game is loaded yet - the tabs that need it are greyed out; prelaunch: the start screen's own
// first tab, game files and fonts, drawn by launcher.mm).
static void settings_page(int id, float scale, bool in_game, void (*prelaunch)(float)) {
    switch (id) {
    case -1: prelaunch(scale); break;
    case 0: tab_display(); break;
    case 1: tab_audio(); break;
    case 2:
        if (game_in_play()) save_editor_draw(scale);
        else ImGui::TextDisabled("%s", tr("Load a save file and get into the game to edit it."));
        break;
#ifndef __ANDROID__  // (no randomizer on Android: rando_tab.mm isn't built there)
    case 3: rando_tab_draw(scale); break;
#endif
    case 4: if (warp_tab_draw(scale)) set_open(false); break;
    case 5: cheats_draw(scale); break;
    case 6: difficulty_draw(scale); break;
    case 7: tab_cosmetics(); break;
    case 8: tab_about(); break;
    case 9: tab_quit(scale, in_game); break;
#ifdef __ANDROID__
    case 10: mods_tab_draw(scale); break;
#endif
    }
}

#ifdef __ANDROID__
static bool g_touch_settings_back;
extern "C" bool menu_settings_back_requested() { bool back = g_touch_settings_back; g_touch_settings_back = false; return back; }
#endif

static void tabs_body(float scale, bool in_game, void (*prelaunch)(float)) {
    // (id: the page; -1 = Prelaunch)
    struct Tab { const char *name; int id; bool on; };
    Tab tabs[12];
    int ntabs = 0;
    if (prelaunch) tabs[ntabs++] = {"Prelaunch", -1, true};
    static const char *names[] = {"Video", "Audio", "Save Editor", "Randomizer", "Warp", "Cheats", "Gameplay",
                                  "Cosmetics", "Controls", "Quit", "Mods"};
#ifdef __ANDROID__  // (+ Mods: runtime/mods.c, ui/mods_tab.mm)
    static const int order[] = {8, 0, 1, 10, 6, 7, 3, 5, 4, 2, 9};
#else
    static const int order[] = {8, 0, 1, 6, 7, 3, 5, 4, 2, 9};  // Controls, Video, Audio, Gameplay, Cosmetics, Randomizer,
                                                                // Cheats, Warp, Save Editor, Quit (ids stay: test hooks)
#endif
    for (int i : order) {  // (Quit: in game only - the start screen has its own QUIT, and an eleventh tab cut names short)
#ifdef __ANDROID__
        if (i == 3) continue;  // (no randomizer: its seed generator is a desktop program)
#endif
        if (i != 9 || !prelaunch) tabs[ntabs++] = {names[i], i, in_game || (i != 2 && i != 4 && i != 5)};
    }
#ifdef __ANDROID__
    // The island menu keeps every category in a scrollable rail, with the selected page visible beside it.
    if (g_tab_request_ext >= 0) { g_tab_request = g_tab_request_ext; g_tab_request_ext = -1; }
    for (int i = 0; i < ntabs; i++) if (tabs[i].id == g_tab_request && tabs[i].on) g_tab = tabs[i].id;
    bool available = false;
    for (int i = 0; i < ntabs; i++) available |= tabs[i].id == g_tab && tabs[i].on;
    if (!available) g_tab = prelaunch ? -1 : 8;
    bool popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId);
    if (!popup && !ui_text_busy()) {
        int step = ImGui::IsKeyPressed(ImGuiKey_GamepadR1, false) ? 1 : ImGui::IsKeyPressed(ImGuiKey_GamepadL1, false) ? -1 : 0;
        if (step) {
            int index = 0;
            for (int i = 0; i < ntabs; i++) if (tabs[i].id == g_tab) index = i;
            do index = (index + step + ntabs) % ntabs; while (!tabs[index].on);
            g_tab = tabs[index].id;
            opt_focus_first(true);  // (the controller's cursor on the new page's first row)
        }
    }
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(18 * scale, 18 * scale));
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(14 * scale, 14 * scale));
    ImGui::PushStyleVar(ImGuiStyleVar_ScrollbarSize, 26 * scale);
    // (sizes from docs/ui/IMPLEMENTATION-SPEC.md, in pixels of its 520-high reference: R)
    const float R = ImGui::GetIO().DisplaySize.y / 520.0f, back_h = fmaxf(53 * R, 64 * scale);
    float height = fmaxf(1, ImGui::GetContentRegionAvail().y - back_h - ImGui::GetStyle().ItemSpacing.y);
    float rail = fminf(ImGui::GetContentRegionAvail().x * 0.27f, fmaxf(280 * scale, 250 * R));
    // (NavFlattened, the rail and the page: a controller's d-pad moves straight between them - as separate child
    // windows each had to be entered with A and left with B)
    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImVec4(0.051f, 0.141f, 0.122f, 1));  // (#0D241F)
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 9 * R);
    ImGui::BeginChild("##categories", ImVec2(rail, height), ImGuiChildFlags_Borders, ImGuiWindowFlags_NavFlattened);
    ImGui::PopStyleVar();
    ImGui::PopStyleColor();
    ui_touch_scroll();
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(ImGui::GetStyle().ItemSpacing.x, 2 * R));  // (rows close)
    {   // CATEGORIES: small, gold, above the rows
        float keep = ImGui::GetCurrentWindow()->FontWindowScale;
        ImGui::SetWindowFontScale(keep * fminf(1, 14 * R / ImGui::GetFontSize()));
        ImGui::TextColored(settings_title_color(), "%s", ui_upper(tr("Categories")).c_str());
        ImGui::SetWindowFontScale(keep);
        ImGui::Dummy(ImVec2(0, 4 * R));
    }
    if (g_focus_tab == -1 && !prelaunch) g_focus_tab = -100;  // (in game there's no Saves & files: the open category)
    auto category = [&](int id) {
        for (int i = 0; i < ntabs; i++) if (tabs[i].id == id) {
            const Tab &t = tabs[i];
            ImGui::BeginDisabled(!t.on);
            const char *name = tr(id == -1 ? "Saves & files" : t.name);
            if (g_focus_tab == id || (g_focus_tab == -100 && id == g_tab)) {
                ImGui::SetKeyboardFocusHere();
                if (g_last_pad.load()) ImGui::SetNavCursorVisible(true);  // (opened with the controller: show where)
                g_focus_tab = -99;
            }
            ImVec2 at = ImGui::GetCursorScreenPos();
            float row_h = 46 * R;  // (at least 44 of the reference's pixels: a finger)
            ImGui::PushID(id);
            // (a finger lifted leaves the pointer where it was: no row stays lit as if touched)
            ImGuiIO &io = ImGui::GetIO();
            bool idle_touch = io.MouseSource == ImGuiMouseSource_TouchScreen && !io.MouseDown[0];
            if (idle_touch)
                ImGui::PushStyleColor(ImGuiCol_HeaderHovered, g_tab == id ? ImGui::GetStyleColorVec4(ImGuiCol_Header)
                                                                          : ImVec4(0, 0, 0, 0));
            bool picked = ImGui::Selectable("##category", g_tab == id, 0, ImVec2(0, row_h));
            if (idle_touch) ImGui::PopStyleColor();
            ImGui::PopID();
            ImDrawList *dl = ImGui::GetWindowDrawList();
            if (g_tab == id)  // (the selected row: its green, and a gold mark on its left edge)
                dl->AddRectFilled(ImVec2(at.x, at.y + 6 * R), ImVec2(at.x + 4 * R, at.y + row_h - 6 * R),
                                  IM_COL32(239, 207, 137, 255), 2 * R);
            dl->AddText(ImVec2(at.x + 14 * R, at.y + (row_h - ImGui::GetFontSize()) * 0.5f),
                        ImGui::GetColorU32(t.on ? ImGuiCol_Text : ImGuiCol_TextDisabled), name);
            if (ImGui::IsItemFocused()) { extern void ui_log_nav(const char *); ui_log_nav(t.name); }
            if (picked) {
                g_tab = id;
                if (!ImGui::IsMouseReleased(ImGuiMouseButton_Left)) opt_focus_first(true);  // (A on it, not a tap: into the page)
            }
            ImGui::EndDisabled();
        }
    };
    for (int i = 0; i < ntabs; i++) category(tabs[i].id);
    ImGui::PopStyleVar();
    ImGui::EndChild();
    ImGui::SameLine();
    ImGui::BeginChild("##touchpage", ImVec2(0, height), ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NavFlattened);
    ui_touch_scroll();
    for (int i = 0; i < ntabs; i++) if (tabs[i].id == g_tab) {  // the page's name: gold, large, a line under it
        float keep = ImGui::GetCurrentWindow()->FontWindowScale;
        ImGui::SetWindowFontScale(keep * 26 * R / ImGui::GetFontSize());
        ImGui::TextColored(settings_title_color(), "%s", tr(g_tab == -1 ? "Saves & files" : tabs[i].name));
        ImGui::SetWindowFontScale(keep);
        ImGui::Separator();
        break;
    }
    ImGui::PushID(g_tab);
    settings_page(g_tab, scale, in_game, prelaunch);
    ImGui::PopID();
    ImGui::EndChild();
    {   // the Back bar: under both panes, never scrolled away; its label left, after a drawn arrow (the font has none)
        ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.11f, 0.275f, 0.216f, 1));  // (#1C4637)
        ImGui::PushStyleVar(ImGuiStyleVar_ButtonTextAlign, ImVec2(0, 0.5f));
        ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(52 * R, ImGui::GetStyle().FramePadding.y));
        ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, 9 * R);
        ImVec2 at = ImGui::GetCursorScreenPos();
        bool back = ImGui::Button(tr(prelaunch ? "Back to start" : "Back to game"), ImVec2(-1, back_h));
        ImGui::PopStyleVar(3);
        ImGui::PopStyleColor();
        ImDrawList *dl = ImGui::GetWindowDrawList();
        ImU32 ink = ImGui::GetColorU32(ImGuiCol_Text);
        float ax = at.x + 22 * R, ay = at.y + back_h * 0.5f, k = 7 * R, t = fmaxf(1.5f, 1.6f * R);
        dl->AddLine(ImVec2(ax, ay), ImVec2(ax + 2.2f * k, ay), ink, t);
        dl->AddLine(ImVec2(ax, ay), ImVec2(ax + k, ay - k), ink, t);
        dl->AddLine(ImVec2(ax, ay), ImVec2(ax + k, ay + k), ink, t);
        if (back) {
            if (prelaunch) g_touch_settings_back = true;
            else set_open(false);
        }
    }
    ImGui::PopStyleVar(3);
    g_tab_request = -2;
    opt_focus_first(false);
    return;
#endif
    int cur = 0;  // g_tab / g_tab_request hold ids
    for (int i = 0; i < ntabs; i++) if (tabs[i].id == g_tab) cur = i;
    if (!tabs[cur].on) cur = 0;
    // L/R (or Q/E) switch tabs, skipping greyed-out ones (not while typing: Q / E are letters then, and the on-screen
    // keyboard has the controller)
    if (g_tab_request_ext >= 0) { g_tab_request = g_tab_request_ext; g_tab_request_ext = -1; }
    bool any_popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId), typing = ui_text_busy();
    static int focused_tab = -99;  // the tab the controller's cursor is on (from the frame before; -99: none)
    if (!any_popup && !typing) {
        int step = ImGui::IsKeyPressed(ImGuiKey_GamepadR1, false) || ImGui::IsKeyPressed(ImGuiKey_E, false) ? 1
                 : ImGui::IsKeyPressed(ImGuiKey_GamepadL1, false) || ImGui::IsKeyPressed(ImGuiKey_Q, false) ? -1 : 0;
        if (step) {
            int i = cur;
            do i = (i + step + ntabs) % ntabs; while (!tabs[i].on);
            g_tab_request = tabs[i].id;
            // the cursor on the tab bar goes along (left behind, A on it switched straight back; user 2026-10-11)
            if (focused_tab != -99) g_focus_tab = tabs[i].id, g_focus_frames = 0;
        }
    }
    // Down with the cursor on the tab bar: the page's first row (option rows; other pages keep ImGui's own pick)
    bool down_from_tab = focused_tab != -99 && ImGui::GetCurrentContext()->NavCursorVisible && !any_popup &&
                         (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadDown) || ImGui::IsKeyPressed(ImGuiKey_GamepadLStickDown) ||
                          ImGui::IsKeyPressed(ImGuiKey_DownArrow));
    opt_focus_first(down_from_tab);
    if (ImGui::BeginTabBar("##tabs", ImGuiTabBarFlags_NoTabListScrollingButtons)) {
        for (int k = 0; k < ntabs; k++) {
            const Tab &t = tabs[k];
            ImGuiTabItemFlags f = g_tab_request == t.id && t.on ? ImGuiTabItemFlags_SetSelected : 0;
            char lbl[64];
            snprintf(lbl, sizeof lbl, prelaunch ? " %s " : "  %s  ", t.name);  // (ten tabs: tighter, so none is cut short)
            ImGui::BeginDisabled(!t.on);  // (out of the game: Save Editor, Warp, Cheats)
            // focus (controller / keyboard): the tab lights up a little with a gold bar along its bottom, instead of
            // ImGui's outline (it sits 4 px outside the tab and the tab bar's clipping could cut its top off on macOS)
            // (focused_tab: from the frame before - colours go in before the tab is drawn)
            bool lit = focused_tab == t.id && ImGui::GetCurrentContext()->NavCursorVisible;
            ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
            if (lit) {
                ImGui::PushStyleColor(ImGuiCol_Tab, ImVec4(0.19f, 0.27f, 0.22f, 1));
                ImGui::PushStyleColor(ImGuiCol_TabHovered, ImVec4(0.19f, 0.27f, 0.22f, 1));
            }
            if (g_focus_tab == -1 && !prelaunch) g_focus_tab = 8;  // (no Prelaunch in game: Controls, the first tab)
            bool focus_here = g_focus_tab == t.id || (g_focus_tab == -100 && t.id == g_tab);
            bool open = ImGui::BeginTabItem(lbl, NULL, f);
            ImGui::PopStyleColor(lit ? 3 : 1);
            if (focus_here) {  // the controller's cursor starts on this tab (SetKeyboardFocusHere skips tabs: no tab stop)
                ImGui::SetFocusID(ImGui::GetItemID(), ImGui::GetCurrentWindow());
                ImGui::SetNavCursorVisible(true);
                // a few frames: the page's child window appearing makes ImGui pick its first widget once it's laid out
                if (++g_focus_frames >= 4) g_focus_tab = -99, g_focus_frames = 0;
                else g_focus_tab = t.id;
            }
            if (lit) {
                ImVec2 a = ImGui::GetItemRectMin(), b = ImGui::GetItemRectMax();
                float h = 4 * scale > 2 ? 4 * scale : 2;
                ImGui::GetWindowDrawList()->AddRectFilled(ImVec2(a.x + 2, b.y - h), ImVec2(b.x - 2, b.y),
                                                          IM_COL32(236, 194, 84, 255));  // (the menu's gold)
            }
            if (ImGui::IsItemFocused()) focused_tab = t.id;
            else if (focused_tab == t.id) focused_tab = -99;
            ImGui::EndDisabled();
            if (open) {
                g_tab = t.id;
                ImGui::Spacing();
                ImGui::BeginChild("##page", ImVec2(0, 0), ImGuiChildFlags_None,  // (the rest of the window: no hint line)
                                  ImGuiWindowFlags_NavFlattened);
                // Down from the tab bar, pages that aren't option rows (Prelaunch, Controls, Warp): their first control
                // (option-row pages: opt_focus_first)
                if (down_from_tab && (t.id == -1 || t.id == 8 || t.id == 4)) {
                    opt_focus_first(false);
                    ImGui::SetKeyboardFocusHere();
                    ImGui::SetNavCursorVisible(true);
                }
                // Down from the tab bar, pages that aren't option rows (Prelaunch, Controls, Warp): their first control
                // (option-row pages: opt_focus_first)
                if (down_from_tab && (t.id == -1 || t.id == 8 || t.id == 4)) {
                    opt_focus_first(false);
                    ImGui::SetKeyboardFocusHere();
                    ImGui::SetNavCursorVisible(true);
                }
                settings_page(t.id, scale, in_game, prelaunch);
                static const char *scroll_test = getenv("LARECOMP_MENU_SCROLL");  // test hook: page scroll, 0..1
                if (scroll_test) ImGui::SetScrollY(ImGui::GetScrollMaxY() * (float)atof(scroll_test));
                ImGui::EndChild();
                ImGui::EndTabItem();
            }
        }
        g_tab_request = -2;
        opt_focus_first(false);  // (a page without option rows: nothing took it)
        ImGui::EndTabBar();
    }
}

void menu_tabs_draw(float scale, ImFont *font, ImFont *font_big, bool in_game, void (*prelaunch)(float)) {
    ImFont *f0 = g_font, *f1 = g_font_big;
    g_font = font, g_font_big = font_big;
    ImGuiStyle saved = ImGui::GetStyle();  // the menu's look (the start screen has its own style)
    style_init();
    ImGui::GetStyle().ScaleAllSizes(scale);
    settings_theme_apply();
    tabs_body(scale, in_game, prelaunch);
    ImGui::GetStyle() = saved;
    g_font = f0, g_font_big = f1;
}

#ifdef __APPLE__
void menu_render(id<MTLDevice> dev, id<MTLCommandBuffer> cb, id<MTLTexture> target) {
    const double tw = target.width, th = target.height;
#else
#ifdef __ANDROID__
static bool g_menu_drawn;  // menu_render drew overlays this frame (menu_redraw)
#endif
void menu_render(void *cmd, uint32_t target_w, uint32_t target_h) {
    const double tw = target_w, th = target_h;
#ifdef __ANDROID__
    g_menu_drawn = false;
#endif
#endif
    bool open = g_open.load();
    bool inv = !open && inventory_overlay_wanted();
    bool trk = !open && tracker_overlay_wanted();
    bool chaos = !open && chaos_overlay_wanted();
    bool kbd = g_kbd.load() == 1;
#ifdef __ANDROID__
    bool touch = touch_controls_visible();
#else
    bool touch = false;
#endif
    if (!open && !kbd && !g_settings.show_fps && !inv && !trk && !chaos && !touch) {
        if (g_inited) { pthread_mutex_lock(&q_lock); q_events.clear(); pthread_mutex_unlock(&q_lock); }
        return;
    }
#ifdef __APPLE__
    if (!g_inited) init(dev);
#else
    if (!g_inited) init();
#endif
    ImGui::SetCurrentContext(g_ctx);
    ImGuiIO &io = ImGui::GetIO();
    io.DisplaySize = ImVec2((float)tw, (float)th);
    io.DisplayFramebufferScale = ImVec2(1, 1);
    static double last;
    double now = SDL_GetTicks() / 1000.0;
    io.DeltaTime = last > 0 && now > last ? (float)(now - last) : 1.0f / 60;
    last = now;
    drain_events(io);
    // fonts are built at 34/56 px for a ~1080 px tall output; scale to the window
    float scale = (float)(th / 1080.0);
    if (scale < 0.45f) scale = 0.45f;
    io.FontGlobalScale = scale;

#ifdef __APPLE__
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = target;
    rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
#endif
    // spacing/rounding follow the output size too (style tuned for 1080 p)
    static ImGuiStyle base;
    static float style_scale = -1;
    if (style_scale < 0) base = ImGui::GetStyle();
    if (fabsf(style_scale - scale) > 0.01f) {
        ImGui::GetStyle() = base;
        ImGui::GetStyle().ScaleAllSizes(scale);
        style_scale = scale;
    }
#ifdef __APPLE__
    ImGui_ImplMetal_NewFrame(rp);
#else
    ImGui_ImplVulkan_NewFrame();
#endif
    ImGui::NewFrame();

#ifdef __ANDROID__
    if (g_settings.show_fps && !open) {  // (the full performance overlay: ui/perf_overlay.mm; hidden under the menu)
        extern void perf_overlay_draw(ImVec2 display, float scale);
        perf_overlay_draw(io.DisplaySize, scale);
    }
#else
    if (g_settings.show_fps) {
        ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x - 16 * scale, 16 * scale), 0, ImVec2(1, 0));
        ImGui::SetNextWindowBgAlpha(0.5f);
        ImGui::Begin("##fps", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize |
                                        ImGuiWindowFlags_NoInputs | ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing);
        ImGui::Text("%.0f fps", io.Framerate);
        ImGui::End();
    }
#endif

#ifdef __ANDROID__
    {   // (on top of the game, under the menu: hidden while it is open)
        touch_controls_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    }
#endif
    if (trk) tracker_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    if (chaos) chaos_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    if (inv) {
        inventory_overlay_draw(io.DisplaySize, g_font_big ? g_font_big : ImGui::GetFont());
    }

    if (open) {
        SettingsThemeScope settings_theme;
        // dim the game behind the menu
        ImGui::GetBackgroundDrawList()->AddRectFilled(ImVec2(0, 0), io.DisplaySize, IM_COL32(0, 0, 0, 110));
        float w = fminf(io.DisplaySize.x * 0.9f, 1500 * scale), h = io.DisplaySize.y - 2 * 18 * scale;
#ifdef __ANDROID__
        w = io.DisplaySize.x * 0.88f, h = io.DisplaySize.y * 0.88f;  // (centred, a margin on every side)
#endif
        ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.5f), ImGuiCond_Always, ImVec2(0.5f, 0.5f));
        ImGui::SetNextWindowSize(ImVec2(w, h), ImGuiCond_Always);
        ImGui::Begin("##menu", NULL, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings);
        settings_theme_frame(scale);
        ImFont *keep_big = g_font_big;  // (the window in the menu's font; header() uses g_font_big)
        g_font_big = g_menu_font_big;
        ImGui::PushFont(g_menu_font);
        // header as on the start screen's Settings: the title, and a close X in the corner (B / Esc too). ("Title
        // screen" - rt_request_reboot(RT_REBOOT_TITLE) - is to find a new home; user 2026-10-11.)
        ImGui::PushFont(g_font_big);
        ImGui::TextColored(settings_title_color(), "%s", tr("Settings"));
        ImGui::PopFont();
        {
            float bx = 44 * scale;
            ImGui::SameLine(ImGui::GetWindowWidth() - ImGui::GetStyle().WindowPadding.x - bx);
            ImVec2 p = ImGui::GetCursorScreenPos();
            ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));
            bool close = ImGui::InvisibleButton("##close", ImVec2(bx, bx), ImGuiButtonFlags_EnableNav);
            ImGui::PopStyleColor();
            bool hot = ImGui::IsItemHovered() || ImGui::IsItemFocused();
            ImU32 col = ImGui::GetColorU32(hot ? ImGuiCol_NavCursor : ImGuiCol_Text);
            float m = bx * 0.3f, t = (hot ? 3.0f : 2.4f) * scale * 1.5f;
            ImDrawList *dl = ImGui::GetWindowDrawList();
            if (hot) dl->AddRectFilled(p, ImVec2(p.x + bx, p.y + bx), IM_COL32(255, 255, 255, 20), 8 * scale);
            dl->AddLine(ImVec2(p.x + m, p.y + m), ImVec2(p.x + bx - m, p.y + bx - m), col, t);
            dl->AddLine(ImVec2(p.x + bx - m, p.y + m), ImVec2(p.x + m, p.y + bx - m), col, t);
            if (close) set_open(false);
#ifdef __ANDROID__
            {  // the project's Discord server (discord_button.h), before the X
                float dh = 40 * scale, fs = ImGui::GetFontSize();
                ImVec2 dsz = discord_size(ImGui::GetFont(), fs, dh, scale);
                if (discord_button(ImVec2(p.x - 16 * scale - dsz.x, p.y + (bx - dh) * 0.5f), ImGui::GetFont(), fs, dh, scale))
                    SDL_OpenURL(DISCORD_INVITE);
            }
#endif
        }

        bool any_popup = ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId), typing = ui_text_busy();  // (before the
        tabs_body(scale, true, NULL);                                                                          //  pages run)
        // B with nothing focused-deeper closes the menu (not the Esc / B that ends typing: typing is from the frame
        // before, so it's still true the frame a field lets go)
        if (!any_popup && !typing && !ui_text_busy() && ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows) &&
            (ImGui::IsKeyPressed(ImGuiKey_GamepadFaceRight, false) || ImGui::IsKeyPressed(ImGuiKey_Escape, false)))
            set_open(false);
        ImGui::PopFont();
        g_font_big = keep_big;
        ImGui::End();
        osk_draw(g_font_big, scale);  // (a text field activated with the controller)
    }

    if (kbd) keyboard_draw(io, scale);
    ImGui::Render();
#ifdef __ANDROID__
    g_text_busy = (open || kbd) && ui_text_busy();  // (the name entry too: Android's keyboard for its field)
#else
    g_text_busy = open && ui_text_busy();
#endif
#ifdef __APPLE__
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cb, enc);
    [enc endEncoding];
#else
    ImGui_ImplVulkan_RenderDrawData(ImGui::GetDrawData(), (VkCommandBuffer)cmd);  // inside the window image's rendering
#endif
#ifdef __ANDROID__
    g_menu_drawn = true;
#endif
}
#ifdef __ANDROID__
// The overlays menu_render drew for the real frame, drawn again into frame generation's in-between one (vulkan/
// framegen.c: drawn from the presented picture, without them): no second UI frame, so touch input stays one per frame
extern "C" void menu_redraw(void *cmd) {
    if (g_menu_drawn && ImGui::GetDrawData()) ImGui_ImplVulkan_RenderDrawData(ImGui::GetDrawData(), (VkCommandBuffer)cmd);
}
#endif
