#!/usr/bin/env python3
"""Exercise production Android settings with isolated files, without a phone."""
from pathlib import Path
import os
import shlex
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LsfgSettingsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory(prefix="las-lsfg-settings-")
        cls.directory = Path(cls.work.name)
        stub = cls.directory / "stub.c"
        stub.write_text('''
#include <stdlib.h>
#include "input_bind.h"
#include <SDL3/SDL_locale.h>
SDL_Locale **SDL_GetPreferredLocales(int *n) { *n = 0; return NULL; }
void SDL_free(void *p) { free(p); }
bool bind_settings_load(const char *k, const char *v) { (void)k; (void)v; return false; }
void bind_settings_save(FILE *f) { (void)f; }
void settings_load(void);
void settings_save(void);
int main(void) { settings_load(); settings_save(); return 0; }
''')
        colours = (ROOT / "runtime/nvn/texpatch.c").read_text()
        with stub.open("a") as f:
            f.write('#include "settings.h"\n')
            for name in ("g_tunic_colours", "g_heart_colours"):
                start = colours.index("const char *const " + name)
                f.write(colours[start:colours.index(";", start) + 1] + "\n")
        cls.binary = cls.directory / "settings"
        subprocess.run(shlex.split(os.environ.get("CC", "clang")) + ["-std=gnu11", "-D__ANDROID__", "-I", str(ROOT / "runtime"),
                        "-I", str(ROOT / "android/deps/out/include"),
                        str(ROOT / "runtime/settings.c"), str(stub), "-o", str(cls.binary)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.work.cleanup()

    def roundtrip(self, text):
        ini = self.directory / "test.ini"
        ini.write_text(text)
        subprocess.run([str(self.binary)], env={**os.environ, "LARECOMP_SETTINGS": str(ini)}, check=True)
        return dict(line.split(" = ", 1) for line in ini.read_text().splitlines()
                    if " = " in line and not line.startswith("#"))

    def test_old_configuration_keeps_reprojection(self):
        saved = self.roundtrip("frame_gen = 1\nframe_gen_flow = 1\n")
        self.assertEqual(saved.get("frame_gen_backend"), "reprojection")
        self.assertEqual(saved["frame_gen"], "1")
        self.assertEqual(saved["frame_gen_flow"], "1")

    def test_lsfg_selection_survives_save_and_reload(self):
        saved = self.roundtrip("frame_gen = 1\nframe_gen_backend = lsfg\nframe_gen_120 = 1\n")
        self.assertEqual(saved.get("frame_gen_backend"), "lsfg")
        saved = self.roundtrip("\n".join(f"{k} = {v}" for k, v in saved.items()))
        self.assertEqual(saved.get("frame_gen_backend"), "lsfg")
        self.assertEqual(saved["frame_gen_120"], "1")

    def test_unknown_backend_falls_back_to_reprojection(self):
        self.assertEqual(self.roundtrip("frame_gen_backend = future\n").get("frame_gen_backend"), "reprojection")


if __name__ == "__main__":
    unittest.main()
