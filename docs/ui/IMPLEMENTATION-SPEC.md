# Android launcher and settings: implementation target

**For Claude:** implement the Android launcher and settings to match [the approved visual sketch](las-launcher-settings-reference.png). This is a corrective design task. The current code compiles but the home actions render too small, and the settings screen does not resemble the sketch closely enough. Treat the image as the visual target and this document as its sizing and behavior specification. The source code remains authoritative for game and input behavior.

![Approved launcher and settings sketch](las-launcher-settings-reference.png)

The image contains two separate **920 × 520** landscape screen examples, displayed side by side with captions. The screenshot is a mockup, not an app capture. The example shows a ready status and a Set up game files card together only to illustrate that card's appearance; the live UI must show that card only when setup is required or in progress.

## Deliverable

Implement the design in the actual Dear ImGui Android UI. Do not stop at a CSS/HTML mockup or a palette change. The home cards must be visibly larger than the current implementation, and the settings page must reproduce the sketch's **header, category rail, content cards, spacing and bottom Back bar**. Use the existing island artwork. Keep the desktop layout separate under `__ANDROID__`.

## Home screen geometry and appearance

Coordinates below are relative to the **left 920 × 520** example, whose top-left is `(20, 35)` in the combined image. Scale them as a composition, while enforcing minimum touch sizes and allowing content to scroll on short screens.

| Element | Sketch position / style | Implementation target |
| --- | --- | --- |
| Artwork | Full bleed, cottage and hero visible on right | Cover the entire screen without distortion. Crop around the centre of the provided art. |
| Text contrast | Dark green gradient on the left; subtler dark fade along the bottom | Keep the right half recognisably bright. The gradient should darken the text area, not blanket the whole illustration. |
| Brand | Eyebrow at about `(43, 38)`, title at `(40, 65)`, Android line below, thin rule at `y≈170` | Preserve this order and spacing. The title is prominent, cream coloured, and left aligned. |
| Action column | Sketch starts at `(28, 185)`; cards shown about `338 × 62` | **Increase** cards to roughly **400–440 wide and 72–80 high** at this 920 × 520 reference size. Use about 8–10 px between cards. Do not scale their text or hit region down merely to fit all four cards. |
| Play | Warm parchment gold, deep green title and description, rounded corner | Highest contrast action. Entire card is the touch target. |
| Settings / setup / quit | Dark green filled cards, cream title, muted green description, small right arrow | Same dimensions and alignment as Play; pressed/focused state clearly visible. No tiny text-only button beside the card. |
| Footer | Installation state and game version lower left; app version lower right | Use actual runtime values. Keep the footer visible and never overlap it with the actions. |

**Sizing rule:** at a 520 px high landscape canvas, the primary/secondary action's visible rectangle and touch target must be at least 72 px high; prefer about 76 px. At smaller logical layouts, maintain a comfortable physical touch target and let the action area scroll. When setup adds a fourth card, keep Quit reachable and the footer clear. On wider phones, avoid shrinking the action column simply because the screen is wide. The visual sketch is the starting composition; the larger card dimensions in this paragraph supersede its 62 px card height.

Use a title around 50–56 px, action title around 22–26 px, action description around 14–16 px, and footer text around 13–15 px at the 920 × 520 reference. Keep descriptions within the card and readable in both English and Portuguese. Do not place the card text under the right arrow. Prefer preserving line height and wrapping over shrinking fonts.

## Settings geometry and appearance

Coordinates below are relative to the **right 920 × 520** example, whose top-left is `(980, 35)` in the combined image.

