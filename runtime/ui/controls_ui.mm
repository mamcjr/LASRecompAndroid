// Control remapping editor (runtime/input_bind.h), shared by the in-game menu's Controls tab (menu.mm) and the start
// screen's Controls page (launcher.mm): a table of Switch inputs with the controller button and the key bound to
// each. Select a binding, then press the new button / key (Esc or 5 s without a press cancels; a button already in
// use swaps over). Drawn in whichever ImGui context is current.
#include <SDL3/SDL.h>
#include <stdio.h>

#include "i18n.h"
#include "imgui.h"
#include "settings_theme.h"

extern "C" {
#include "../input_bind.h"
#include "../settings.h"
}

static void cell(int dev, int slot, int fam, int cap_dev, int cap_slot, int ms_left) {
    char lbl[96];
    bool waiting = cap_dev == dev && cap_slot == slot;
    if (waiting) snprintf(lbl, sizeof lbl, tr("Press %s...  %d##%d_%d"), tr(dev == BIND_DEV_PAD ? "a button" : "a key"),
                          (ms_left + 999) / 1000, dev, slot);
    else snprintf(lbl, sizeof lbl, "%s##%d_%d", dev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[slot], fam) :
                                                 bind_key_label(g_bind_key[slot]), dev, slot);
    // changed from the default: gold text; the same button / key on two inputs (a hand-edited larecomp.ini): red
    const int16_t *t = dev == BIND_DEV_PAD ? g_bind_pad : g_bind_key;
    int n = dev == BIND_DEV_PAD ? BIND_PAD_COUNT : BIND_KEY_COUNT, pushed = 0;
    bool dup = false;
    for (int i = 0; i < n; i++) dup |= i != slot && t[i] == t[slot] && t[slot] > (dev == BIND_DEV_PAD ? -1 : 0);
    if (waiting) { ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.55f, 0.42f, 0.12f, 1)); pushed++; }
    else if (dup) { ImGui::PushStyleColor(ImGuiCol_Button, ImVec4(0.55f, 0.16f, 0.12f, 1)); pushed++; }
#ifdef __ANDROID__
    if (waiting || dup || !bind_is_default_slot(dev, slot)) {
        ImGui::PushStyleColor(ImGuiCol_Text, waiting || dup ? ImVec4(1, 0.96f, 0.84f, 1) : settings_title_color());
        pushed++;
    }
#else
    if (!bind_is_default_slot(dev, slot)) { ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(0.98f, 0.82f, 0.38f, 1)); pushed++; }
#endif
    if (ImGui::Button(lbl, ImVec2(-FLT_MIN, 0))) {
        if (waiting) bind_capture_cancel();
        else bind_capture_begin(dev, slot);
    }
    ImGui::PopStyleColor(pushed);
    if (waiting && !ImGui::IsItemVisible()) ImGui::SetScrollHereY(0.5f);  // (a capture started by a test hook)
}

#ifdef __ANDROID__
extern "C" bool touch_edit_available(void);  // ui/touch_controls.mm
extern "C" void touch_edit_begin(void);
extern "C" void touch_layout_reset(void);

