#!/usr/bin/env python3
"""Build the application's Go backend and privileged tunnel process."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import uuid

from prepare_godot_assets import prepare_godot_assets

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "godot"


def require_tool(executable: str, name: str) -> str:
    resolved = shutil.which(executable)
    if not resolved:
        raise RuntimeError(f"{name} executable not found: {executable}")
    return os.path.abspath(resolved)


def run_godot(command: list[str], *, cwd: Path) -> None:
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    print(result.stdout, end="", flush=True)
    output = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", result.stdout)
    if result.returncode or re.search(
        r"^\s*(?:(?:SCRIPT|USER|SHADER)\s+)?(?:WARNING|ERROR):"
        r"|\[(?:WARN|WARNING|ERROR)\]|^\s*(?:Parse|Parser|Compile) Error:"
        r"|Leaked instance|Resource still in use", output, re.M | re.I,
    ):
        raise RuntimeError("Godot failed or produced diagnostics; inspect the build log")


def build(go: str, target: str | None = None) -> tuple[Path, Path]:
    target = target or {"Darwin": "macos", "Linux": "linux", "Windows": "windows"}[platform.system()]
    go = require_tool(go, "Go")
    prepare_godot_assets(ROOT)
    goos = {"macos": "darwin", "linux": "linux", "windows": "windows"}[target]
    architectures = ("arm64", "amd64") if target == "macos" else ("amd64",)
    work = UI / "temp" / f"desktop-build-{target}-{uuid.uuid4().hex[:8]}"
    work.mkdir(parents=True)
    (UI / "temp/.gdignore").touch()
    output = UI / "temp/bin" if target == "macos" else UI / "temp/bin" / target
    output.mkdir(parents=True, exist_ok=True)
    results = []
    for executable, package in (("tungo-backend", "vpn-backend"), ("tungo-tunnel", "vpn-backend/tunnel-process")):
        inputs = []
        for arch in architectures:
            binary = work / f"{arch}-{executable}"
            env = dict(os.environ, GOOS=goos, GOARCH=arch, CGO_ENABLED="0")
            subprocess.run([go, "build", "-trimpath", "-ldflags=-s -w", "-o", str(binary),
                            f"./{package}"], cwd=ROOT, env=env, check=True)
            inputs.append(binary)
        destination = output / (executable + (".exe" if target == "windows" else ""))
        if target == "macos":
            subprocess.run(["lipo", "-create", *(str(path) for path in inputs),
                            "-output", str(destination)], check=True)
            subprocess.run(["codesign", "--force", "--sign", "-", str(destination)], check=True)
        else:
            shutil.copy2(inputs[0], destination)
        results.append(destination)
    return results[0], results[1]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default=os.environ.get("GO_BIN") or shutil.which("go") or "go")
    parser.add_argument("--target", choices=["macos", "linux", "windows"])
    args = parser.parse_args()
    print(build(args.go, args.target))
