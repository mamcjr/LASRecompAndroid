#pragma once
// Android: the project's Discord server (README.md's badge), a blurple pill with the logo and "Discord" at the top right
// of the start screen and at the right of the Settings headers (the start screen's and the in-game menu's, before the
// close X). Tapped, the caller opens DISCORD_INVITE with SDL_OpenURL: the Discord app or the browser. "Discord" is a
// name: no translations.
#ifdef __ANDROID__
#include "imgui.h"

#define DISCORD_INVITE "https://discord.gg/XvfThEkx8S"

// The logo (Discord's mark, its 127 x 96 outline with the arcs as curves), w pixels wide, centred on c; eyes in `eyes`
inline void discord_logo(ImDrawList *dl, ImVec2 c, float w, ImU32 body, ImU32 eyes) {
    float s = w / 127.14f;
    ImVec2 o(c.x - 63.57f * s, c.y - 48.18f * s);
    auto P = [&](float x, float y) { return ImVec2(o.x + x * s, o.y + y * s); };
    dl->PathLineTo(P(107.7f, 8.07f));
    dl->PathBezierQuadraticCurveTo(P(95, 3), P(81.47f, 0));
    dl->PathLineTo(P(78.11f, 6.83f));
    dl->PathBezierQuadraticCurveTo(P(63.57f, 4.65f), P(49, 6.83f));
    dl->PathLineTo(P(45.64f, 0));
    dl->PathBezierQuadraticCurveTo(P(32.2f, 3), P(19.39f, 8.09f));
    dl->PathBezierCubicCurveTo(P(2.79f, 32.65f), P(-1.71f, 56.6f), P(0.54f, 80.21f));
    dl->PathBezierQuadraticCurveTo(P(14.5f, 91), P(32.71f, 96.36f));
    dl->PathLineTo(P(39.6f, 85.25f));
    dl->PathLineTo(P(28.75f, 80.07f));
    dl->PathLineTo(P(31.41f, 78.07f));
    dl->PathBezierQuadraticCurveTo(P(63.57f, 92.4f), P(95.73f, 78.07f));
    dl->PathLineTo(P(98.39f, 80.07f));
    dl->PathLineTo(P(87.52f, 85.26f));
    dl->PathLineTo(P(94.41f, 96.36f));
    dl->PathBezierQuadraticCurveTo(P(112.6f, 91), P(126.6f, 80.22f));
    dl->PathBezierCubicCurveTo(P(129.24f, 52.84f), P(122.09f, 29.11f), P(107.7f, 8.07f));
    dl->_Path.pop_back();  // (back at the start: the outline closes itself)
    // (traced anticlockwise on screen; ImGui's anti-aliased fill wants clockwise, or the edge comes out hard)
    for (int i = 0, j = dl->_Path.Size - 1; i < j; i++, j--) { ImVec2 t = dl->_Path[i]; dl->_Path[i] = dl->_Path[j]; dl->_Path[j] = t; }
    dl->PathFillConcave(body);
    dl->AddEllipseFilled(P(42.45f, 53), ImVec2(11.4f * s, 12.7f * s), eyes);
    dl->AddEllipseFilled(P(84.69f, 53), ImVec2(11.4f * s, 12.7f * s), eyes);
}

// The pill's size for a height h: the logo and "Discord" in `font` at fs pixels, k the screen's scale
inline ImVec2 discord_size(ImFont *font, float fs, float h, float k) {
    return ImVec2(h * 0.4f + h * 0.62f + 8 * k + font->CalcTextSizeA(fs, FLT_MAX, 0, "Discord").x + h * 0.4f, h);
}

// Drawn with its top left at p (screen space); true when tapped / chosen with the controller. The touch area is at
// least 48 dp tall (k per dp), the pill centred in it.
inline bool discord_button(ImVec2 p, ImFont *font, float fs, float h, float k) {
    ImVec2 sz = discord_size(font, fs, h, k), b(p.x + sz.x, p.y + h);
    float th = fmaxf(h, 48 * k);
    ImVec2 keep = ImGui::GetCursorScreenPos();
    ImGui::SetCursorScreenPos(ImVec2(p.x, p.y - (th - h) * 0.5f));
    ImGui::PushStyleColor(ImGuiCol_NavCursor, ImVec4(0, 0, 0, 0));  // (its own ring below, around the pill)
    bool hit = ImGui::InvisibleButton("##discord", ImVec2(sz.x, th), ImGuiButtonFlags_EnableNav);
    ImGui::PopStyleColor();
    ImU32 ring = ImGui::GetColorU32(ImGuiCol_NavCursor);
    bool foc = ImGui::IsItemFocused() && ImGui::GetIO().NavVisible, hov = ImGui::IsItemHovered() || ImGui::IsItemActive();
    ImGui::SetCursorScreenPos(keep);  // (the caller's layout goes on where it was)
    ImDrawList *dl = ImGui::GetWindowDrawList();
    ImU32 fill = hov ? IM_COL32(0x6D, 0x78, 0xF5, 0xFF) : IM_COL32(0x58, 0x65, 0xF2, 0xFF);
    dl->AddRectFilled(p, b, fill, h * 0.5f);
    float lw = h * 0.62f, cy = p.y + h * 0.5f;
    discord_logo(dl, ImVec2(p.x + h * 0.4f + lw * 0.5f, cy), lw, IM_COL32_WHITE, fill);
    dl->AddText(font, fs, ImVec2(p.x + h * 0.4f + lw + 8 * k, cy - fs * 0.5f), IM_COL32_WHITE, "Discord");
    if (foc) {
        float o = 3 * k;
        dl->AddRect(ImVec2(p.x - o, p.y - o), ImVec2(b.x + o, b.y + o), ring, h * 0.5f + o, 0, 3 * k);
    }
    return hit;
}
#endif
