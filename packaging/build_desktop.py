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


def backend_link_flags(use_update_key: bool = True) -> str:
    key = os.environ.get("TUNGO_UPDATE_PUBLIC_KEY", "") if use_update_key else ""
    if not key:
        return "-s -w"
    if not re.fullmatch(r"[a-fA-F0-9]{64}", key):
        raise RuntimeError("TUNGO_UPDATE_PUBLIC_KEY must be an Ed25519 public key in hex")
    return "-s -w -X tungo-app/vpn-backend/services/updates.publicKeyHex=" + key


def godot_templates(godot: str) -> Path:
    version = subprocess.check_output([godot, "--version", "--", "--test-profile"], text=True).strip()
    match = re.match(r"^(\d+\.\d+(?:\.\d+)?\.[^.]+)", version)
    if not match:
        raise RuntimeError(f"Cannot determine Godot template version from: {version}")
    engine = Path(godot).resolve().parent
    if any((engine / marker).exists() for marker in ("_sc_", "._sc_")):
        data = engine / "editor_data"
    elif platform.system() == "Darwin":
        data = Path.home() / "Library/Application Support/Godot"
    elif platform.system() == "Windows":
        data = Path(os.environ.get("APPDATA", str(Path.home() / "AppData/Roaming"))) / "Godot"
    else:
        data = Path(os.environ.get("XDG_DATA_HOME", str(Path.home() / ".local/share"))) / "godot"
    return data / "export_templates" / match[1]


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


def build(go: str, target: str | None = None, *, lipo: str | None = None) -> tuple[Path, Path]:
    host = platform.system()
    target = target or {"Darwin": "macos", "Linux": "linux", "Windows": "windows"}[host]
    go = require_tool(go, "Go")
    if target == "macos":
        lipo = require_tool(lipo or ("lipo" if host == "Darwin" else "llvm-lipo"),
                            "Universal Mach-O packager (lipo or llvm-lipo)")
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
            flags = backend_link_flags() if executable == "tungo-backend" else "-s -w"
            subprocess.run([go, "build", "-trimpath", f"-ldflags={flags}", "-o", str(binary),
                            f"./{package}"], cwd=ROOT, env=env, check=True)
            inputs.append(binary)
        destination = output / (executable + (".exe" if target == "windows" else ""))
        if target == "macos":
            subprocess.run([lipo, "-create", *(str(path) for path in inputs),
                            "-output", str(destination)], check=True)
            if host == "Darwin":
                subprocess.run(["codesign", "--force", "--sign", "-", str(destination)], check=True)
        else:
            shutil.copy2(inputs[0], destination)
        results.append(destination)
    return results[0], results[1]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default=os.environ.get("GO_BIN") or shutil.which("go") or "go")
    parser.add_argument("--target", choices=["macos", "linux", "windows"])
    parser.add_argument("--lipo", help="Universal Mach-O packager; defaults to lipo on Mac or llvm-lipo elsewhere")
    args = parser.parse_args()
    print(build(args.go, args.target, lipo=args.lipo))
