#!/usr/bin/env python3
"""Run production backend selection on the host, including changes between frames."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class FramegenBackendsTest(unittest.TestCase):
    def test_disabling_generation_releases_refresh_preference(self):
        source = (ROOT / "runtime/nvn/vulkan/framegen.c").read_text()
        start = source.index("void fg_update_refresh(void)")
        body = source[start:source.index("// device.c: whether", start)]
        harness = '''
#include <assert.h>
#include <stdlib.h>
#define __ANDROID__ 1
#include "settings.h"
Settings g_settings;
static int enabled, calls;
static float panel, surface;
int fg_any_enabled(void) { return enabled; }
void prefer_refresh(float hz) { calls++; panel = hz; }
void vk_surface_frame_rate(float hz) { surface = hz; }
''' + body + '''
int main(void) {
    fg_update_refresh(); assert(calls == 0);
    enabled = 1; fg_update_refresh(); assert(panel == 60 && surface == 60);
    g_settings.frame_gen_120 = true;
    fg_update_refresh(); assert(panel == 1000 && surface == 120);
    enabled = 0; fg_update_refresh(); assert(panel == 0 && surface == 0);
    assert(calls == 3);
    fg_update_refresh(); assert(calls == 3);
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix="las-fg-refresh-") as work:
            src, binary = Path(work) / "test.c", Path(work) / "test"
            src.write_text(harness)
            subprocess.run(["cc", "-std=c11", "-I", str(ROOT / "runtime"), str(src), "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)

    def test_lsfg_and_reprojection_are_mutually_exclusive(self):
        source = (ROOT / "runtime/nvn/vulkan/framegen.c").read_text()
        start = source.index("static int fg_setting(void)")
        body = source[start:source.index("static bool make_image", start)]
        harness = '''
#include <assert.h>
#include <stdlib.h>
#define __ANDROID__ 1
#include "settings.h"
Settings g_settings;
''' + body + '''
int main(void) {
    g_settings.frame_gen = false;
    assert(!fg_enabled());
    g_settings.frame_gen = true;
    g_settings.frame_gen_backend = FRAME_GEN_REPROJECTION;
    assert(fg_enabled());
    g_settings.frame_gen_backend = FRAME_GEN_LSFG;
    assert(!fg_enabled());
    g_settings.frame_gen_backend = FRAME_GEN_REPROJECTION;
    assert(fg_enabled());
    g_settings.frame_gen = false;
    assert(!fg_enabled());
    return 0;
}
'''
        with tempfile.TemporaryDirectory(prefix="las-fg-select-") as work:
            src, binary = Path(work) / "test.c", Path(work) / "test"
            src.write_text(harness)
            subprocess.run(["cc", "-std=c11", "-I", str(ROOT / "runtime"), str(src), "-o", str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__": unittest.main()
