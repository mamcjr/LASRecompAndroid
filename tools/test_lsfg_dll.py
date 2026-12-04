#!/usr/bin/env python3
"""Test the real DLL resource parser and transactional install using synthetic PE data."""
from pathlib import Path
import ctypes
from concurrent.futures import ThreadPoolExecutor
import os
import shlex
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def fixture(missing=False):
    ids = [255, 256, *range(280, 303)]
    image = bytearray(16384)
    def u16(off, value): struct.pack_into("<H", image, off, value)
    def u32(off, value): struct.pack_into("<I", image, off, value)
    u16(0, 0x5A4D)
    u32(0x3C, 0x80)
    u32(0x80, 0x4550)
    u16(0x86, 1)
    u16(0x94, 240)
    opt = 0x98
    u16(opt, 0x20B)
    u32(opt + 112 + 16, 0x1000)
    section = opt + 240
    for off, value in ((8, len(image) - 512), (12, 0x1000), (16, len(image) - 512), (20, 512)):
        u32(section + off, value)
    base = 512
    u16(base + 14, 1)
    u32(base + 16, 10)
    u32(base + 20, 0x80000000 | 24)
    u16(base + 24 + 14, len(ids))
    for i, resource in enumerate(ids):
        name = base + 40 + i * 8
        language = 240 + i * 24
        data = 840 + i * 16
        shader = 1280 + i * 256
        u32(name, resource + 49 + (1000 if missing and i == 0 else 0))
        u32(name + 4, 0x80000000 | language)
        u16(base + language + 14, 1)
        u32(base + language + 16, 1033)
        u32(base + language + 20, data)
        u32(base + data, 0x1000 + shader)
        # Complete minimal compute main. No copyrighted LSFG shader is used.
        words = [0x07230203, 0x10000, 0, 5, 0,
                 (2 << 16) | 17, 1, (3 << 16) | 14, 0, 1,
                 (5 << 16) | 15, 5, 3, 0x6E69616D, 0,
                 (6 << 16) | 16, 3, 17, 1, 1, 1,
                 (2 << 16) | 19, 1, (3 << 16) | 33, 2, 1,
                 (5 << 16) | 54, 1, 3, 0, 2,
                 (2 << 16) | 248, 4, (1 << 16) | 253, (1 << 16) | 56]
        u32(base + data + 4, len(words) * 4)
        struct.pack_into("<" + "I" * len(words), image, base + shader, *words)
    return bytes(image)


class LsfgDllTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory(prefix="las-lsfg-dll-")
        cls.directory = Path(cls.work.name)
        binary = cls.directory / "dll.so"
        subprocess.run(shlex.split(os.environ.get("CC", "cc")) + ["-std=c11", "-shared", "-fPIC",
                        str(ROOT / "runtime/nvn/vulkan/lsfg/lsfg_dll.c"), "-o", str(binary)], check=True)
        cls.lib = ctypes.CDLL(str(binary))
        cls.lib.lsfg_dll_validate.argtypes = [ctypes.c_char_p]

    @classmethod
    def tearDownClass(cls): cls.work.cleanup()

    def validate(self, content):
        path = self.directory / "candidate.dll"
        path.write_bytes(content)
        return self.lib.lsfg_dll_validate(os.fsencode(path))

    def test_accepts_expected_resources(self):
        self.assertEqual(self.validate(fixture()), 0)

    def test_rejects_missing_shader_and_truncation(self):
        self.assertNotEqual(self.validate(fixture(missing=True)), 0)
        data = fixture()
        for size in (0, 2, 63, 128, 511, 700, 1800):
            self.assertNotEqual(self.validate(data[:size]), 0, size)

    def test_rejects_oversized_file_before_reading_it(self):
        path = self.directory / "oversized.dll"
        with path.open("wb") as f:
            f.write(b"MZ")
            f.seek(64 * 1024 * 1024)
            f.write(b"\0")
        self.assertNotEqual(self.lib.lsfg_dll_validate(os.fsencode(path)), 0)

    def test_loads_all_expected_modules_and_frees_them(self):
        class Shader(ctypes.Structure):
            _fields_ = [("id", ctypes.c_uint32), ("nwords", ctypes.c_uint32),
                        ("words", ctypes.POINTER(ctypes.c_uint32))]
        class Modules(ctypes.Structure):
            _fields_ = [("n", ctypes.c_int), ("m", Shader * 25)]
        path = self.directory / "load.dll"
        path.write_bytes(fixture())
        modules = Modules()
        load, free = self.lib.lsfg_dll_load, self.lib.lsfg_modules_free
        load.argtypes = [ctypes.c_char_p, ctypes.POINTER(Modules)]
        free.argtypes = [ctypes.POINTER(Modules)]
        self.assertEqual(load(os.fsencode(path), ctypes.byref(modules)), 0)
        try:
            self.assertEqual(modules.n, 25)
            self.assertEqual([m.id for m in modules.m], [255, 256, *range(280, 303)])
            self.assertTrue(all(m.words[0] == 0x07230203 for m in modules.m))
        finally:
            free(ctypes.byref(modules))
        self.assertEqual(modules.n, 0)

    def test_failed_import_preserves_installed_dll(self):
        target, candidate = self.directory / "Lossless.dll", self.directory / "import.tmp"
        target.write_bytes(b"previous working DLL")
        candidate.write_bytes(fixture(missing=True))
        install = self.lib.lsfg_dll_install
        install.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
        self.assertNotEqual(install(os.fsencode(candidate), os.fsencode(target)), 0)
        self.assertEqual(target.read_bytes(), b"previous working DLL")
        candidate.write_bytes(fixture())
        self.assertEqual(install(os.fsencode(candidate), os.fsencode(target)), 0)
        self.assertEqual(target.read_bytes(), fixture())
        self.assertFalse(candidate.exists())

    def test_import_validation_can_overlap_render_thread_loading(self):
        valid, invalid = self.directory / "valid.dll", self.directory / "invalid.dll"
        valid.write_bytes(fixture())
        invalid.write_bytes(fixture(missing=True))
        def validate_one(i):
            path = valid if i % 2 else invalid
            return self.lib.lsfg_dll_validate(os.fsencode(path)) == 0, bool(i % 2)
        with ThreadPoolExecutor(max_workers=4) as pool:
            for actual, expected in pool.map(validate_one, range(2000)):
                self.assertEqual(actual, expected)

    def test_damaged_spirv_preserves_installed_dll(self):
        target, candidate = self.directory / "working.dll", self.directory / "damaged.tmp"
        target.write_bytes(b"previous working DLL")
        damaged = bytearray(fixture())
        struct.pack_into("<I", damaged, 512 + 1280 + 20, 0)  # zero-sized instruction
        candidate.write_bytes(damaged)
        install = self.lib.lsfg_dll_install
        install.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
        self.assertNotEqual(install(os.fsencode(candidate), os.fsencode(target)), 0)
        self.assertEqual(target.read_bytes(), b"previous working DLL")


if __name__ == "__main__": unittest.main()
