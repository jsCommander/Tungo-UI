#!/usr/bin/env python3
"""Build the Windows x86-64 Godot installer."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from uuid import uuid4

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import ROOT, UI, build, require_tool, run_godot
from build_notices import collect
from build_installer import build_worker, export_installer


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default="go")
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--signtool", default="signtool.exe")
    parser.add_argument("--unsigned", action="store_true", help="Build without Authenticode")
    parser.add_argument("--publisher-thumbprint", help="Authenticode signing certificate in the Windows certificate store")
    parser.add_argument("--timestamp-url", help="RFC 3161 timestamp service for the code signing certificate")
    parser.add_argument("--wintun", required=True, type=Path, help="Path to the x86-64 Wintun DLL")
    parser.add_argument("--wintun-license", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if os.name != "nt" and not args.unsigned:
        raise RuntimeError("Use --unsigned when cross-building without Windows SignTool")
    if args.unsigned and (args.publisher_thumbprint or args.timestamp_url):
        parser.error("--unsigned cannot be combined with signing options")
    if not args.unsigned and not (args.publisher_thumbprint and args.timestamp_url):
        raise RuntimeError("The signed installer requires a signing certificate and timestamp URL")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    version = re.search(r'^config/version="(\d+\.\d+\.\d+)"$', (UI / "project.godot").read_text(), re.M)[1]
    godot = require_tool(args.godot, "Godot")
    backend, tunnel = build(args.go, "windows")
    staging = ROOT / "temp" / ("windows-" + uuid4().hex)
    staging.mkdir(parents=True)
    run_godot([godot, "--headless", "--path", str(UI), "--editor", "--import", "--quit",
               "--", "--test-profile"], cwd=ROOT)
    run_godot([godot, "--headless", "--path", str(UI), "--export-release", "Windows",
               str(staging / "TunGo.exe"), "--", "--test-profile"], cwd=ROOT)

    shutil.copy2(backend, staging)
    shutil.copy2(tunnel, staging)
    shutil.copy2(args.wintun, staging / "wintun.dll")
    shutil.copy2(args.wintun_license, staging / "Wintun-LICENSE.txt")
    shutil.copy2(ROOT / "LICENSE", staging)
    (staging / "THIRD-PARTY-NOTICES.txt").write_text(collect(args.go), encoding="utf-8")
    build_worker(args.go, "windows", {}, staging / "TunGoMaintenance.exe")

    def sign(binary: Path) -> None:
        if args.unsigned:
            return
        signtool = require_tool(args.signtool, "Windows SDK SignTool")
        subprocess.run([signtool, "sign", "/sha1", args.publisher_thumbprint, "/fd", "SHA256",
                        "/tr", args.timestamp_url, "/td", "SHA256", str(binary)], check=True)
        subprocess.run([signtool, "verify", "/pa", str(binary)], check=True)

    for binary in staging.glob("*.exe"):
        sign(binary)
    installer = output / f"TunGo-Setup-{version}-windows-x86_64.exe"
    payload = staging.parent / ("worker-" + uuid4().hex + ".exe")
    files = {name: staging / name for name in (
        "TunGo.exe", "tungo-backend.exe", "tungo-tunnel.exe", "TunGoMaintenance.exe",
        "wintun.dll", "Wintun-LICENSE.txt", "LICENSE", "THIRD-PARTY-NOTICES.txt")}
    build_worker(args.go, "windows", files, payload)
    sign(payload)
    export_installer(godot, "Windows", payload, installer)
    sign(installer)
    digest = hashlib.sha256(installer.read_bytes()).hexdigest()
    (output / "SHA256SUMS").write_text(f"{digest}  {installer.name}\n")
    print(installer)


if __name__ == "__main__":
    main()
