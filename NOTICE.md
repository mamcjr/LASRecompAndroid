# LSFG and distribution licenses

LAS Recomp and this project's own code are MIT (see LICENSE).

`runtime/nvn/vulkan/lsfg/` is GPL-3.0-or-later. It is adapted from TOTKDroid's snapshot of Swap2-Native's C port of Eden's Lossless Scaling frame generation, based on lsfg-vk. The folder retains its SPDX copyright notices and COPYING. LAS-specific presentation glue outside that folder remains MIT.

An Android APK/libmain.so built with this module is distributed as a combined work under GPL-3.0-or-later, with the corresponding complete source. LSFG is included by default (`LAS_LSFG=ON`). Use `./gradlew assembleDebug -PlasLsfg=false` or CMake `-DLAS_LSFG=OFF` to build without the GPL module; the rest of this project remains MIT.

Lossless.dll and its proprietary shaders are never included in this repository or the APK. They are read from the user's own compatible DLL at runtime. Importing a DLL does not execute its Windows machine code.

Other third-party components retain their own licenses and attributions in README.md and their source directories.
