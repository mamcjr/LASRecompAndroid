#!/usr/bin/env python3
"""Verify every packaged ELF dependency is bundled or public at the minimum Android API."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZipFile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("apk", type=Path)
parser.add_argument("ndk", type=Path)
parser.add_argument("--api", default="30")
args = parser.parse_args()
toolchain = args.ndk / "toolchains/llvm/prebuilt/linux-x86_64"
readelf = toolchain / "bin/llvm-readelf"
public = {p.name for p in (toolchain / f"sysroot/usr/lib/aarch64-linux-android/{args.api}").glob("*.so")}
assert public, "No Android public library stubs found"
with ZipFile(args.apk) as apk, tempfile.TemporaryDirectory(prefix="las-apk-libs-") as work:
    entries = [n for n in apk.namelist() if n.startswith("lib/arm64-v8a/") and n.endswith(".so")]
    bundled = {Path(n).name for n in entries}
    missing = []
    for name in entries:
        path = Path(work) / Path(name).name
        path.write_bytes(apk.read(name))
        output = subprocess.check_output([str(readelf), "--dynamic", "--wide", str(path)], text=True)
        for library in re.findall(r"\(NEEDED\).*?\[([^]]+)\]", output):
            if library not in public and library not in bundled:
                missing.append(f"{path.name} requires missing {library}")
    if missing:
        raise SystemExit("\n".join(missing))
    print(f"{len(entries)} packaged ARM64 libraries have complete dependency closure")