| Element | Sketch position / style | Implementation target |
| --- | --- | --- |
| Surface | Rounded dark green panel from about `(15, 15)` to `(905, 505)` with thin warm gold edge | Settings should feel like one coherent panel over the dimmed game/launcher. Avoid multiple mismatched opaque boxes. |
| Header | “Settings” at about `(48, 48)`, close X at upper right | Heading about 32–36 px at reference size; close target at least 48 px. Reserve a clear band above categories/content. |
| Category rail | `(38, 91)` to `(282, 423)`, about 27% of inner width | Vertically scrollable. Labels about 16–18 px, row hit height at least 44 px. Selected row has green fill and a gold 4 px left marker. No “More options” gate. |
| Page heading | Starts near `(310, 97)` | Gold heading about 25–28 px with a thin divider below. |
| Section label | Starts near `(310, 153)` | Small uppercase gold/cream label with breathing room before the first option. |
| Option cards | First card near `(304, 180)`, about `560 × 73`; second near `y≈264` | Each option is a complete rounded dark green card with subtle border, **label upper left, description directly below, value/toggle aligned right**. At least 72 px high at reference size. Cards separated by about 10–12 px. |
| Back bar | `(38, 436)` to `(882, 489)`, about 53 px high | Separate full-width green bar below both panes; “← Back to game” or “← Back to start” left aligned. It never scrolls away with the options. |

The current Android option controls in `runtime/ui/option_rows.mm` place a heading, description and full-width control as separate vertical widgets. That is a key mismatch with the sketch. Rework **the Android row rendering** so a setting reads as one card with its control/value on the right. Preserve the actual checkbox, combo, slider, action and text-edit behavior, including disabled state and controller focus. Long descriptions may increase card height; the option pane scrolls vertically. Dropdown popups and the on-screen keyboard must remain usable.

Use the dark island palette from `runtime/ui/settings_theme.h`: approximately `#142E2B` surface, `#0D241F` rail, `#15342B` option cards, `#1C4637` Back bar, `#F2D496` heading, `#F0EBD4` main text and `#B5C8B1` supporting text. The sketch's shapes, hierarchy and relative spacing matter more than exact hexadecimal equality. Avoid the previous light-paper settings appearance and avoid plain ImGui defaults showing through.

## Runtime states and interaction

- **Ready:** Play active; Settings and Quit visible; Set up game files absent from the home actions. Game files remain manageable in Settings > Saves & files.
- **Missing/invalid game files:** Play disabled; Set up game files active; show the real cause in the status area.
- **Preparing:** Play follows the existing shader/setup rules; progress is real; prevent repeated setup requests. Layout must remain stable as status text changes.
- **Multiple installed versions:** preserve the Play card's left/right version selection for touch and controller; tapping the card body launches the selected version. Give the arrows their own reliable touch regions without making the overall card smaller.
- **Settings:** preserve current tab, disabled-page rules, game/prelaunch differences, touch drag scrolling, controller D-pad navigation, L/R tab cycling, Back/Escape, focus restoration and saving on close.
- **Quit and setup:** retain current confirmation, file chooser and progress flows. No placeholder controls, fabricated update banners, or fake continuation state.

Use `tr(...)` for user-facing text. Check English and Portuguese labels, especially long values and descriptions. Keep the existing Android touch controls' separate appearance unless this task explicitly needs a shared color token; the requested redesign is the launcher/settings UI.

## Code map and known gaps

| File | Work needed |
| --- | --- |
| `runtime/ui/launcher.mm` | Replace the current 69 × `s` home card and 430 × `s` width rule with responsive dimensions that match the enlarged target. Rework the fixed `225 × s` action start and footer spacing so cards do not overlap at short heights. Align text, arrow and multi-version hit regions with the final card geometry. |
| `runtime/ui/menu.mm` | Match the sketch's unified panel/header, category rail, selected state, page heading and fixed Back bar. Audit both launch-screen and in-game settings contexts. |
| `runtime/ui/option_rows.mm` | Redesign Android option rows as unified cards with inline descriptions and right-aligned controls; retain touch/controller behavior. This is required for the reference image to match. |
| `runtime/ui/settings_theme.h` | Centralise colors, border, rounding and spacing used by the settings components. |
| `docs/artwork/android-island.png` | Reuse the supplied background. |

`docs/ANDROID-UI-THEME.md` describes the project's art direction and existing flows. For this corrective pass, **this specification and image take precedence for visual layout**; the existing code takes precedence for functional behavior.