// No controller: the on-screen controls' layout instead of bindings (Android has no keyboard to bind, as a rule)
static void touch_layout_draw(void) {
    ImGui::TextUnformatted(tr("No controller connected: the on-screen controls"));
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("Move the buttons and the stick where your thumbs like them. Connect a controller to remap "
                                 "its buttons instead."));
    ImGui::PopTextWrapPos();
    ImGui::Spacing();
    bool can = touch_edit_available();
    ImGui::BeginDisabled(!can);
    if (ImGui::Button(tr("Edit touch layout"), ImVec2(-1, 0))) touch_edit_begin();
    ImGui::EndDisabled();
    bool def = true;
    for (int i = 0; i < TOUCH_NCTL; i++) def &= g_settings.touch_pos[i][0] < 0;
    ImGui::BeginDisabled(def);
    if (ImGui::Button(tr("Reset layout to defaults"), ImVec2(-1, 0))) touch_layout_reset();
    ImGui::EndDisabled();
    if (!can) ImGui::TextDisabled("%s", tr(g_settings.touch_controls ? "Get into the game to edit the layout."
                                                                     : "Turn on Touch controls (Video tab) to edit the layout."));
    ImGui::Spacing();
    float sz = g_settings.touch_scale * 100, op = g_settings.touch_opacity * 100;
    ImGui::TextUnformatted(tr("Button size"));
    ImGui::SetNextItemWidth(-1);
    if (ImGui::SliderFloat("##Size", &sz, 60, 160, "%.0f%%")) g_settings.touch_scale = sz / 100;
    if (ImGui::IsItemDeactivatedAfterEdit()) settings_save();
    ImGui::TextUnformatted(tr("Opacity"));
    ImGui::SetNextItemWidth(-1);
    if (ImGui::SliderFloat("##Opacity", &op, 20, 100, "%.0f%%")) g_settings.touch_opacity = op / 100;
    if (ImGui::IsItemDeactivatedAfterEdit()) settings_save();
    ImGui::Spacing();
    // (both from LASRecomp-Android-Plus, MIT)
    if (ImGui::Checkbox(tr("Fixed stick"), &g_settings.touch_stick_fixed)) settings_save();
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("The stick stays where the layout puts it. Off: it starts wherever your thumb lands on the "
                                 "left of the screen."));
    ImGui::PopTextWrapPos();
    if (ImGui::Checkbox(tr("Only the buttons the game uses"), &g_settings.touch_context)) settings_save();
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("B, R and L show once Link has the sword, the shield and the Pegasus Boots, X and Y once "
                                 "an item is on them, and ZL / ZR (the game doesn't use them) only if you moved them. The "
                                 "item screen and the title show them all."));
    ImGui::PopTextWrapPos();
    // (from LASRecomp-Android-Plus, MIT: ui/touch_controls.mm bubble_ctl)
    if (ImGui::Checkbox(tr("Buttons with the item icons"), &g_settings.touch_icons)) settings_save();
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr("Blue bubbles with the game's own icons: the sword on B, the shield on R, the Pegasus Boots "
                                 "on L and the equipped items on X and Y, with the button's letter on a badge. Off: the "
                                 "island look."));
    ImGui::PopTextWrapPos();
}
#endif

extern "C" void controls_bindings_draw(float scale) {
    (void)scale;
#ifdef __ANDROID__
    if (!input_pad_present()) { touch_layout_draw(); return; }  // (a gamepad with no axes doesn't count: hle/input.c)
    const bool keys = false;  // (bindings: the controller's only)
#else
    const bool keys = true;
#endif
    int fam = bind_label_family();
    static const char *const fam_name[] = {"Nintendo", "Xbox", "PlayStation"};
    int n = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&n);
    const char *pad_name = ids && n > 0 ? SDL_GetGamepadNameForID(ids[0]) : NULL;
    char line[200];
    if (n > 0) snprintf(line, sizeof line, tr("Controller: %s  (%s button names)"), pad_name ? pad_name : tr("connected"), fam_name[fam % 3]);
    else snprintf(line, sizeof line, tr("No controller connected  (%s button names shown)"), fam_name[fam % 3]);
    SDL_free(ids);
    ImGui::TextUnformatted(line);
    ImGui::PushTextWrapPos(0);
    ImGui::TextDisabled("%s", tr(keys ? "Select a binding, then press the new button or key. Esc (or 5 seconds) cancels. A button "
                               "that's already in use swaps with the old one."
                             : "Select a binding, then press the new button. 5 seconds without a press cancel. A button "
                               "that's already in use swaps with the old one."));
    ImGui::PopTextWrapPos();

    int cd, cs, ms;
    bind_capture_active(&cd, &cs, &ms);
    // a finished capture: say what happened, keep larecomp.ini current
    static int seen_serial = -1;
    static char msg[200];
    int rdev, rslot, rother, serial;
    int kind = bind_last_result(&rdev, &rslot, &rother, &serial);
    if (seen_serial < 0) seen_serial = serial;
    if (serial != seen_serial) {
        seen_serial = serial;
        const char *now = rslot < 0 ? "" : rdev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[rslot], fam) : bind_key_label(g_bind_key[rslot]);
        if (kind == 5) snprintf(msg, sizeof msg, tr("%s bindings reset to the defaults."), tr(rdev == BIND_DEV_PAD ? "Controller" : "Keyboard"));
        else if (kind == 1) snprintf(msg, sizeof msg, tr("%s is now %s."), bind_input_name(rslot), now);
        else if (kind == 2)
            snprintf(msg, sizeof msg, tr("%s is now %s; %s moved to %s (swapped)."), bind_input_name(rslot), now,
                     bind_input_name(rother), rdev == BIND_DEV_PAD ? bind_pad_label(g_bind_pad[rother], fam) : bind_key_label(g_bind_key[rother]));
        else if (kind == 3) snprintf(msg, sizeof msg, tr("Cancelled: %s unchanged."), bind_input_name(rslot));
        else if (kind == 4) snprintf(msg, sizeof msg, tr("Nothing pressed: %s unchanged."), bind_input_name(rslot));
        if (kind == 1 || kind == 2 || kind == 5) settings_save();
    }
    if (msg[0]) ImGui::TextColored(settings_title_color(), "%s", msg);

    if (ImGui::BeginTable("##binds", keys ? 3 : 2, ImGuiTableFlags_RowBg | ImGuiTableFlags_SizingStretchProp | ImGuiTableFlags_PadOuterX)) {
        ImGui::TableSetupColumn("Switch", ImGuiTableColumnFlags_WidthStretch, 1.0f);
        ImGui::TableSetupColumn(tr("Controller"), ImGuiTableColumnFlags_WidthStretch, 1.3f);
        if (keys) ImGui::TableSetupColumn("Keyboard", ImGuiTableColumnFlags_WidthStretch, 1.3f);
        ImGui::TableHeadersRow();
        // in the order a player thinks of them: face buttons, shoulders, Plus / Minus, d-pad, sticks
        static const int order[] = {BIND_A, BIND_B, BIND_X, BIND_Y, BIND_L, BIND_R, BIND_ZL, BIND_ZR, BIND_PLUS,
                                    BIND_MINUS, BIND_UP, BIND_DOWN, BIND_LEFT, BIND_RIGHT, BIND_LSTICK, BIND_RSTICK,
                                    BIND_LS_UP, BIND_LS_DOWN, BIND_LS_LEFT, BIND_LS_RIGHT, BIND_RS_UP, BIND_RS_DOWN,
                                    BIND_RS_LEFT, BIND_RS_RIGHT};
        for (int slot : order) {
            if (!keys && slot >= BIND_PAD_COUNT) continue;  // (stick directions: keyboard only)
            ImGui::TableNextRow();
            ImGui::TableNextColumn();
            ImGui::AlignTextToFramePadding();
            ImGui::TextUnformatted(bind_input_name(slot));
            ImGui::TableNextColumn();
            if (slot < BIND_PAD_COUNT) cell(BIND_DEV_PAD, slot, fam, cd, cs, ms);
            else ImGui::TextDisabled("%s", tr(slot < BIND_RS_UP ? "Left stick" : "Right stick"));
            if (!keys) continue;
            ImGui::TableNextColumn();
            cell(BIND_DEV_KEY, slot, fam, cd, cs, ms);
        }
        ImGui::EndTable();
    }
    ImGui::Spacing();
