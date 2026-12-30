# LAS Recomp for Android

**English** | [Português](README.pt-BR.md)

[![Discord](https://img.shields.io/badge/Discord-Mamcjr%20Ports-5865F2?logo=discord&logoColor=white)](https://discord.gg/XvfThEkx8S) [![PlayPorted](https://playported.com/badge.svg)](https://playported.com/ports/3265-the-legend-of-zelda-links-awakening/)

> [!WARNING]
> **This project is moving to [ReAwakening](https://github.com/peiikai/LASRecomp).** After talking with peiikai, the
> author of the original project, LASRecompAndroid is being discontinued and its work is being merged into peiikai's
> own ReAwakening (formerly LAS Recomp), which already runs on Android. **0.5.15 is the last release here: the next
> ones come out in [peiikai's repository](https://github.com/peiikai/LASRecomp/releases).** The move is tracked in
> [peiikai/LASRecomp#1067](https://github.com/peiikai/LASRecomp/issues/1067).
>
> **Before you switch, [export your saves](#importing-and-exporting-saves)** and keep the ZIP outside the app (in Downloads,
> for example). The two apps can't be installed over each other, and uninstalling this one deletes your saves and the
> game files. ReAwakening can import that ZIP in its nightly builds, and in its releases from 0.7 on (0.6.4 can't yet).

An Android port of **[LAS Recomp](https://github.com/peiikai/LASRecomp)** by peiikai: a static recompilation of
*The Legend of Zelda: Link's Awakening* (Nintendo Switch, 2019). As in the original project, this is **not
emulation**: the Switch code becomes native ARM64 code, and the game's graphics (NVN) are translated to Vulkan.
For the PC versions (Windows, macOS, Linux), features and the randomizer, see the
[original repository](https://github.com/peiikai/LASRecomp).

> [!IMPORTANT]
> Like the original, this port was made almost entirely with AI: the porting work was written by Claude (Opus 5.5,
> by Anthropic, through Claude Code), with subsequent development assisted by **GPT Astra** and **GPT Sol 6.1**
> (OpenAI, through Codex), directed, tested and reviewed by a human. You run the code at your own discretion.

> [!WARNING]
> **Experimental.** Get the APK from the [Releases](https://github.com/mamcjr/LASRecompAndroid/releases) page:
> everything else (your game files, the game code, the driver) is set up from the app, on the phone. The full plan,
> the state of each phase and the measurements are in [docs/ANDROID-PORT.md](docs/ANDROID-PORT.md) (in Portuguese).

> [!NOTE]
> **No game files are included**, and the app contains nothing from the game. You need your own legally obtained
> copy of the extracted game files of *Link's Awakening* **v1.0.0, v1.0.1 or v1.1.0**. Instructions on how to obtain
> them will not be provided.

## Support the project

If you'd like to support the ongoing work on this port, you can sponsor it on GitHub, Ko-fi, Buy Me a Coffee or via **Pix**.
Supporting is entirely optional: every release stays free and the same for everyone, with nothing exclusive for
sponsors.

Current goal: buy a **POCO X7 Pro ($455)**, a test device equipped with a MediaTek Dimensity SoC and Mali GPU to improve testing and optimize performance across all our ports (BOTWRecompAndroid, TOTKDroid, LASRecompAndroid, and Swap2-Native). The badge below shows total donations received across all platforms; I update it by hand.

[![POCO X7 Pro goal](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fraw.githubusercontent.com%2Fmamcjr%2FBOTWRecompAndroid%2Fmain%2F.github%2Fdonation-goal.json&query=%24.raised&prefix=%24&color=2EA043&logo=xiaomi&logoColor=white&label=POCO%20X7%20Pro%20goal&suffix=%20%2F%20%24455)](https://github.com/mamcjr/BOTWRecompAndroid/blob/main/.github/donation-goal.json)

[![Sponsor on GitHub](https://img.shields.io/badge/Sponsor-on%20GitHub-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/mamcjr)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-mamcjr-FF5E5B?logo=kofi&logoColor=white)](https://ko-fi.com/mamcjr)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-mamcjr-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/mamcjr)
[![Pix](https://img.shields.io/badge/Pix-Random%20Key-32BCAD?logo=pix&logoColor=white)](#support-the-project)

> **Pix (Brazil only — random key):** `6c326b56-6caf-4c3a-bcf7-1fa8ad2abd16`

## New in 0.5.15

An optional 1% Low in the performance overlay.

[Download the v0.5.15 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.15).

- **1% Low**: the frame rate of the slowest 1% of the game's frames over the last 10 s, which drops with the stutters an average hides. Off by default; turn it on in Video > Overlay settings. Shown in the full and compact styles.

Validation: on a Redmi Note 12 Pro+ (Mali-G68), the full and compact styles, and the value starting over after the menu and the background.

## New in 0.5.14

A new performance overlay, the same as in my other ports, and three more Adreno 5xx optimizations by ES-Six.

[Download the v0.5.14 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.14).

- **Performance overlay**: the look of my other ports (full, compact and a new frame-rate-only style; a double tap switches between them), an orange badge for a driver you chose, a background from 0 to 100 % (outlined text when it's thin) and a frame rate colored green, yellow or red against the rate you chose.
- **Adreno 5xx** (by ES-Six, #33, #39, #42): merged clear passes, compiler constants folded into the shaders and the GPU's own half-to-float conversion in the shadow maps, about 0.5 to 1 ms a frame each on the Adreno 540. Not tested here.

Validation: on the POCO F7 Ultra, the three overlay styles, the background, the colored frame rate and the Turnip badge in game. The Adreno 5xx changes were measured by the contributor on a OnePlus 5.

## New in 0.5.13

A new home screen and settings layout, first support for Adreno 5xx GPUs, a Mali lighting fix, and many improvements from my other ports.

[Download the v0.5.13 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.13).

- **New layout**: the home screen, the settings pages and the in-game menu use option cards that fit 16:9 to 21:9 screens; a controller moves between whole cards.
- **Adreno 5xx** (by ES-Six, #26, #29, #30, #40): the game starts and draws correctly on Qualcomm's Vulkan 1.0/1.1 driver (Adreno 540), with optimizations for that GPU only. Still slow there; not tested here.
- **Mali lighting** (#2, found by ES-Six in #27): lights in houses and dungeons no longer read as zero in most frames.
- **From my other ports**: an exit notice on the next start, "Choose driver" in the icon's long-press menu, driver variables, Wait for the screen (FIFO), controller rumble, stick dead zones, overlay size and items, 60→30 fps while the phone is too hot, a pipeline limit on Mali and 6 GB phones, and more (see the release notes).

Validation: on the POCO F7 Ultra, the new layout at 20:9, 16:9 and 21:9 with controller focus, the shader preparation and the overlay; 60 fps on the beach. Controller rumble, Adreno 5xx and the Mali-only changes weren't tested on a real device here.

## New in 0.5.12

Fixes for missing draws on slower GPUs after the shader preparation is skipped, for the memory path Mali GPUs use, and better crash logs.

[Download the v0.5.12 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.12).

- **Missing draws after skipping the shader preparation** (#17): PLAY again during the preparation left the game's shaders waiting at the end of its queue, and a slow GPU drew the scene without them for minutes (the "metallic" look). The shaders the game asks for now go first; the rest goes on in the background.
- **What the GPU writes into the game's memory, on Mali** (#2): it went back in whole blocks and could undo the game's own writes (a hang on Mali in BOTWRecompAndroid). Only the words the GPU changed go back now.
- **Game file reads, on Mali**: a read that failed halfway while the app checked that memory came back partly zero; such reads are retried (after peanuts-native).
- **Logs**: an uncaught C++ exception ("no function at 0", #21) is named with the code that threw it; on Mali the log shows draws that fell back to slower copies (#2).

Validation: on the POCO F7 Ultra, area changes at 30 fps; with a PowerVR-like path simulated and the preparation skipped, 40,688 draws skipped before and 21,721 now; a Mali-like path gave the same picture and frame rate. Not tested on a real Mali or PowerVR here.

## New in 0.5.11

Fixes for Mali GPUs (lighting, textures) and for a crash when closing the app.

[Download the v0.5.11 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.11).

- **Lighting flickering in houses and dungeons on Mali** (#2): the list of memory ranges the lighting reads had room for 16 and a dungeon needs 20-33; they pushed each other out. Room for 48 now, and a range missed again moves to the front.
- **Draws that write the game's memory, on Mali**: joining two of their memory ranges ended the drawing pass in the middle of the draw. The ranges are now joined before the pass starts.
- **Textures Mali can't filter smoothly**: sampled without filtering (undefined otherwise: the grass went black on a Mali-G68 in BOTWRecompAndroid). A candidate for the flowers' black outline (#14).
- **Crash when closing the app** (#2, #14): closing let the GPU driver clean itself up while the app still drew ("FORTIFY: pthread_mutex_lock called on a destroyed mutex", or a crash in the Mali driver). The app now ends without that cleanup.

Validation: on the POCO F7 Ultra, closing from recent apps crashed in 2 of 3 tries on 0.5.10 and in 0 of 6 now; with a Mali-like path simulated, the lighting route ran without errors at the same picture and frame rate. Not tested on a real Mali here.

## New in 0.5.10

A crash on Mali fixed: the game could close by itself, most often around area changes.

[Download the v0.5.10 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.10).

- **Crash while playing**: when a texture was destroyed (often on an area change), the render thread could use the GPU driver at the same time, and a Mali-G57's driver crashed (#2). The render thread now stays idle until the texture is gone.

Validation: on the POCO F7 Ultra, issue #2's route with the native game code on and a Mali-like path simulated, four area changes without a crash. Not tested on a real Mali here.

## New in 0.5.9

PowerVR's overbright scenes and the Chinese languages fixed; fewer CPU copies on Mali after loading an area.

[Download the v0.5.9 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.9).

- **PowerVR**: the scene no longer lights up white - a vertex format the driver can't read (the models' normals) is now unpacked by the shader (#8).
- **Chinese**: Simplified and Traditional Chinese show the game's Chinese text instead of the Japanese (#12).
- **Mali, Xclipse and Qualcomm's own driver**: after loading an area, draws no longer fall back to full CPU copies, and idle upload memory is given back (from BOTWRecompAndroid); render targets the Mali driver can compress.
- **Fixes**: an 8-bit value read from a texture rounded, not truncated; a window surface lost on the way back from the background made again; a movie that can't be opened no longer crashes the game.

Validation: on the POCO F7 Ultra, the PowerVR case reproduced and fixed, the Chinese text checked, and issue #2's route with a Mali-like path simulated. Not tested on a real PowerVR or Mali here.

## New in 0.5.8

The game can run without building its code, and without copying its data; plus fixes for issues #2, #7 and #10.

[Download the v0.5.8 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.8).

- **Native game code (experimental)**: **Game code: Native** (above the game files folder) runs the game's own ARM64 code directly on the phone's CPU, so the setup builds nothing. An installed game can switch in Video > Native game code. Off by default. From BOTWRecompAndroid.
- **Game files used in place**: **Game files: Use them in place** reads the game data straight from your folder (its romfs/ or romfs.bin), no ~6 GB copy. Android asks for access to all files; the folder must stay where it is.
- **A ready-made romfs.bin** beside exefs/ is accepted by the setup: one file instead of ~3,800.
- **Fixes**: going back to the start screen crashed on Turnip with sound playing; 0.5.7's write tracking crash and Mali memory coherency (#2); up to 16 swapchain images (#10); a lighter game code build (#7); game memory on the GPU only with ~7 GB of RAM or more.

Validation: on the POCO F7 Ultra, native code at 30 and 60 fps in the village, a reboot to the start screen, and a Mali-like path simulated; game files in place from a romfs/ folder and from a romfs.bin. Not tested on a real Mali here.

## New in 0.5.7

Less CPU work on phones whose driver can't map the game's memory on the GPU (Mali, Samsung Xclipse, Qualcomm's own driver).

[Download the v0.5.7 preview APK](https://github.com/mamcjr/LASRecompAndroid/releases/tag/v0.5.7).

- **Vertex data copied only where it changed**: on those drivers every vertex and index buffer was copied each frame (250-490 MB every 2 s on a Mali-G57). The app now notices which pages of the game's memory the game wrote and copies only those. From BOTWRecompAndroid.
- **The app's version** shows in the start screen's lower right corner.

Validation: on the POCO F7 Ultra with a Mali-like driver path simulated, CPU copies in the field went from 769 to 123 MB every 2 s with the same picture. Not tested on a real Mali here.

Updating from v0.5.6 does not rebuild the game code or change saves.

## New in 0.5.6

Fixes from the original LAS Recomp, two engine fixes, and a check for damaged game files.

- **Names with accents**: a name like "Sebastiã" was cut in the middle of a letter and the file select crashed; names are now cut at whole letters (8, as on the console).
- **Damaged or changed game files**: the setup checks every game file by name and size; if one is missing, renamed or changed, the start screen says so (the game may crash on them) and the log names the files.
- **Save editor**: Give hands out the item you chose (from Mermaid's Scale on it gave another one).
- **Game code built faster** on the phone (1.0.1: 284 s on the POCO F7 Ultra, 416 s before), and shaders that use local memory are lighter on the GPU. Updating builds each version's game code once more.

Validation: on the POCO F7 Ultra, a new file named "Sebastiã", 100 rupees given from the save editor, the damaged-files warning on the start screen, and 1.0.1's game code built in 284 s. Importing a really damaged copy not tested here (the check itself is tested against the real 1.0.0 files).

## New in 0.5.5

Fixes for what was reported on 0.5.4: the fishing game, Auto dropping to 30 fps when entering an area, dynamic resolution and custom fonts.

- **Fishing game**: the underwater view showed another room, the pond before the game began, or nothing; the fish are back, at 30 and 60 fps and in any aspect ratio.
- **Auto frame rate**: the frames spent preparing a new area's shaders no longer make it drop to 30 fps for a few seconds.
- **Dynamic resolution** goes by the GPU's own time, so shader work no longer lowers it.
- **Custom fonts**: the app opens its own file picker, where font files can be selected.
- **Turnip LRZ** on by default on the Adreno 7xx too; the blurred side bars are lighter (a third of the texture reads); logs show the GPU's time per frame.

Validation: on the POCO F7 Ultra, the fishing game (black underwater on 0.5.4, the fish back on 0.5.5), one drop to 30 a run instead of two with new shaders, dynamic resolution steady through a new area, and a font imported. LRZ on an Adreno 7xx and the side bars on a Mali not tested here.

## New in 0.5.4

More of [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus) by Nycolazs, merged in with its author's agreement, and a fix for a black screen at start.

- **Black screen at start** (0.5.3, reported on X): a window that failed to open made the app wait up to 10 minutes without saying why; the error now shows after 5 s.
- **Driver errors**: if the Vulkan driver fails at start, a dialog offers to install another driver or go back to the phone's own.
- **Touch controls**: buttons with the game's own item icons, as an option (Settings > Controls > Buttons with the item icons); a fixed stick; only the buttons the game uses right now (on by default).
- **Controllers**: the one in use is the one the game reads; face buttons by their letters, for Xbox-style pads and handhelds.
- **Video**: 1.25x and 1.5x internal resolution; the bars beside a narrower picture show its edges blurred (or plain black: Video > Side bars).
- **Performance**: render targets compressed on Turnip (UBWC), fewer colour copies, the small glow levels at their own size, and the game code built on the phone about 6% faster.
- **Menus in Spanish, French, German, Italian and Dutch** on a phone set to one of them.
- The game stays open while you're at the home screen, and settings are no longer lost when Android ends the app.

Validation: on the POCO F7 Ultra, the village at 60 fps with Turnip and 30 fps with the Qualcomm driver, the game code of 1.0.1 built on the phone, the item icons on the buttons and the driver dialog. Controllers, the new languages and other GPUs not tested here.

## New in 0.5.3

More drivers below Vulkan 1.3, such as the stock Mali drivers on many Samsung phones.

- **Five more extensions are optional** ([issue #2](https://github.com/mamcjr/LASRecompAndroid/issues/2), Galaxy A15 / Mali-G57): without `synchronization2` the app uses Vulkan 1.0's barriers; without extended dynamic state, the draws' states are baked into their pipelines (more pipelines: more first-time stutter there); demote / terminate aren't needed below Vulkan 1.3.

Validation: on the POCO F7 Ultra with each fallback forced on, the village draws right with Turnip (60 fps) and with the Qualcomm driver as Vulkan 1.1 (30 fps). Not tested yet on a real Mali.

## New in 0.5.2

Drivers without dynamic rendering, such as the stock Mali drivers on many Samsung phones.

- **Drivers without `VK_KHR_dynamic_rendering`** ([issue #2](https://github.com/mamcjr/LASRecompAndroid/issues/2), Galaxy A15 / Mali-G57): the app no longer stops at start; it draws with classic render passes instead (from BOTWRecompAndroid, which shares this renderer).
- The startup message names every missing extension, not only the first.

Validation: on the POCO F7 Ultra with the render passes forced on, the village, frame generation, SMAA and the menus draw right with Turnip (60 fps) and with the Qualcomm driver as Vulkan 1.1 (30 fps). Not tested yet on a real Mali.

## New in 0.5.1

Turnip on the Adreno 610 and other GPUs without 16-bit storage.

- **GPUs without 16-bit storage** ([issue #4](https://github.com/mamcjr/LASRecompAndroid/issues/4), Adreno 610 with Turnip): the app no longer stops at start asking for `storageBuffer16BitAccess`, which no shader uses.
- **Confirmed on an Adreno 750** ([issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3)): with Turnip and "Game memory on the GPU (Turnip)" on, text and colors draw right.

Validation: on the POCO F7 Ultra with 16-bit storage forced off, the village draws right with Turnip (60 fps) and the Qualcomm driver (30 fps). Not tested yet on a real Adreno 610.

## New in 0.5.0

Game versions 1.0.1 and 1.1.0, several versions installed side by side, shader preparation and the fixes from upstream LAS Recomp's next beta.

- **Game versions 1.0.1 and 1.1.0**, recognized from the game's own files.
- **Several versions installed:** Settings > Saves & files > **Add another version**; **PLAY ‹ version ›** on the start screen switches between them. Saves are shared; each version builds its own game code once. The base version 1.0.0 stays while others are installed.
- **Shader preparation** (from upstream beta 5) on the start screen: fewer stutters the first time an area shows up.
- **Fixes from upstream beta 5:** all-or-nothing saves, Dampe's amiibo option, a physics crash and hangs, the interior lighting seam with a widened view, wider aspect ratios, the fishing game's pond.
- **Turnip on Adreno 7xx** (128 MB shader memory range, [issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3)): with "Game memory on the GPU (Turnip)" on, shaders reach the game's memory above that range by pointer, so text and colors draw right. Automatic still uses the copies there; set the option to On to try it.
- Auto's 30 fps is a steady 30; Vulkan 1.1 / 1.2 drivers read the extensions' features correctly; driver packages load their library from `meta.json`; opening with the screen locked waits instead of stopping.

After updating, the game code is built again once.

Validation: on the POCO F7 Ultra (Adreno 830, Turnip), 1.0.0, 1.0.1 and 1.1.0 installed together, switched with the arrows, all three to the village; saves unchanged. Not tested yet on a real Vulkan 1.1 phone or an Adreno that isn't 8xx.

## New in 0.4.1

Driver compatibility options for GPUs where the game draws wrong with Turnip, and a log file to send with a bug report.

- **Driver compatibility** (start screen: Settings > Saves & files), two options on **Automatic** by default: the fastest paths on Adreno 8xx GPUs, where they were made and tested, the safer ones on the others. Each can also be forced on or off.
  - **Game memory on the GPU (Turnip):** the game's memory mapped straight into the GPU's, or copied each frame (CPU time, but it draws right where the fast way doesn't).
  - **Turnip low-resolution Z (LRZ):** off sets `TU_DEBUG=nolrz` before the driver loads, as [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus) does. Applies after a restart.
- **Save a log file:** `lasrecomp-log.txt` in a folder you pick with the Android folder picker (file managers can't reach the app's own folder); after a crash, the run before stays as `lasrecomp-log-previous.txt`. The log now also lists the GPU's storage buffer range and memory types.

Validation: on the POCO F7 Ultra (Adreno 830, Turnip), Automatic keeps both fast paths (60 fps in the village, as in 0.4.0); with both off, the village draws right through the copies (30 fps steady; 48–60 at 60 fps). Log folder picked, written and rotated on the phone. Not tested yet on an Adreno that isn't 8xx, the case Automatic is for ([issue #3](https://github.com/mamcjr/LASRecompAndroid/issues/3), an Adreno 750).

## New in 0.4.0

Frame generation (30 → 60 and 60 → 120), game mods, menus in Portuguese and a new upscaler.

- **Frame generation** (Video > Frame generation, off by default): in-between frames made from the picture, the scene's depth and the camera's movement, adapted from [LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus). The game's 30 fps become 60 and, with the 120 Hz option, its 60 become 120 (the game keeps its own 60 Hz clock). The HUD stays put and Link doesn't shake; when the GPU can't keep up it pauses by itself and tries again later. On the POCO F7 Ultra with Turnip, at 60 → 120 in the village, it cost ~0.4 ms of GPU per real frame and stayed on the whole time. With Qualcomm's stock driver, use 30 fps.
- **120 Hz option** (under frame generation, off by default): on, it asks for the display's fastest mode and the game's 60 fps become 120; off, it asks for 60 Hz. Where the phone's own settings fix the display at 120 Hz, the in-between frames follow the display.
- **Objects' own movement** (experimental): characters that move on their own move in the in-between frames too.
- **Mods** (Settings > Mods): folders with a `romfs` folder inside, as for Eden and Ryujinx, each turned on or off; a mod's folder can be imported with the Android folder picker. No mods come with the app.
- **Menus in Portuguese** on a phone set to Portuguese: settings, the start screen, the save editor and messages.
- **Snapdragon Game Super Resolution 1 upscaler** (Qualcomm): a single pass, lighter than FSR 1.
- **Performance overlay:** the frame rate with frame generation (FPS+FG), a compact one-line style (FPS, FPS+FG, RAM, battery temperature), and it can be dragged anywhere on the screen.
- **Menu with a controller:** the first press is no longer lost, left / right change values, A or L / R go into the page and B closes.
- **Vulkan 1.1 / 1.2 drivers** with the extensions matching 1.3 are accepted now (such as stock Mali drivers); when one is missing, the message names it.
- **32-bit shader math** (Video): for drivers that draw lighting, grass or text wrong.
- **Setup takes less space:** `romfs.bin` is built straight from the picked folder. The free space it asks for went from ~14 GiB to ~8 GiB, and existing installs get ~5.7 GiB back by themselves.
- **Setup's compile step:** the game's functions outside the play profiles (LASRecomp-Android-Plus's list) are compiled without optimization.
- **Dynamic resolution at a fixed 30 fps** aims at 30's budget, not 60's.
- Menu and on-screen controls themed after Link's Awakening. No randomizer on Android.

Validation: on the POCO F7 Ultra, frame generation 30 → 60, 60 → 120 and 30 → 120 with Turnip and with the stock driver; mods (applied, turned off, imported with the picker); translated menus; the menu with simulated controller presses; the overlay dragged; SGSR 1; setting the game up from scratch from the picked folder (about 7 min 40 s: `romfs.bin` in about 45 s, then the compile), after which the game ran with a mod on into the village. Not tested on a phone yet: Vulkan 1.1 drivers (Mali) and the Adreno 750.

## New in 0.3.9

Focused on compatibility with more phones and drivers.

- **Stock drivers without `shaderInt64`** (e.g. Galaxy S23, Adreno 740): shader address and carry math now uses 32-bit words when the driver has no 64-bit integers. On the S23 with Qualcomm's driver, lighting, grass tufts and inventory text are back. Drivers that have the feature, such as Turnip, keep the native path. [Diagnosis](docs/ANDROID-S23-STOCK-RENDERING.md).
- **Sturdier Vulkan startup:** the swapchain only requests usages and composition the surface supports; the pipeline cache is validated before use; optional features are queried before they are enabled. When something fails, the error dialog shows the reason on screen, no adb needed.
- **Importing:** checks free space before copying, detects incomplete copies and refuses the app's own imported folder.
- **Fixed 30 fps now holds 30 on Turnip.** The game picks its mode from how many vsyncs each frame really takes, and with the render thread Turnip's frames fit in one, so it went back to 60. The option now turns on the game's own 30 fps mode and the presentation waits for both vsyncs, as the Switch does. On the POCO F7 Ultra: a steady 30.0 fps with Turnip and with the stock driver, back to normal when switched to Auto. Auto mode is unchanged.
- **New installs** start at a fixed 30 fps and 50% internal resolution. Existing saved settings still apply.
- **Bug report form** asks at which stage the failure happens; a screenshot of the error dialog already helps.
- **Measurement tools** (village benchmark route, settings matrix, GPU timing and texture traces), all off by default.

Validation: on the Galaxy S23 with the stock driver, lighting, grass and text were checked visually in two loads, with the previous APK as a control. On PC, tests for the 32-bit shader translation, shader cache, constant tables and Vulkan startup. Mali GPUs still need testing on real hardware. [Compatibility](docs/ANDROID-COMPATIBILITY.md).

## New in 0.3.8

Updated 0.3.8 APK: the start screen shows only **PLAY**, without the Vanilla/seed selector. The new background follows the game's toy-like miniature village style, with a small Android adventurer.

![Android adventurer icon](docs/icon/android-hero.png)

![Android island launcher background](docs/artwork/android-island.png)

- **Touch settings:** large sidebar categories, inline descriptions, larger controls and dropdown choices, swipe scrolling and a persistent Back button. Video, Audio and Controls are directly accessible; Saves & files is available before launch, and More options contains the remaining pages.
- **Rendering work:** pipeline configuration reuse, reusable texture-conversion buffers, exact comparisons for stable dynamic textures, load-only arena-copy reuse, and queued compute-shader translation. Shader compiler worker count is configurable.
- **Stable ADPF default:** retains the established wall-time performance signal, with synchronized session management. In the user's 50% resolution comparison on Turnip, the captured intervals improved from roughly 52–58 FPS to 58.9–59.9 FPS after restoring this signal. Occasional long frames remain; this is not a controlled benchmark or a guarantee for other devices.
- **Faster updates:** the bundled game builder is unpacked only when its content fingerprint changes.
- **New artwork:** an Android adventurer icon and an original island-themed launcher background generated with OpenAI image generation. These are fan illustrations, not extracted game assets.

Validation: release build on PC, 22 upload-cache checks , 12 simulated touch-gesture checks and 28 save-transfer checks; the user tested frametime on the connected Turnip device. Qualcomm/Mali copy-path behavior and all menu flows still require broader device testing. Details: [optimizations](docs/ANDROID-OPTIMIZATIONS.md), [touch settings](docs/ANDROID-TOUCH-SETTINGS.md).

<!-- stationary-matrix-s23:start -->
## Measured performance — Galaxy S23

2026-10-21 · SM-S911B, Adreno 740, Android 16 · **Auto FPS**. Stationary Mabe Village scene, same position/save, one Turnip game run with all 40 combinations. Each profile had 10 s settling and 30 s collection. Values are average presentation FPS measured by Android. Auto lets the game choose 30/60 FPS; it does not unlock 120 FPS.

**Test condition:** local diagnostic APK, Turnip v26.0.0 R8, unchanged ADPF and `LARECOMP_VK_NO_PLACED=1` with Turnip. Without that temporary memory workaround, Android killed Turnip for low memory on this S23, including after closing other apps. These results do not represent a fix already shipped in release 0.3.8.

<details>
<summary>Turnip FPS — 40 samples</summary>

| Resolution | Aspect | Filter | AA | Turnip R8 |
| --- | --- | --- | --- | ---: |
| 50% | 16:9 | Bilinear | Off | 31.28 |
| 50% | 16:9 | Bilinear | SMAA | 30.37 |
| 50% | 16:9 | FSR1 | Off | 31.14 |
| 50% | 16:9 | FSR1 | SMAA | 32.28 |
| 50% | Unlocked | Bilinear | Off | 29.92 |
| 50% | Unlocked | Bilinear | SMAA | 29.81 |
| 50% | Unlocked | FSR1 | Off | 29.30 |
| 50% | Unlocked | FSR1 | SMAA | 27.24 |
| 75% | 16:9 | Bilinear | Off | 29.97 |
| 75% | 16:9 | Bilinear | SMAA | 30.00 |
| 75% | 16:9 | FSR1 | Off | 29.91 |
| 75% | 16:9 | FSR1 | SMAA | 29.68 |
| 75% | Unlocked | Bilinear | Off | 26.32 |
| 75% | Unlocked | Bilinear | SMAA | 24.26 |
| 75% | Unlocked | FSR1 | Off | 23.27 |
| 75% | Unlocked | FSR1 | SMAA | 22.61 |
| 1x | 16:9 | Bilinear | Off | 25.21 |
| 1x | 16:9 | Bilinear | SMAA | 23.75 |
| 1x | 16:9 | FSR1 | Off | 25.31 |
| 1x | 16:9 | FSR1 | SMAA | 23.33 |
| 1x | Unlocked | Bilinear | Off | 20.59 |
| 1x | Unlocked | Bilinear | SMAA | 20.05 |
| 1x | Unlocked | FSR1 | Off | 20.16 |
| 1x | Unlocked | FSR1 | SMAA | 21.50 |
| Dynamic | 16:9 | Bilinear | Off | 29.93 |
| Dynamic | 16:9 | Bilinear | SMAA | 29.97 |
| Dynamic | 16:9 | FSR1 | Off | 30.00 |
| Dynamic | 16:9 | FSR1 | SMAA | 29.97 |
| Dynamic | Unlocked | Bilinear | Off | 29.96 |
| Dynamic | Unlocked | Bilinear | SMAA | 29.96 |
| Dynamic | Unlocked | FSR1 | Off | 29.55 |
| Dynamic | Unlocked | FSR1 | SMAA | 28.30 |
| Match Display | 16:9 | Bilinear | Off | 24.96 |
| Match Display | 16:9 | Bilinear | SMAA | 23.74 |
| Match Display | 16:9 | FSR1 | Off | 26.95 |
| Match Display | 16:9 | FSR1 | SMAA | 24.77 |
| Match Display | Unlocked | Bilinear | Off | 21.05 |
| Match Display | Unlocked | Bilinear | SMAA | 20.68 |
| Match Display | Unlocked | FSR1 | Off | 20.46 |
| Match Display | Unlocked | FSR1 | SMAA | 20.25 |

</details>

Without FSR1 = bilinear; enabled AA = SMAA. Dynamic changes resolution during the sample. This is a configuration sweep with one sample per combination; it does not establish moving-scene stability or a causal improvement from an individual setting. Order, temperature and caches can affect results. [Protocol and telemetry](docs/ANDROID-STATIONARY-MATRIX.md) · [FPS data](docs/benchmarks/galaxy-s23-20261021.json).

Stock driver: comparison stopped because of incomplete rendering (reported lighting, grass and text issues). Its partial FPS results are excluded from this table. The cause (no `shaderInt64`) is fixed in 0.3.9; the stock-driver measurement has not been redone yet. POCO F7 Ultra testing is deferred while compatibility is investigated.
<!-- stationary-matrix-s23:end -->

## Importing and exporting saves

On the start screen, open **Settings → Saves & files → Saves - Eden / Yuzu / Ryujinx**:

- **Import save folder**: select the *Link's Awakening* save folder containing `savedata0.bin`
  (or another `savedataN.bin`) and the game's other `.bin` files.
- **Import save ZIP**: select a ZIP of that folder. An enclosing folder is accepted; archives with
  multiple save profiles are rejected to avoid mixing progress.
- **Export saves**: choose where to save the ZIP. With the game closed in the emulator, extract its contents
  into the *Link's Awakening* save folder opened by Eden, Yuzu or Ryujinx.
- **Export previous saves**: export the backup from before the last import. Import that ZIP to restore it.

Import replaces all slots in the selected save set and keeps a copy of the previous saves. Transfers are available
before starting the game. If Android does not allow selecting another app's folder, export the saves from the
emulator to an accessible folder such as Documents, then select that copy or ZIP here.
The original `.bin` files are transferred without conversion; randomizer sidecars are not included in the ZIP.

## Screenshots

![The start screen](docs/android/start_screen.jpg)

| ![Overworld, 58 fps](docs/android/overworld.jpg) | ![Toronbo Shores beach, 60 fps](docs/android/beach.jpg) |
|:-:|:-:|
| ![Finding the sword](docs/android/sword.jpg) | ![Toronbo Shores](docs/android/shore.jpg) |

On a POCO F7 Ultra with Turnip: the touch controls on screen, the performance overlay on (top left).

![Mabe Village at 75% (1080p), full screen, 60 fps](docs/android/1080p_fullscreen.jpg)

At 75% internal resolution (1080p) and full screen: 55-60 fps, mostly 60.

![Mabe Village at 75% (1080p), 16:9, 60 fps](docs/android/1080p_16x9.jpg)

At 75% (1080p) in 16:9, the Switch's shape (bars at the sides): a steady 60 fps.

![Mabe Village at native resolution, full screen, 30 fps](docs/android/native_fullscreen.jpg)

At native resolution (3200×1440, 100%) and full screen: a steady 30 fps, in the game's own 30 fps mode (full speed).

## Status

Tested on a **POCO F7 Ultra** (Snapdragon 8 Elite / Adreno 830, Android 16) with the **Turnip Gen8 V37** driver:

- the game boots, the movies play with sound, and the menus, saves and gameplay work;
- **a steady 60 fps**, the overworld included, at the default 50% internal resolution (720p): 98% of the time at 60
  in our overworld measurements, with no frame over 18 ms. At 75% (1080p) it held 60 in 16:9 and ran at 55-60 fps full screen in our
  tests, and at native resolution (3200×1440) full screen at a steady 30. The game
  still has its own 30 fps mode, as on the Switch, for when a frame can't fit;
- **touch controls**: a floating stick, A / B / X / Y, L / R / ZL / ZR, Minus / Plus and a menu button, shown while
  no controller is connected (they hide as soon as one is). Their layout can be edited (drag them where you like,
  size, opacity) in the in-game menu's Controls tab; the Android back button opens the menu;
- Bluetooth controllers (tested with a GameSir X4 Aileron), remappable in the Controls tab;
- a frame rate setting (Video tab): Auto (the game's own 30 / 60 choice), 30 fps or 60 fps;
- a performance overlay (fps, frame time, CPU clusters, ADPF session status and thread times/cores, GPU, memory, temperature, battery), and no black screen after the app comes
  back from the background. The in-game menu leaves out the desktop's options (fullscreen, 4K / 8K, randomizer).

### What made it fast

The game's shaders are translated from the Switch GPU's code to GLSL at run time. On Adreno the translated shaders
were the bottleneck, so on Android the translator now:

- resolves the control-flow stacks at translation time instead of keeping them as arrays in every shader;
- turns branches, loops and jump tables (read from the shader's own constants) into structured `if` / `for` /
  `switch` code instead of a `switch (pc)` state machine, which the mobile compiler handled poorly (the overworld's
  lighting shader went from 24 to 16-19 registers and from 2884 to 1717 instructions);
- converts half-precision values with the GPU's own instructions in fragment and compute shaders.

On the CPU side:

- **a render thread**: the game's command lists are translated to Vulkan on a thread of their own while the game
  works on its next frame, and handed to the GPU in chunks so it starts before the whole frame is translated. The
  game's thread went from ~11.4 to ~7.4 ms of work a frame;
- **the Switch's core 0, emulated**: the game runs some of its job threads on the same core as its main thread, where
  they take turns; truly parallel, a faster main thread exposed a race in its job system (a crash). Those threads now
  take turns here too, while the game's other cores stay parallel;
- **frame pacing** that tells the game's own 30 fps frames from a 60 fps frame that ran late, Android's performance
  hints (ADPF) with a single unified session for both threads aimed at 60 fps, and fixes to three thread-synchronization races in the emulated kernel;
- the runtime is built optimized, the game's GPU fences no longer wait for the compositor, and per-draw work is
  cached.
- on drivers that use the copy path, vertex and index data are copied only from pages the game changed (v0.5.7).
  This reduced CPU copy volume in a simulated Mali-like path; an FPS improvement on real Mali, Xclipse or stock
  Qualcomm devices has not been measured yet.

## Turnip or the phone's own driver

The game runs, **lighting included**, both with Mesa's **Turnip** driver and with the phone's own **Qualcomm** driver.
Turnip is still the one to use for **60 fps**:

| Driver | Lighting | Overworld (720p) |
|---|---|---|
| Turnip | yes | 60 fps (98% of the time) |
| Qualcomm's own | yes | 30 fps |

![Mabe Village on the phone's own Qualcomm driver, lighting included, 30 fps](docs/android/qualcomm_driver.jpg)

On the phone's own Qualcomm driver, no Turnip (the overlay's GPU line says "Qualcomm"): the lighting is there.

The game's shaders read and write the game's memory directly, at the same addresses the CPU uses: for example, each
frame's light list is built by a compute shader and then read by the pixel shaders, and some shaders reach data
through pointers. On PC, the game's memory is imported into the GPU with `VK_EXT_external_memory_host`, which
neither driver has.

- **Turnip** has `VK_EXT_map_memory_placed`: GPU memory is allocated at the exact address of the game's heap, so the
  CPU and the GPU share the same memory, with no copies.
- **Any other driver** (Qualcomm's, and in principle Mali, Xclipse and others) goes through a **GPU arena**: the
  memory regions the shaders write live on the GPU, so the draws that read them see the results in the same frame;
  the CPU's changes are found and copied in by the GPU, and the GPU's results go back to the game's memory once
  done. The regions shaders reach through pointers are found at run time: the shaders record their misses and those
  regions are added. That costs more than Turnip's shared memory, hence 30 fps for now.

## Current limitations

- Tested on Snapdragon (Adreno): with Turnip at 60 fps, with the phone's own driver at 30 fps (lighting included in
  both). The app loads Turnip with [libadrenotools](https://github.com/bylaws/libadrenotools); the driver is not
  included, you provide your own. **Mali**: the game ran on a Mali-G615 at 20-30 fps; since 0.3.3 its textures are
  decoded on the CPU (Mali has no BC textures, the Switch's format), which fixed the colored blocks seen there - still
  to be confirmed on more Mali phones. Xclipse and others should work through the same path: reports are welcome.
- You need your own extracted v1.0.0, v1.0.1 or v1.1.0 game files. Setup checks the additional free space needed for
  your files (about **8 GiB** with the tested dump; allowing 12 GB leaves headroom): it copies ExeFS and builds the
  RomFS data image directly from the selected folder. You can delete the original dump from the phone after setup
  succeeds, if you have a backup.
- The first setup builds the game code on the phone. A complete setup took about 7 min 40 s on the POCO F7 Ultra in
  v0.4.0; a v0.5.6 build of the v1.0.1 game code alone took 284 s on the same phone. Times vary by phone and game version.
- Changing the resolution while the game is running can close the app. Change it on the title screen.
- No randomizer on the phone yet.

## Installing

You need an arm64 phone with Android 11 or newer (tested on a Snapdragon), your own extracted game files (v1.0.0, v1.0.1
or v1.1.0: the folders `exefs` and `romfs`) copied somewhere on the phone, and, for 60 fps on an Adreno GPU, a Turnip driver package
(the adrenotools `.zip`, as used by other emulators).

1. Install the APK from the [Releases](https://github.com/mamcjr/LASRecompAndroid/releases) page.
2. Open the app, tap **Game files folder** and pick the folder that holds `exefs` and `romfs` (or the folder above
   it). Android asks you to allow access to it: the app copies ExeFS and builds a RomFS data image in its own folder.
3. Wait for the setup: the copy, the game data image and the game code (keep the screen on). The first run takes
   longer; later starts reuse the compiled code unless an update requires a rebuild.
4. Optional, for 60 fps on Adreno: **Settings > Prelaunch > Vulkan driver > Choose driver**, pick the Turnip `.zip`,
   then **Restart now**. Without it the game runs on the phone's own driver, lighting included, at 30 fps.
   If a driver leaves the screen garbled or the app won't open, long-press the app icon and choose
   **System driver**: the app goes back to the phone's own driver. Tested on the Adreno 830 (Snapdragon 8 Elite):

   | Driver | Result |
   | --- | --- |
   | Turnip Gen8 V37 | works, 60 fps |
   | [whitebelyash](https://github.com/whitebelyash/freedreno_turnip-CI/releases) Stable Turnip V2, Mainline Turnip V32, A8XX Turnip V29 | work, 60 fps |
   | Turnip v26.3.0-R6 | garbled screen, then a crash in game |
   | [K11MCH1](https://github.com/K11MCH1/AdrenoToolsDrivers/releases) Turnip A8XX Draft (`turnip_a8xx.zip`) | the GPU stops responding (device lost) |
   | K11MCH1 Turnip v26.0.0 R8 | built for the A7xx: no GPU here, so the app uses the phone's own driver |
5. **Play**, with the touch controls or a controller. The on-screen menu button, the back button or Minus + Plus on a
   controller opens the in-game menu.

The app keeps everything in `Android/data/com.lasrecomp.android/files/`: saves, settings, the pipeline cache and the
game files. Uninstalling the app deletes that folder, saves included: copy the `save` folder out first.

## Building from source

On Windows with Git Bash, the Android SDK with **NDK 30.0.16248370** and **CMake 3.30.4**, a phone with USB
debugging, and Python 3.12. On Linux the same steps should work with bash, but they are untested there.

1. The app's dependencies (SDL3, shaderc, Vulkan-Headers, VMA, volk and the DejaVu font):
   `bash android/deps/build_deps.sh`.
2. Optional: FFmpeg, for the movies and the start screen's background. Its `configure` wants a Unix shell, so on
   Windows run it in WSL: `wsl -- bash android/deps/build_ffmpeg.sh`.
3. The game code's builder that the app carries (Python 3.14 for Android, capstone, lz4, zig):
   `bash android/deps/build_gen_deps.sh`; unicorn needs a Unix shell too: `wsl -- bash android/deps/build_unicorn.sh`.
4. The app: `cd android/lasrecomp && ./gradlew assembleRelease` (signed with your key from
   `~/.lasrecomp/keystore.properties` if it exists, else with the debug key), then
   `adb install -r app/build/outputs/apk/release/app-release.apk`, and set up as in [Installing](#installing).

For development, the game code can still be built on the PC and pushed: `bash android/build_gamelib.sh <dump>/exefs`
(with `python -m venv tools/venv` and `pip install lz4 capstone unicorn`), then
`bash android/push_game.sh <folder with exefs/ and romfs/>`.

## Credits

- **[LAS Recomp](https://github.com/peiikai/LASRecomp)** by peiikai: the recompiler, the runtime, the Vulkan renderer
  and the shader translator this port builds on. Its README credits everyone behind it, including LAS-Randomizer and
  the community mods its options re-implement.
- **[LASRecomp-Android-Plus](https://github.com/Nycolazs/LASRecomp-Android-Plus)** by Nycolazs (MIT): the Vulkan 1.1 /
  1.2 path with extensions for drivers below 1.3 (`runtime/nvn/vulkan/device.c`) follows its approach, and its list
  of hot game functions from play profiles (`tools/hot_functions.txt`) lets setup compile the rest faster; the frame
  generation by reprojection (`runtime/nvn/vulkan/framegen.c`) is adapted from its own. With its author's agreement,
  more of it was merged into this project: the driver error dialog, the controller choice, safe settings writes, the
  keep-alive service, the fixed stick and the context-aware touch buttons, face buttons by label, the buttons with the item
  icons, 1.25x / 1.5x,
  the blurred side bars, Turnip's compressed render targets (UBWC), the small glow levels at their own size, lazy
  colour copies, no heap import on phones, the build's file order, and the Spanish, French, German, Italian and Dutch
  menu strings (which come from [deedywu/LASRecomp](https://github.com/deedywu/LASRecomp), MIT).
- [SDL 3](https://libsdl.org) (zlib): window, input, audio and the Android activity.
- [libadrenotools](https://github.com/bylaws/libadrenotools) by bylaws (BSD 2-Clause): loads a custom Vulkan
  driver.
- [Mesa Turnip](https://docs.mesa3d.org/drivers/freedreno.html) (MIT): the Vulkan driver it is meant for (not
  included).
- [shaderc](https://github.com/google/shaderc) (Apache 2.0), [Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers)
  (Apache 2.0 / MIT), [volk](https://github.com/zeux/volk) (MIT) and
  [Vulkan Memory Allocator](https://github.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator) (MIT).
- [FFmpeg](https://ffmpeg.org) (LGPL 2.1+, optional, linked dynamically): movie playback.
- The game code's builder, run on the phone: [Python](https://www.python.org) 3.14 (PSF license),
  [Zig](https://ziglang.org) 0.17 (MIT), [Capstone](https://github.com/capstone-engine/capstone) 5.0.9 (BSD 3-Clause),
  [Unicorn](https://github.com/unicorn-engine/unicorn) 2.1.4 (GPL 2.0; its unmodified source:
  [2.1.4](https://github.com/unicorn-engine/unicorn/archive/refs/tags/2.1.4.tar.gz), built by
  `android/deps/build_unicorn.sh`) and [LZ4](https://github.com/lz4/lz4) 1.10.0 (BSD 2-Clause).
- [Dear ImGui](https://github.com/ocornut/imgui) (MIT): the overlay menu and the start screen.
- [SMAA](https://github.com/iryoku/smaa) and [AMD FidelityFX Super Resolution 1](https://github.com/GPUOpen-Effects/FidelityFX-FSR)
  (MIT): the anti-aliasing and upscaler options, built into the renderer.
- [Snapdragon Game Super Resolution 1](https://github.com/SnapdragonStudios/snapdragon-gsr) by Qualcomm (BSD 3-Clause,
  [`third_party/sgsr/LICENSE`](third_party/sgsr/LICENSE)): the Snapdragon GSR 1 upscaler option
  (`runtime/nvn/vulkan/shaders.c`).
- Game mods (Settings > Mods, `runtime/mods.c`): folders with a `romfs` folder inside, as for Eden or Ryujinx, each
  turned on or off in the menu; none are included. Import a mod's folder with Settings > Mods > Import a mod folder
  (or copy it into `Android/data/com.lasrecomp.android/files/mods/`).
- The Android robot on the start screen is reproduced or modified from work created and shared by Google and used
  according to terms described in the [Creative Commons 3.0 Attribution License](https://creativecommons.org/licenses/by/3.0/).
- [DejaVu fonts](https://dejavu-fonts.github.io) (Bitstream Vera license): stand-in for the Switch's system font.

## Legal

This is a fan project. It is not affiliated with, endorsed by or sponsored by Nintendo. *The Legend of Zelda* and
*Link's Awakening* are trademarks of Nintendo. No game files, game code, assets or fonts are included, in this
repository or in any build. You must provide your own legally obtained copy of the game files to play.

## Contributing

Report Android bugs and suggestions in this fork's [Issues](https://github.com/mamcjr/LASRecompAndroid/issues).
Portuguese and English are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for device details to include,
Android development, validation and pull request guidance.

## License

The code is open source under the [MIT License](LICENSE). The original LAS Recomp copyright notice for Peiikai
is preserved; an additional notice identifies contributions by mamcjr and LASRecompAndroid contributors.
Third-party components keep their own licenses (above, and in the
[original README](https://github.com/peiikai/LASRecomp#license)). The license
covers this project's code only: it grants nothing for Nintendo's game, which you must supply yourself.
