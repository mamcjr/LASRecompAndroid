# Whole-frame LSFG (experimental)

Video settings keep the Frame generation switch and add Frame generation method:

- Reprojection (existing): the previous depth/camera implementation and its Objects' own movement option.
- LSFG 2x (Lossless.dll): one generated image between real game images, including all game HUD. No HUD separation is performed. Application touch controls and performance overlays are drawn separately.

Choose LSFG, use Import Lossless.dll, then enable Frame generation. The picker validates the shader resource structure before atomically replacing the previous DLL in the application's data directory. Candidates are limited to 64 MiB. Both initial import and replacement trigger render-thread reload. No Windows loader or additional storage permission is used. The DLL must have the native-FP16 performance shader resources expected by the imported implementation; not every Lossless Scaling release is compatible. Structural validation cannot prove driver/pipeline compatibility: check the runtime LSFG status after enabling it.

LSFG needs shaderFloat16, extended storage image formats, formatless storage writes, and sampled/storage RGBA8, R8 and RGBA16F support. Missing capabilities, invalid DLLs, pipeline creation failure and unsupported source image formats leave the original frames visible, with a status message. A blank image replaces null descriptors, including on GPUs without robustness2.

LSFG is fixed at 2x: 30 to 60 or 60 to 120, subject to actual display refresh. The shared 120 Hz option requests the fastest display mode; it does not change LSFG to 4x. Motion estimation uses 75% dimensions as in TOTKDroid's default. The existing FPS+FG counter includes accepted LSFG presents. If three of the last 30 generated intervals exceed the unloaded baseline by 25%, computation pauses for five seconds before retrying. Refresh-limited or paused frames perform no LSFG image copy or compute work. Extra GPU work and buffering can still lower real FPS or increase latency; test both counters and motion quality on the target device.

Settings retain `frame_gen`, `frame_gen_flow`, `frame_gen_120`, plus `frame_gen_backend = reprojection|lsfg`. Old/unknown backend values choose reprojection. Both backends are exclusive. `LARECOMP_FRAMEGEN=0|1` overrides the enable switch; `LARECOMP_LSFG_DLL` explicitly selects a DLL. Otherwise the app data directory is preferred, followed by LSFG/, Download/, Documents/Emulation/bios/, Switch2/ and the shared storage root.

Build: LSFG is included by default. `-PlasLsfg=false` / `-DLAS_LSFG=OFF` excludes the GPL core and leaves reprojection available. See [NOTICE.md](../NOTICE.md) and the [LSFG license](../runtime/nvn/vulkan/lsfg/LICENSE.md). The application ID remains `com.lasrecomp.android`; the feature does not rename the app or move its existing data directory.

Host checks:

```sh
python3 tools/test_lsfg_dll.py
python3 tools/test_lsfg_history.py
python3 tools/test_lsfg_budget.py
python3 tools/test_framegen_backends.py
CC=clang python3 tools/test_lsfg_settings.py
python3 tools/test_apk_libraries.py path/to/app.apk "$ANDROID_NDK"
```

The settings check needs the Android dependency headers in android/deps/out/include and a recent Clang (the runtime CPU helpers use Clang builtins). DLL tests use synthetic PE resources and never execute shaders. Device tests must cover walking, combat, menus, cutscenes, enable/backend changes, 60/120 Hz, background/resume, game restart and sustained load. Host tests and builds alone do not establish visual quality or driver stability.

Device validation: the tester reported correct picture quality and smoother motion with LSFG on an Odin3 (Android 15, Adreno 830). Installation, startup with the copied game data and Turnip driver, and importing the existing saves were also checked on that device. This is qualitative feedback from one device; no measured frame-time or latency improvement is claimed.
