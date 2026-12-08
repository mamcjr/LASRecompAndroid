// Two-pane settings pages (see option_rows.h): rows on the left, the selected / hovered row's description on the right.
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string>

#include "imgui.h"
#include "imgui_internal.h"  // (SetKeyOwner, NavCursorVisible)

#include "i18n.h"
#include "option_rows.h"
#include "osk.h"

static float g_scale = 1;
static std::string g_desc_hover, g_desc_focus, g_desc_shown;  // this frame's hovered / selected row, and the last shown
static std::string g_desc_first;  // the page's first row (shown until a row is selected or hovered)

static const ImU32 kGold = IM_COL32(236, 194, 84, 255);
static bool g_next_disabled;
void opt_disable_next(void) { g_next_disabled = true; }
static int g_indent;
static bool g_focus_req, g_take_first;  // (opt_focus_first: requested / this page's first row takes it)
void opt_focus_first(bool on) { g_focus_req = on; }
#ifdef __ANDROID__
bool opt_take_focus_request(void) {
    bool r = g_focus_req;
    g_focus_req = false;
    return r;
}
#endif
static bool g_held;  // the last row's left / right has been held a while (steppers go faster)
void opt_indent(int step) { g_indent = g_indent + step < 0 ? 0 : g_indent + step; }

void ui_touch_scroll() {
#ifdef __ANDROID__
    ImGuiIO &io = ImGui::GetIO();
    static ImGuiContext *context;
    static ImGuiID owner;
    static ImVec2 origin;
    static float start_scroll;
    static bool dragging;
    ImGuiWindow *window = ImGui::GetCurrentWindow();
    if (io.MouseSource != ImGuiMouseSource_TouchScreen) return;
    // (ChildWindows: a swipe that starts on a card - its own child window, opt_card_begin - scrolls the page; the
    // innermost scrolling window that calls this wins, as each calls it after its parent)
    if (ImGui::IsMouseClicked(0) && ImGui::IsWindowHovered(ImGuiHoveredFlags_AllowWhenBlockedByActiveItem |
                                                           ImGuiHoveredFlags_ChildWindows) &&
        (!ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId) || (window->Flags & ImGuiWindowFlags_Popup))) {
        context = ImGui::GetCurrentContext(); owner = window->ID;
        origin = io.MousePos; start_scroll = window->Scroll.y; dragging = false;
    }
    if (context != ImGui::GetCurrentContext() || owner != window->ID) return;
    float dx = io.MousePos.x - origin.x, dy = io.MousePos.y - origin.y;
    if (io.MouseDown[0] && fabsf(dy) > ImGui::GetFontSize() * 0.4f && fabsf(dy) > fabsf(dx) * 1.3f && window->ScrollMax.y > 0)
        dragging = true;
    if (dragging) {
        ImGui::ClearActiveID();  // a swipe must not activate the row when the finger lifts
        ImGui::SetScrollY(start_scroll - dy);
    }
    if (!io.MouseDown[0]) { owner = 0; dragging = false; }
#endif
}