#ifdef __ANDROID__
    {   // (hle/bindings.c bind_set_face_by_label; from LASRecomp-Android-Plus)
        bool lbl = bind_face_by_label();
        if (ImGui::Checkbox(tr("Face buttons by their letters (Xbox-style pads, handhelds)"), &lbl)) {
            bind_capture_cancel();
            bind_set_face_by_label(lbl);
            settings_save();
        }
        ImGui::PushTextWrapPos(0);
        ImGui::TextDisabled("%s", tr("On: the button labelled A on an Xbox-style pad or handheld (the bottom one; Cross on a "
                                     "PlayStation pad) is the game's A. Off: by position, as on a Switch - A is the right "
                                     "button."));
        ImGui::PopTextWrapPos();
        ImGui::Spacing();
    }
#endif
    ImGui::BeginDisabled(bind_is_default(BIND_DEV_PAD));
    if (ImGui::Button(tr("Reset controller to defaults"))) { bind_capture_cancel(); bind_reset(BIND_DEV_PAD); }
    ImGui::EndDisabled();
    if (keys) {
        ImGui::SameLine();
        ImGui::BeginDisabled(bind_is_default(BIND_DEV_KEY));
        if (ImGui::Button("Reset keyboard to defaults")) { bind_capture_cancel(); bind_reset(BIND_DEV_KEY); }
        ImGui::EndDisabled();
    }
    ImGui::PushTextWrapPos(0);
#ifdef __ANDROID__
    ImGui::TextDisabled("%s", tr("Bindings apply to the game only. Menus keep the fixed layout (right face button select, bottom "
                        "face button back), and the in-game menu always opens with the back button or the menu button "
                        "on the screen, or the controller's Back + Start held together, or its Home / Guide button - so "
                        "this page can't be locked out. The game's button icons follow the controller bindings."));
#else
    ImGui::TextDisabled("Bindings apply to the game only. Menus keep the fixed layout (right face button / Enter "
                        "select, bottom face button / Esc back), and the in-game menu always opens with F1 or Esc, or "
                        "the controller's Back + Start held together, or its Home / Guide button - so this page can't be "
                        "locked out. The game's button icons follow the controller bindings.");
#endif
    ImGui::PopTextWrapPos();
}
