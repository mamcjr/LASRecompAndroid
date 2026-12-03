# Whole-frame LSFG for Android

The user selected whole-frame interpolation for the first version: keep existing reprojection and add a selectable LSFG backend using an imported Lossless.dll. HUD separation is excluded.

Keep the frame-generation enable switch and 120 Hz preference. Add a backend selector (Reprojection / LSFG 2x), defaulting to reprojection so existing settings retain their meaning. The object-motion option belongs only to reprojection. LSFG consumes the complete game image before the existing presentation postprocessing, including game HUD, and presents an intermediate image before the current original. Application overlays are redrawn without advancing input/UI a second time.

Reuse TOTKDroid's GPL-3.0-or-later LSFG core and its MIT glue as reference; preserve attribution, add an optional build flag and distribution notice. Keep LAS-specific glue separate from framegen.c. LSFG starts disabled, accepts only compatible user-provided shaders, reports unavailable states, and renders originals when it cannot generate. The DLL is never shipped.

Android's file picker copies into a temporary file in the app data directory; native validation precedes atomic replacement of the previous DLL. Render-thread reload handles both a first import and replacing a previously loaded DLL. No storage-wide permission is required.

History must break on backend/enable changes, display/surface changes, image-size changes, long stalls, and game reset. Shared shader compilation temporarily restores the host FPCR. Required Vulkan features are queried and enabled only where supported. Generated outputs remain alive until submitted GPU work has finished.

Alternatives: directly replacing reprojection would remove an existing option; game-specific HUD replay adds substantial scope. The selected first version instead adds whole-frame LSFG alongside reprojection, at fixed 2x. Additional multipliers and HUD replay are deferred.

Validation: host tests for DLL parsing/import replacement, settings persistence/backend exclusivity, history/pacing, and frame lifecycle; Android native and Java build, including a build without LSFG. Visual quality and driver stability require a compatible DLL and device and must not be claimed from host tests.