## Acceptance checks

1. Render the actual Android UI at **16:9, 20:9 and 21:9** landscape sizes. Capture both the home screen and the Video settings page at each size. Compare them beside the reference image, normalised to 920 × 520. A visual mock or native compilation alone does not satisfy this check.
2. Verify the home card visible height is at least 72/520 of the screen height at the reference composition and that its whole rectangle responds to touch. Check ready, missing-files and four-action states for footer overlap and clipping.
3. Verify the settings option label, description and value/toggle appear **inside the same outlined card**, with the value on the right. Verify the category rail and Back bar align as the sketch shows.
4. Check a long Portuguese string, a long game-version name, vertical swipes in both panes, a dropdown, slider, text input, controller focus and Back/Escape.
5. Build the Android native targets, then perform an on-device visual/touch check when device testing is authorised. Record screenshots and any remaining deviations in this document rather than declaring the sketch matched from compilation alone.

Do not publish a release solely because the UI compiles. First compare actual rendered screens with the sketch and resolve visible differences.

## Implementation status (2026-12-07)

Implemented in `launcher.mm`, `menu.mm`, `option_rows.mm` and `controls_ui.mm`, all under `__ANDROID__` (the desktop's preprocessed sources are unchanged):

- **Home:** cards 420 × 76 reference pixels (9 apart), the whole card is the touch target, title 24 px and description 15 px; brand at the sketch's positions (eyebrow y 38, title 54 px at y 56, rule at y 170, cards from y 185); the footer is anchored at the bottom and the cards sit in a column above it. With four cards (Set up game files) they take the spec's smallest size (72 px, 8 apart), start higher and the rule over them is left out, so all four show above the footer without scrolling; the column still scrolls on a screen too short even for that. The version arrows' touch areas span the card's height.
- **Settings:** one panel, 88% of the screen and centred (a margin on every side, at the user's request, in place of the earlier full-height window); category rail 27% wide with a small gold CATEGORIES label and 46 px rows (green fill and a gold 4 px marker on the selected one, no row left lit after a finger lifts); gold page heading (26 px) with a divider; a fixed Back bar 53 px high with a drawn arrow and a left-aligned label. The Game Files window takes the same size.
- **Options:** each `opt_*` row is one outlined card (label upper left, description under it, control on the right and vertically centred, at least 72 px high, 11 px apart); sub-options are no longer indented, so all cards share one left edge. A card holding only a label centres it, as its control. The controller's cursor outlines the whole card in gold and scrolls all of it into view; entering a page puts it on the first card with the page at its top (section label included).
- **Pages that are not option rows:** the Controls page uses the same cards (its movement, controller, button prompt and language rows; the on-screen controls' layout with buttons, sliders and toggles; the controller bindings table and the menu keys in cards of their own), and Saves & files puts each section in one card under its gold label. Both scroll under a fixed page heading, as the option pages. A on the Saves & files category puts the controller's cursor on its first button (before, that page had no option rows to take it).

Checked on the POCO F7 Ultra (3200 × 1440, 20:9) in Portuguese, with two installed releases, and the earlier restyle on the Redmi Note 12 Pro+ (2400 × 1080, 20:9) in English. The Controls, Saves & files and Video pages, touch scrolling started on a card, Back to start and the in-game menu (Controls page, the layout editor enabled) were checked on the POCO afterwards. The home screen and Settings were also rendered at 16:9 (2560 × 1440) and 21:9 (3200 × 1372) on it: the cards, the 88% panel and the Back bar keep their proportions.

Remaining deviations and checks not yet done:

- The missing-files (four cards) state and the controller focus were checked on the POCO (an empty data folder; the D-pad through `adb shell input keyevent`). Not yet seen: the controller bindings table with a real controller connected.
- On Saves & files, Down from a section's last button can land on the category rail when the next section's first button is out of view (the rail and the page share navigation, so the d-pad moves straight between them). Older than this layout; left as it is.