#ifdef __ANDROID__
#include <android/log.h>
static const char *g_row_label;  // (LARECOMP_LOG_NAV=1: the row the controller's cursor comes to, in the log)
void ui_log_nav(const char *what) {
    static int on = -1;
    static const char *last;
    if (on < 0) on = getenv("LARECOMP_LOG_NAV") != NULL;
    if (on && what != last) __android_log_print(ANDROID_LOG_INFO, "LASRecomp", "[nav] %s", what), last = what;
}
// Each option is one card (docs/ui/IMPLEMENTATION-SPEC.md): its label upper left, the description under it, the
// control on the right, centred on the card's height. The card is drawn on a layer behind once its height is known.
// control: the control's width (<= 0: the usual share of the card; a checkbox gives its own).
static ImDrawListSplitter g_card_layers;
static ImVec2 g_card_at;
static float g_card_w, g_card_h;
static float card_unit() { return ImGui::GetIO().DisplaySize.y / 520.0f; }  // (the reference's pixel)
static float card_control_w(float w) { return fminf(w * 0.40f, 300 * card_unit()); }
static void touch_begin(const char *label, const char *desc, bool heading = true, float control = 0) {
    g_row_label = label;
    ImGui::PushID(label);
    float R = card_unit(), pad = 14 * R, gap = 16 * R;
    ImVec2 at = ImGui::GetCursorScreenPos();
    float w = ImGui::GetContentRegionAvail().x;
    bool text = heading || (desc && *desc);
    float cw = !text ? w - 2 * pad : control > 0 ? fminf(control, w * 0.5f) : card_control_w(w);
    ImDrawList *dl = ImGui::GetWindowDrawList();
    g_card_layers.Split(dl, 2);
    g_card_layers.SetCurrentChannel(dl, 1);
    // the text block centred in the card, as the control (a label alone in a card at least 72R high: not at its top)
    float fh = ImGui::GetFrameHeight(), wrap = w - 2 * pad - cw - gap, th = 0;
    if (heading) th += ImGui::CalcTextSize(tr(label), NULL, false, wrap).y;
    if (desc && *desc) th += (heading ? ImGui::GetStyle().ItemSpacing.y : 0) + ImGui::CalcTextSize(tr(desc), NULL, false, wrap).y;
    float ch = fmaxf(fmaxf(th, fh) + 2 * pad, 72 * R);
    float top = at.y + fmaxf(pad, (ch - th) * 0.5f), bottom = top;
    if (text) {
        ImGui::SetCursorScreenPos(ImVec2(at.x + pad, top));
        ImGui::PushTextWrapPos(ImGui::GetCursorPosX() + wrap);
        if (heading) ImGui::TextUnformatted(tr(label)), bottom = ImGui::GetItemRectMax().y;
        if (desc && *desc) {
            ImGui::SetCursorScreenPos(ImVec2(at.x + pad, ImGui::GetCursorScreenPos().y));  // (wrapped lines: from here too)
            ImGui::TextColored(ImVec4(0.71f, 0.78f, 0.69f, 1), "%s", tr(desc));  // (#B5C8B1)
            bottom = ImGui::GetItemRectMax().y;
        }
        ImGui::PopTextWrapPos();
    }
    g_card_h = fmaxf(ch, bottom - at.y + pad);
    g_card_at = at, g_card_w = w;
    ImGui::SetCursorScreenPos(ImVec2(at.x + w - pad - cw, at.y + (g_card_h - fh) * 0.5f));
    ImGui::BeginDisabled(g_next_disabled);
    g_next_disabled = false;
    ImGui::SetNextItemWidth(cw);
}
void opt_card_begin(const char *id) {
    float R = card_unit();
    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImVec4(0.082f, 0.204f, 0.169f, 1));  // (#15342B, as the option cards)
    ImGui::PushStyleColor(ImGuiCol_Border, ImVec4(0.765f, 0.671f, 0.431f, 0.24f));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 9 * R);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildBorderSize, fmaxf(1, R * 0.6f));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(14 * R, 14 * R));
    ImGui::BeginChild(id, ImVec2(0, 0), ImGuiChildFlags_Borders | ImGuiChildFlags_AutoResizeY |
                      ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NavFlattened | ImGuiWindowFlags_NoScrollbar);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(2);
    ImGui::PushTextWrapPos(0);
}
void opt_card_end(void) {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
    ImGui::Dummy(ImVec2(0, fmaxf(0, 11 * card_unit() - ImGui::GetStyle().ItemSpacing.y * 2)));  // (the cards' gap)
}

