#pragma once
#include "imgui.h"

// Android settings: the island at dusk, with parchment gold and leaf-green accents.
// Scoped so the launcher, touch controls and performance overlay retain their own styles.
inline void settings_theme_apply() {
#ifdef __ANDROID__
    ImVec4 *c = ImGui::GetStyle().Colors;
    const ImVec4 ink(0.94f, 0.92f, 0.83f, 1), dusk(0.08f, 0.18f, 0.17f, 0.97f);
    const ImVec4 leaf(0.20f, 0.37f, 0.29f, 1), selected(0.29f, 0.49f, 0.35f, 1);
    const ImVec4 gold(0.88f, 0.75f, 0.47f, 1);
    c[ImGuiCol_Text] = ink;
    c[ImGuiCol_TextDisabled] = ImVec4(0.62f, 0.67f, 0.60f, 1);
    c[ImGuiCol_WindowBg] = c[ImGuiCol_ChildBg] = dusk;
    c[ImGuiCol_PopupBg] = ImVec4(0.11f, 0.23f, 0.20f, 1);
    c[ImGuiCol_Border] = ImVec4(0.68f, 0.61f, 0.42f, 0.42f);
    c[ImGuiCol_FrameBg] = ImVec4(0.15f, 0.30f, 0.25f, 1);
    c[ImGuiCol_FrameBgHovered] = c[ImGuiCol_ButtonHovered] = c[ImGuiCol_HeaderHovered] = leaf;
    c[ImGuiCol_FrameBgActive] = c[ImGuiCol_ButtonActive] = c[ImGuiCol_HeaderActive] = selected;
    c[ImGuiCol_Button] = ImVec4(0.15f, 0.29f, 0.24f, 1);
    c[ImGuiCol_Header] = selected;
    c[ImGuiCol_CheckMark] = gold;
    c[ImGuiCol_SliderGrab] = gold;
    c[ImGuiCol_SliderGrabActive] = ink;
    c[ImGuiCol_Separator] = ImVec4(0.67f, 0.59f, 0.40f, 0.30f);
    c[ImGuiCol_SeparatorHovered] = c[ImGuiCol_SeparatorActive] = gold;
    c[ImGuiCol_ScrollbarBg] = ImVec4(0.06f, 0.15f, 0.14f, 0.7f);
    c[ImGuiCol_ScrollbarGrab] = ImVec4(0.35f, 0.51f, 0.39f, 1);
    c[ImGuiCol_ScrollbarGrabHovered] = c[ImGuiCol_ScrollbarGrabActive] = gold;
    c[ImGuiCol_NavCursor] = gold;
    c[ImGuiCol_TextSelectedBg] = ImVec4(0.72f, 0.62f, 0.35f, 0.35f);
    c[ImGuiCol_TextLink] = gold;
    c[ImGuiCol_TableHeaderBg] = ImVec4(0.16f, 0.29f, 0.24f, 1);
    c[ImGuiCol_TableBorderStrong] = c[ImGuiCol_Border];
    c[ImGuiCol_TableBorderLight] = c[ImGuiCol_Separator];
    c[ImGuiCol_TableRowBg] = ImVec4(0, 0, 0, 0);
    c[ImGuiCol_TableRowBgAlt] = ImVec4(0.65f, 0.73f, 0.49f, 0.06f);
#endif
}

struct SettingsThemeScope {
    ImGuiStyle saved;
    SettingsThemeScope() : saved(ImGui::GetStyle()) { settings_theme_apply(); }
    ~SettingsThemeScope() { ImGui::GetStyle() = saved; }
};

inline ImVec4 settings_title_color() {
#ifdef __ANDROID__
    return ImVec4(0.95f, 0.83f, 0.58f, 1);
#else
    return ImVec4(0.93f, 0.76f, 0.33f, 1);
#endif
}

inline void settings_theme_frame(float scale) {
#ifdef __ANDROID__
    ImVec2 p = ImGui::GetWindowPos(), sz = ImGui::GetWindowSize();
    ImDrawList *dl = ImGui::GetWindowDrawList();
    dl->PushClipRect(p, ImVec2(p.x + sz.x, p.y + sz.y), true);
    const ImU32 wood = IM_COL32(30, 75, 57, 255), trim = IM_COL32(195, 171, 110, 180);
    float inset = 3 * scale;
    dl->AddRect(ImVec2(p.x + inset, p.y + inset), ImVec2(p.x + sz.x - inset, p.y + sz.y - inset),
                wood, 14 * scale, 0, 3 * scale);
    inset = 9 * scale;
    dl->AddRect(ImVec2(p.x + inset, p.y + inset), ImVec2(p.x + sz.x - inset, p.y + sz.y - inset),
                trim, 9 * scale, 0, scale);
    dl->PopClipRect();
#endif
}

inline ImVec4 settings_warning_color() {
#ifdef __ANDROID__
    return ImVec4(1.0f, 0.65f, 0.46f, 1);
#else
    return ImVec4(1, 0.5f, 0.4f, 1);
#endif
}
