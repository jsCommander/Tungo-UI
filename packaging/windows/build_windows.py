#!/usr/bin/env python3
"""Build the Windows x86-64 portable archive or signed installer."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from uuid import uuid4
from zipfile import ZIP_DEFLATED, ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import ROOT, UI, build, require_tool, run_godot
from build_notices import collect


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default="go")
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--portable", action="store_true", help="Build the portable ZIP instead of the signed installer")
    parser.add_argument("--iscc", default="ISCC.exe")
    parser.add_argument("--signtool", default="signtool.exe")
    parser.add_argument("--publisher-thumbprint", help="Authenticode signing certificate in the Windows certificate store")
    parser.add_argument("--timestamp-url", help="RFC 3161 timestamp service for the code signing certificate")
    parser.add_argument("--wintun", required=True, type=Path, help="Path to the x86-64 Wintun DLL")
    parser.add_argument("--wintun-license", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if not args.portable:
        if os.name != "nt":
            raise RuntimeError("Run the Windows installer build on Windows")
        if not (args.publisher_thumbprint and args.timestamp_url and os.environ.get("TUNGO_UPDATE_PUBLIC_KEY")):
            raise RuntimeError("The signed installer requires a signing certificate, timestamp URL and TUNGO_UPDATE_PUBLIC_KEY")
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
    if args.portable:
        (staging / "INSTALL.txt").write_text(
            "Extract the whole archive and run TunGo.exe. Keep wintun.dll alongside the application.\n",
            encoding="utf-8",
        )
        archive = output / f"TunGo-{version}-windows-x86_64.zip"
        with ZipFile(archive, "x", compression=ZIP_DEFLATED) as package:
            for path in sorted(staging.iterdir()):
                package.write(path, arcname=f"TunGo/{path.name}")
        print(archive)
        return
    iscc = require_tool(args.iscc, "Inno Setup compiler")
    signtool = require_tool(args.signtool, "Windows SDK SignTool")
    signing = ["sign", "/sha1", args.publisher_thumbprint, "/fd", "SHA256",
               "/tr", args.timestamp_url, "/td", "SHA256"]
    for binary in staging.glob("*.exe"):
        subprocess.run([signtool, *signing, str(binary)], check=True)
    subprocess.run([iscc, f"/DAppVersion={version}", f"/DBundleDir={staging}", f"/O{output}",
                    str(Path(__file__).with_name("TunGo.iss"))], check=True)
    installer = output / f"TunGo-Setup-{version}-windows-x86_64.exe"
    subprocess.run([signtool, *signing, str(installer)], check=True)
    subprocess.run([signtool, "verify", "/pa", str(installer)], check=True)
    installer.with_suffix(".update-key").write_text(os.environ["TUNGO_UPDATE_PUBLIC_KEY"] + "\n", encoding="ascii")
    print(installer)


if __name__ == "__main__":
    main()