// A controller on a value (the combo or slider just drawn, focused and closed): left / right step it, as the desktop's
// rows do - its own keys while focused, so navigation doesn't move off sideways. -1 / +1, or 0.
static int pad_step() {
    if (!ImGui::IsItemFocused() || ImGui::IsItemActive() || !ImGui::GetCurrentContext()->NavCursorVisible ||
        ImGui::IsPopupOpen("", ImGuiPopupFlags_AnyPopupId) || ImGui::GetItemFlags() & ImGuiItemFlags_Disabled)
        return 0;
    for (ImGuiKey k : {ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight, ImGuiKey_LeftArrow, ImGuiKey_RightArrow})
        ImGui::SetKeyOwner(k, ImGui::GetItemID());
    if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft) || ImGui::IsKeyPressed(ImGuiKey_LeftArrow)) return -1;
    if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight) || ImGui::IsKeyPressed(ImGuiKey_RightArrow)) return 1;
    return 0;
}
static void touch_end() {
    // (opt_focus_first: the controller's cursor on this row's control - focused, not activated: SetKeyboardFocusHere
    // turned a slider into a text field, where left / right did nothing and B only ended the typing)
    bool took = g_take_first;
    if (g_take_first) {
        g_take_first = false;
        ImGui::SetFocusID(ImGui::GetItemID(), ImGui::GetCurrentWindow());
        ImGui::SetNavCursorVisible(true);
        ImGui::SetScrollY(0);  // (the first row: the page from its top, its section's label too)
    }
    // the controller's cursor on this card's control: the whole card outlined in gold, as the home screen's cards
    bool focus = ImGui::IsItemFocused() && ImGui::GetCurrentContext()->NavCursorVisible;
    if (ImGui::IsItemFocused()) ui_log_nav(g_row_label);
    ImGui::EndDisabled();
    ImDrawList *dl = ImGui::GetWindowDrawList();
    float R = card_unit(), r = 9 * R;
    ImVec2 a = g_card_at, b(a.x + g_card_w, a.y + g_card_h);
    static ImGuiID seen;  // (the card the cursor came to: all of it scrolled into view, not only its control)
    if (focus && ImGui::GetItemID() != seen && !took) ImGui::ScrollToRect(ImGui::GetCurrentWindow(), ImRect(a, b));
    if (focus) seen = ImGui::GetItemID();
    ImGuiIO &io = ImGui::GetIO();  // (a finger lifted leaves the pointer there: lit only while it touches)
    bool hot = ImGui::IsMouseHoveringRect(a, b) && ImGui::IsWindowHovered(ImGuiHoveredFlags_AllowWhenBlockedByActiveItem) &&
               (io.MouseSource != ImGuiMouseSource_TouchScreen || io.MouseDown[0]);
    g_card_layers.SetCurrentChannel(dl, 0);
    dl->AddRectFilled(a, b, hot ? IM_COL32(28, 66, 54, 255) : IM_COL32(21, 52, 43, 255), r);  // (#15342B)
    if (focus) dl->AddRect(a, b, IM_COL32(239, 207, 137, 230), r, 0, fmaxf(1.5f, R * 1.2f));
    else dl->AddRect(a, b, IM_COL32(195, 171, 110, hot ? 110 : 60), r, 0, fmaxf(1, R * 0.6f));
    g_card_layers.Merge(dl);
    ImGui::SetCursorScreenPos(ImVec2(a.x, b.y));
    ImGui::Dummy(ImVec2(g_card_w, fmaxf(0, 11 * R - ImGui::GetStyle().ItemSpacing.y)));  // (the cards' gap)
    ImGui::PopID();
}
#endif

void opt_begin(const char *id, float scale) {
    g_scale = scale;
    g_take_first = g_focus_req;
    g_focus_req = false;
    if (g_take_first) ImGui::NavMoveRequestCancel();  // (this frame's Down goes to the first row instead)
    g_indent = 0;
    g_desc_hover.clear(), g_desc_focus.clear();
    ImVec2 avail = ImGui::GetContentRegionAvail();
    ImGui::PushID(id);
#ifdef __ANDROID__
    float rows_width = avail.x;
#else
    float rows_width = avail.x * 0.48f;
#endif
    ImGui::BeginChild("##rows", ImVec2(rows_width, avail.y), ImGuiChildFlags_None, ImGuiWindowFlags_NavFlattened);
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(ImGui::GetStyle().ItemSpacing.x, 4 * scale));  // (rows close)
    g_desc_first.clear();
    ui_touch_scroll();
}

