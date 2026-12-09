#!/usr/bin/env python3
"""Build only the Linux Godot tray extension, using the running engine's C ABI."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import platform
import shlex
import shutil
import sys
from uuid import uuid4
import subprocess

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import require_tool, run_godot

ROOT = Path(__file__).resolve().parents[2]
LIBRARY = "libtungo_tray.linux.x86_64.so"
DESCRIPTOR = "linux_tray.gdextension"


def build_tray(godot: str, zig: str | None = None) -> Path:
    engine = require_tool(godot, "Godot")
    if zig:
        compiler = [require_tool(zig, "Zig"), "cc", "-target", "x86_64-linux-gnu.2.31"]
    elif platform.system() == "Linux" and platform.machine() in ("x86_64", "AMD64"):
        compiler = shlex.split(os.environ.get("CC", "cc"))
        if not compiler:
            raise RuntimeError("CC must name a C compiler")
        compiler[0] = require_tool(compiler[0], "C compiler")
    else:
        raise RuntimeError("Cross-compiling the Linux tray requires --zig /path/to/zig")
    work = ROOT / "godot/temp" / ("tray-build-" + uuid4().hex[:8])
    work.mkdir(parents=True)
    (work.parent / ".gdignore").touch()
    run_godot([engine, "--headless", "--dump-extension-api", "--dump-gdextension-interface",
               "--", "--test-profile"], cwd=work)
    api = json.loads((work / "extension_api.json").read_text())
    sizes = next(item["sizes"] for item in api["builtin_class_sizes"]
                 if item["build_configuration"] == "float_64")
    actual = {item["name"]: item["size"] for item in sizes}
    for name, size in {"Variant": 24, "String": 8, "StringName": 8, "PackedByteArray": 16}.items():
        if actual[name] != size:
            raise RuntimeError(f"Unsupported Godot ABI: {name} has size {actual[name]}, expected {size}")
    source = ROOT / "platforms/linux/tray"
    subprocess.run([*compiler, "-std=c11", "-D_DEFAULT_SOURCE", "-shared", "-fPIC",
                    "-Wall", "-Wextra", "-Werror", "-I", str(work),
                    str(source / "godot_tray.c"), str(source / "linux_tray.c"),
                    "-ldl", "-o", str(work / LIBRARY)], check=True)
    output = ROOT / "godot/temp/bin/linux" / LIBRARY
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(work / LIBRARY, output)
    shutil.copy2(source / DESCRIPTOR, output.parent / DESCRIPTOR)
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN") or "godot")
    parser.add_argument("--zig", help="Zig cross-compiler; targets Linux x86-64 glibc 2.31")
    args = parser.parse_args()
    print(build_tray(args.godot, args.zig))
