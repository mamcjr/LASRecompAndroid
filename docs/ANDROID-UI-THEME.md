# LAS Recomp Android UI theme

This records the art direction and existing flows for launcher and settings work. The December 2026 implementation still differs from the approved sketch. For the corrective visual target and measurable acceptance checks, use [ui/IMPLEMENTATION-SPEC.md](ui/IMPLEMENTATION-SPEC.md). The sketch is illustrative rather than an app capture; inspect the source before changing behavior.

## Visual direction

Use the toy-like miniature island style of *Link's Awakening*: rounded forms, lush greens, warm parchment gold, and legible cream text. The launcher shows the original fan illustration in [`artwork/android-island.png`](artwork/android-island.png). Its left side has a deep green gradient for readable text while the cottage, water, and Android hero remain visible at the right. The settings and setup surfaces use dark island-green panels, a thin gold/wood frame, gold headings, cream labels, and brighter green for active controls.

The layout takes its hierarchy from the launchers of my other Android ports: a compact brand area, a clear primary Play action, secondary actions with descriptions, installation state, and app version. It is adapted to LAS assets and flows rather than copying Sheikah/Zonai imagery. Keep labels alongside any decorative symbols; icons must not be the only way to identify an action.

Current color values are defined in code. Key colors:

| Purpose | Current value | Source |
| --- | --- | --- |
| Launcher left gradient | `#08231D`, fading to transparent | `runtime/ui/launcher.mm` |
| Primary Play card | `#EED799` | `runtime/ui/launcher.mm` |
| Secondary card | `#0C3028` | `runtime/ui/launcher.mm` |
| Settings surface | approximately `#142E2B` | `runtime/ui/settings_theme.h` |
| Gold headings | approximately `#F2D496` | `runtime/ui/settings_theme.h` |
| Main text | approximately `#F0EBD4` | `runtime/ui/settings_theme.h` |

These are values in the current source, not proof that the current screen matches the sketch. The settings palette is set through Dear ImGui's `ImGuiStyle` colors, so a screenshot can differ slightly due to transparency over the game or background art.

## Screens and interaction

- **Start screen:** full-screen landscape art; small “THE LEGEND OF ZELDA” eyebrow; “LAS Recompiled” and Android identity; large rounded action cards. Play is gold, Settings and conditional Set up game files are green. Quit remains a separate action. Real installation/shader status and the app/game versions remain visible near the bottom.
- **Settings, before launch and in game:** the same dark theme, title and close action, all available categories in a vertically scrollable left rail, selected category marked by a gold edge, scrollable options on the right, and a persistent Back to start / Back to game button. A category may be disabled when its underlying feature requires a running game.
- **Game files setup:** uses the same dark surface and border. Its chooser, progress, failure, and deletion flows remain the existing ones.
- **Touch and controller:** large targets, scrollable category and option panes, visible focus, D-pad navigation, L/R category switching, B/Escape back, and touch drag cancellation must keep working. The desktop keeps its separate tab layout.

## Behavior to preserve

- Play is enabled only when the selected game files are ready and no save operation blocks launch. The first-play dialogs and shader preparation behavior are unchanged.
- Set up game files appears on the start screen only when setup is needed or busy; installed files are managed in Settings > Saves & files. Do not show a permanently enabled setup card in a ready state.
- When multiple game releases are installed, the Play label's left/right arrows and controller left/right cycle releases; pressing the main card starts the selected one.
- Settings returns focus to the Settings card. The current tab and the prelaunch/in-game availability rules remain intact.
- Quit uses the existing exit path. Do not add dummy controls or invented update/continuation states to the live UI.
- Preserve translation calls (`tr(...)`) and avoid fitting text only for English. New labels need localization work.

## Source map

| File | Responsibility |
| --- | --- |
| `runtime/ui/launcher.mm` | Background gradients, title, action cards, setup and settings entry, status/version, Play/version handling |
| `runtime/ui/menu.mm` | Category rail, option page dispatch, in-game settings frame, back/close behavior |
| `runtime/ui/settings_theme.h` | Scoped Android colors, settings title, window frame |
| `runtime/ui/option_rows.mm` | Option controls and their touch layout |
| `runtime/ui/touch_controls.mm` | In-game touch controls; a separate visual system from this launcher/settings pass |
| `docs/artwork/README.md` | Origin and prompt for the fan-made launcher background |
| `docs/ANDROID-TOUCH-SETTINGS.md` | Touch-scrolling behavior and prior implementation details |

Android assets are bundled from `docs/artwork/android-island.png` into the launcher resources by the Gradle build. Prefer reusing this asset for small UI revisions; document the origin of any replacement art.

## Validation status

Checked on a 20:9 phone (POCO F7 Ultra) after the corrective pass of [ui/IMPLEMENTATION-SPEC.md](ui/IMPLEMENTATION-SPEC.md); its "Implementation status" lists what was rendered and what is still open (16:9 and 21:9, the four-card state, the in-game menu, controller focus).