void opt_section(const char *title) {
    std::string t = ui_upper(tr(title));
    if (ImGui::GetCursorPosY() > ImGui::GetStyle().WindowPadding.y + 1) ImGui::Dummy(ImVec2(0, 10 * g_scale));
#ifdef __ANDROID__
    ImGui::TextColored(ImGui::GetStyleColorVec4(ImGuiCol_NavCursor), "%s", t.c_str());
#else
    ImGui::TextColored(ImVec4(0.55f, 0.58f, 0.52f, 1), "%s", t.c_str());
#endif
}

// One row: draws it, handles A / click and left / right while selected. Returns 2 (A / click), -1 / +1 (left / right) or 0.
// arrows: ◀ value ▶ (a choice of several, or a stepper): left / right step it, and the arrows click too
static int row(const char *label, const std::string &value, bool changed, const char *desc, bool upper = true,
               bool arrows = false) {
    ImGui::PushID(label);
    if (g_indent) ImGui::SetCursorPosX(ImGui::GetCursorPosX() + g_indent * 28 * g_scale);  // (an option of the row above)
    ImVec2 p = ImGui::GetCursorScreenPos();
    float w = ImGui::GetContentRegionAvail().x, h = ImGui::GetFontSize() * 1.9f;
    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));  // (the row's own border shows the selection)
    bool clicked = ImGui::InvisibleButton("##row", ImVec2(w, h), ImGuiButtonFlags_EnableNav);
    ImGui::PopStyleColor();
    if (g_take_first) {  // (opt_focus_first)
        g_take_first = false;
        ImGui::SetFocusID(ImGui::GetItemID(), ImGui::GetCurrentWindow());
        ImGui::SetNavCursorVisible(true);
        ImGui::SetScrollHereY(0);
    }
    bool off = g_next_disabled;  // (greyed out: still selectable, so its description shows, but it can't change)
    g_next_disabled = false;
    bool hov = ImGui::IsItemHovered(), foc = ImGui::IsItemFocused() && ImGui::GetCurrentContext()->NavCursorVisible;
    int step = clicked && !off ? 2 : 0;
    g_held = false;
    if (foc && !off) {
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadLeft) || ImGui::IsKeyPressed(ImGuiKey_GamepadLStickLeft) ||
            ImGui::IsKeyPressed(ImGuiKey_LeftArrow))
            step = -1;
        if (ImGui::IsKeyPressed(ImGuiKey_GamepadDpadRight) || ImGui::IsKeyPressed(ImGuiKey_GamepadLStickRight) ||
            ImGui::IsKeyPressed(ImGuiKey_RightArrow))
            step = 1;
        for (ImGuiKey k : {ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight, ImGuiKey_GamepadLStickLeft,
                           ImGuiKey_GamepadLStickRight, ImGuiKey_LeftArrow, ImGuiKey_RightArrow})
            if (ImGui::GetKeyData(k)->DownDuration > 1.0f) g_held = true;
        // left / right belong to the row (navigation would otherwise try to move sideways)
        for (ImGuiKey k : {ImGuiKey_GamepadDpadLeft, ImGuiKey_GamepadDpadRight, ImGuiKey_LeftArrow, ImGuiKey_RightArrow})
            ImGui::SetKeyOwner(k, ImGui::GetItemID());
    }
    if (foc) g_desc_focus = desc ? desc : "";
    if (hov) g_desc_hover = desc ? desc : "";
    if (g_desc_first.empty() && desc) g_desc_first = desc;

    ImDrawList *dl = ImGui::GetWindowDrawList();
    float r = 9 * g_scale, pad = 16 * g_scale, fs = ImGui::GetFontSize();
    dl->AddRectFilled(p, ImVec2(p.x + w, p.y + h), hov || foc ? IM_COL32(255, 255, 255, 22) : IM_COL32(0, 0, 0, 40), r);
    dl->AddRect(p, ImVec2(p.x + w, p.y + h), hov || foc ? (off ? IM_COL32(236, 194, 84, 120) : kGold)
                                                        : IM_COL32(255, 255, 255, off ? 18 : 38), r, 0,
                hov || foc ? 2.0f : 1.0f);
    std::string t = upper ? ui_upper(tr(label)) : tr(label);
    float ty = p.y + (h - fs) * 0.5f;
    ImU32 label_col = off ? IM_COL32(110, 110, 102, 255) : IM_COL32(240, 236, 224, 255);  // (greyed out: clearly dim)
    dl->AddText(ImVec2(p.x + pad, ty), label_col, t.c_str());
    float right = p.x + w - pad;  // (the value's right edge)
    if (arrows && !value.empty()) {  // ◀ value ▶, drawn (the fonts have no arrow glyphs); a click on one steps
        float aw = fs * 0.42f, gap = fs * 0.55f, cy = ty + fs * 0.52f;
        float rx = right - aw, lx = rx - gap - ImGui::CalcTextSize(value.c_str()).x - gap - aw;
        ImU32 ac = off ? IM_COL32(110, 110, 100, 255) : hov || foc ? kGold : IM_COL32(170, 170, 160, 255);
        dl->AddTriangleFilled(ImVec2(lx, cy), ImVec2(lx + aw, cy - aw * 0.75f), ImVec2(lx + aw, cy + aw * 0.75f), ac);
        dl->AddTriangleFilled(ImVec2(rx + aw, cy), ImVec2(rx, cy - aw * 0.75f), ImVec2(rx, cy + aw * 0.75f), ac);
        if (clicked && !off) {
            float mx = ImGui::GetIO().MousePos.x, hit = gap;
            if (mx >= lx - hit && mx <= lx + aw + hit) step = -1;
            else if (mx >= rx - hit && mx <= rx + aw + hit) step = 1;
        }
        right = rx - gap;
    }
    if (!value.empty()) {
        float vw = ImGui::CalcTextSize(value.c_str()).x, vx = right - vw;
        dl->AddText(ImVec2(vx, ty), off ? IM_COL32(110, 110, 102, 255) : changed ? IM_COL32(255, 255, 255, 255)
                                                                                 : IM_COL32(205, 205, 195, 255), value.c_str());
    }
    ImGui::PopID();
    return step;
}

#ifdef __ANDROID__
static float check_w(const char *a, const char *b) {  // a checkbox / radio and the longer of its two texts
    return ImGui::GetFrameHeight() + ImGui::GetStyle().ItemInnerSpacing.x +
           fmaxf(ImGui::CalcTextSize(tr(a)).x, ImGui::CalcTextSize(tr(b)).x) + 4;
}
#endif

bool opt_toggle(const char *label, bool *v, bool def, const char *desc) {
#ifdef __ANDROID__
    touch_begin(label, desc, true, check_w("Enabled", "Disabled"));
    bool changed = ImGui::Checkbox(tr(*v ? "Enabled" : "Disabled"), v);
    touch_end(); return changed;
#endif
    if (!row(label, *v ? "On" : "Off", *v != def, desc)) return false;  // (any step flips it)
    *v = !*v;
    return true;
}

bool opt_choice(const char *label, int *v, const char *const *names, int n, int def, const char *desc, bool wrap) {
    int cur = *v >= 0 && *v < n ? *v : 0;
#ifdef __ANDROID__
    touch_begin(label, desc);
    bool changed = false;
    if (ImGui::BeginCombo("##value", tr(names[cur]))) {
        ui_touch_scroll();
        for (int i = 0; i < n; i++) {
            if (ImGui::Selectable(tr(names[i]), i == cur, 0, ImVec2(0, ImGui::GetFontSize() * 2.1f))) { changed = *v != i; *v = i; }
            if (i == cur) ImGui::SetItemDefaultFocus();
        }
        ImGui::EndCombo();
    }
    if (int st = pad_step()) {
        int nv = cur + st;
        nv = wrap ? (nv + n) % n : nv < 0 ? 0 : nv >= n ? n - 1 : nv;
        if (nv != cur) *v = nv, changed = true;
    }
    touch_end(); return changed;
#endif
    int step = row(label, names[cur], cur != def, desc, true, true);
    if (!step) return false;
    int nv = cur + (step == 2 ? 1 : step);
    nv = wrap ? (nv + n) % n : nv < 0 ? 0 : nv >= n ? n - 1 : nv;
    if (nv == cur) return false;
    *v = nv;
    return true;
}

bool opt_slider(const char *label, float *v, float lo, float hi, float step, float def, const char *fmt, const char *desc) {
#ifdef __ANDROID__
    touch_begin(label, desc);
    float next = *v;
    bool changed = ImGui::SliderFloat("##value", &next, lo, hi, tr(fmt));
    if (changed) *v = fminf(hi, fmaxf(lo, lo + roundf((next - lo) / step) * step));
    if (int st = pad_step()) {
        float nv = fminf(hi, fmaxf(lo, *v + st * step));
        if (nv != *v) *v = nv, changed = true;
    }
    touch_end(); return changed;
#endif
    char buf[32];
    snprintf(buf, sizeof buf, fmt, *v);
    int s = row(label, buf, fabsf(*v - def) > step * 0.01f, desc, true, true);
    if (!s) return false;
    float eps = step * 0.01f, n = roundf(*v / step) * step + (s == 2 ? step : s * step);
    if (s == 2 && n > hi + eps) n = lo;  // (A / click past the top wraps to the bottom; left / right stop at the ends)
    *v = n < lo ? lo : n > hi ? hi : n;
    return true;
}

bool opt_int(const char *label, int *v, int lo, int hi, int step, int def, const char *fmt, const char *desc,
             const char *lo_name) {
#ifdef __ANDROID__
    touch_begin(label, desc);
    int next = *v;
    bool changed = ImGui::SliderInt("##value", &next, lo, hi, tr(lo_name && *v == lo ? lo_name : fmt));
    if (changed) { next = lo + (int)roundf((float)(next - lo) / step) * step; *v = next < lo ? lo : next > hi ? hi : next; }
    if (int st = pad_step()) {
        int nv = *v + st * step;
        nv = nv < lo ? lo : nv > hi ? hi : nv;
        if (nv != *v) *v = nv, changed = true;
    }
    touch_end(); return changed;
#endif
    char buf[48];
    if (lo_name && *v == lo) snprintf(buf, sizeof buf, "%s", lo_name);
    else snprintf(buf, sizeof buf, fmt, *v);
    int s = row(label, buf, *v != def, desc, true, true);
    if (!s) return false;
    int d = s == 2 ? step : s * step * (g_held && hi - lo > 40 * step ? 10 : 1);
    int n = *v + d;
    if (s == 2 && n > hi) n = lo;  // (A / click past the top wraps; left / right stop at the ends)
    n = n < lo ? lo : n > hi ? hi : n;
    if (n == *v) return false;
    *v = n;
    return true;
}

bool opt_button(const char *label, const char *desc) {
#ifdef __ANDROID__
    touch_begin(label, desc, false);
    bool clicked = ImGui::Button(tr(label), ImVec2(ImGui::CalcItemWidth(), 0));
    touch_end(); return clicked;
#else
    return row(label, "", false, desc) == 2;
#endif
}

bool opt_radio(const char *label, bool selected, const char *desc) {
#ifdef __ANDROID__
    touch_begin(label, desc, true, check_w("Selected", "Select"));
    bool touch_chosen = ImGui::RadioButton(tr(selected ? "Selected" : "Select"), selected);
    touch_end(); return touch_chosen && !selected;
#endif
    bool off = g_next_disabled;
    bool chosen = row(label, "", false, desc) == 2;
    ImVec2 a = ImGui::GetItemRectMin(), b = ImGui::GetItemRectMax();
    float r = ImGui::GetFontSize() * 0.32f, cx = b.x - 16 * g_scale - r, cy = (a.y + b.y) * 0.5f;
    ImDrawList *dl = ImGui::GetWindowDrawList();
    ImU32 col = off ? IM_COL32(150, 150, 140, 255) : selected ? kGold : IM_COL32(205, 205, 195, 255);
    dl->AddCircle(ImVec2(cx, cy), r, col, 0, 2.0f);
    if (selected) dl->AddCircleFilled(ImVec2(cx, cy), r * 0.55f, col);
    return chosen && !selected;
}

bool opt_action(const char *label, const char *value, const char *desc, bool upper) {
#ifdef __ANDROID__
    bool has_value = value && *value;
    touch_begin(label, desc, has_value);
    bool clicked = ImGui::Button(has_value ? value : tr(label), ImVec2(ImGui::CalcItemWidth(), 0));
    touch_end(); return clicked;
#else
    return row(label, value ? value : "", false, desc, upper) == 2;
#endif
}

static ImGuiID g_text_editing;  // the text row turned into a field (one at a time)
bool opt_text_editing(const char *label) { return g_text_editing && g_text_editing == ImGui::GetID(label); }

bool opt_text(const char *label, char *buf, size_t cap, const char *hint, const char *desc) {
#ifdef __ANDROID__
    ImGuiID touch_id = ImGui::GetID(label);
    touch_begin(label, desc);
    bool entered = ui_input_text("##text", buf, cap, ImGuiInputTextFlags_EnterReturnsTrue, tr(hint), label);
    if (ImGui::IsItemActive()) g_text_editing = touch_id;
    else if (g_text_editing == touch_id) g_text_editing = 0;
    touch_end(); return entered;
#endif
    ImGuiID &editing = g_text_editing;
    static int focus;        // frames left to give it the keyboard focus
    ImGuiID id = ImGui::GetID(label);
    if (editing != id) {
        if (row(label, buf[0] ? buf : (hint ? hint : ""), false, desc) == 2) editing = id, focus = 2;
        return false;
    }
    ImGui::PushID(label);
    ImGui::SetNextItemWidth(-1);
    if (focus > 0) ImGui::SetKeyboardFocusHere(), focus--;
    bool done = ui_input_text("##text", buf, cap, ImGuiInputTextFlags_EnterReturnsTrue, hint, label);
    if (ImGui::IsItemFocused()) g_desc_focus = desc ? desc : "";
    if (done || ui_input_text_cancelled() || (focus == 0 && !ImGui::IsItemActive() && !osk_is_open())) editing = 0;
    ImGui::PopID();
    return done;
}

void opt_end(void) {
    ImGui::PopStyleVar();
    if (const char *t = getenv("LARECOMP_OPT_SCROLL")) ImGui::SetScrollY(ImGui::GetScrollMaxY() * (float)atof(t));  // (test)
    ImGui::EndChild();
#ifdef __ANDROID__
    ImGui::PopID();
    return;
#endif
    // the description: the hovered row (mouse) wins, else the selected one (controller), else the last shown
    if (!g_desc_hover.empty()) g_desc_shown = g_desc_hover;
    else if (!g_desc_focus.empty()) g_desc_shown = g_desc_focus;
    else if (g_desc_shown.empty()) g_desc_shown = g_desc_first;
    ImGui::SameLine(0, 0);
    ImVec2 p = ImGui::GetCursorScreenPos(), avail = ImGui::GetContentRegionAvail();
    float gap = 24 * g_scale;
    ImGui::GetWindowDrawList()->AddLine(ImVec2(p.x + gap * 0.5f, p.y), ImVec2(p.x + gap * 0.5f, p.y + avail.y),
                                        IM_COL32(236, 194, 84, 110), 1.0f);
    ImGui::SetCursorScreenPos(ImVec2(p.x + gap, p.y));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(14 * g_scale, 6 * g_scale));
    ImGui::BeginChild("##desc", ImVec2(0, avail.y), ImGuiChildFlags_AlwaysUseWindowPadding, ImGuiWindowFlags_NoNav);
    ImGui::PopStyleVar();
    ImGui::SetWindowFontScale(1.3f);  // (the description reads at a glance)
    ImGui::PushTextWrapPos(0);
    ImGui::TextUnformatted(g_desc_shown.c_str());
    ImGui::PopTextWrapPos();
    ImGui::SetWindowFontScale(1.0f);
    ImGui::EndChild();
    ImGui::PopID();
}
