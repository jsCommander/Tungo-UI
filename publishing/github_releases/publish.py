#!/usr/bin/env python3
"""Build four TunGo installers locally. Upload only with --publish."""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import zipfile
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
REPOSITORY = "jsCommander/Tungo-UI"

sys.path.insert(0, str(ROOT / "packaging"))
from build_desktop import require_tool


def run(*args: str) -> None:
    subprocess.run(args, cwd=ROOT, check=True)


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def validate_release(version: str) -> str:
    tag = f"v{version}"
    if git("status", "--porcelain"):
        raise RuntimeError("Commit the source tree before uploading a release")
    if git("tag", "--list", tag, "--points-at", "HEAD") != tag:
        raise RuntimeError(f"Check out the commit tagged {tag} before building")
    commit = git("rev-parse", "HEAD")
    lines = git("ls-remote", "--tags", f"https://github.com/{REPOSITORY}.git",
                f"refs/tags/{tag}", f"refs/tags/{tag}^{{}}").splitlines()
    remote = {ref: sha for sha, ref in (line.split() for line in lines)}
    if remote.get(f"refs/tags/{tag}^{{}}", remote.get(f"refs/tags/{tag}")) != commit:
        raise RuntimeError(f"Push the tag {tag} for this commit to {REPOSITORY} before uploading")
    return tag


def release_notes(tag: str) -> Path:
    path = ROOT / "publishing/github_releases/notes" / f"{tag}.md"
    if not path.is_file():
        raise RuntimeError(f"Missing release notes: {path}")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines or lines[0] != "## Что нового" or "## What's new" not in lines:
        raise RuntimeError(f"Expected Russian and English release notes in {path}")
    split = lines.index("## What's new")
    ru, en = lines[1:split], lines[split + 1:]
    if not ru or len(ru) != len(en) or any(not line.startswith("- ") for line in ru + en):
        raise RuntimeError(f"Expected matching non-empty bullet lists in {path}")
    return path


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def build_release(options: argparse.Namespace, version: str, output: Path) -> list[Path]:
    work = output / "build"
    work.mkdir()
    linux, macos, android, windows = (work / name for name in ("linux", "macos", "android", "windows"))
    common = ["--go", options.go, "--godot", options.godot]
    linux_args = ["--zig", options.zig] if options.zig else []
    macos_args = []
    if not options.macos_sign:
        macos_args.append("--unsigned")
    for flag, value in (("--lipo", options.lipo), ("--sign", options.macos_sign),
                        ("--network-extension-app-profile", options.macos_app_profile),
                        ("--network-extension-tunnel-profile", options.macos_tunnel_profile),
                        ("--notary-profile", options.macos_notary_profile)):
        if value:
            macos_args.extend((flag, value))
    if not options.windows_installer:
        archive = options.wintun_archive
        if sha256(archive) != "07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51":
            raise RuntimeError("Expected the official wintun-0.14.1.zip")
        with zipfile.ZipFile(archive) as wintun:
            dll = wintun.extract("wintun/bin/amd64/wintun.dll", work)
            license_file = wintun.extract("wintun/LICENSE.txt", work)
    run(sys.executable, "packaging/macos/build_macos.py", *common, "--output", str(macos),
        *macos_args)
    run(sys.executable, "packaging/linux/build_linux.py", *common, "--output", str(linux), *linux_args)
    if not options.windows_installer:
        run(sys.executable, "packaging/windows/build_windows.py", *common, "--output", str(windows),
            "--unsigned", "--wintun", dll, "--wintun-license", license_file)
    run(sys.executable, "packaging/android/build_android.py", *common, "--output", str(android), "--release")

    artifacts = [
        linux / f"TunGo-Setup-{version}-linux-x86_64.run",
        macos / f"TunGo-Setup-{version}-macos-universal.zip",
        android / f"TunGo-{version}-android-arm64.apk",
        options.windows_installer or windows / f"TunGo-Setup-{version}-windows-x86_64.exe",
    ]
    checksums = {}
    for artifact in artifacts:
        if not artifact.is_file() or artifact.stat().st_size == 0:
            raise RuntimeError(f"Missing release artifact: {artifact}")
        checksums[artifact] = sha256(artifact)
    manifest = work / "SHA256SUMS"
    manifest.write_text("".join(f"{digest}  {path.name}\n" for path, digest in checksums.items()))
    for artifact, checksum in checksums.items():
        copied = Path(shutil.copy2(artifact, output))
        if sha256(copied) != checksum:
            raise RuntimeError(f"Release copy failed checksum verification: {copied.name}")
    return [output / artifact.name for artifact in artifacts]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default=os.environ.get("GO_BIN") or "go")
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN") or "godot")
    parser.add_argument("--zig", help="Optional Linux x86-64 tray cross-compiler")
    parser.add_argument("--lipo", help="Universal Mach-O packager")
    parser.add_argument("--macos-sign", help="Developer ID Application identity")
    parser.add_argument("--macos-app-profile", help="Developer ID provisioning profile for TunGo on macOS")
    parser.add_argument("--macos-tunnel-profile", help="Developer ID provisioning profile for the macOS packet tunnel")
    parser.add_argument("--macos-notary-profile", help="notarytool keychain profile")
    parser.add_argument("--wintun-archive", type=Path, default=ROOT / "temp/wintun-0.14.1.zip")
    parser.add_argument("--windows-installer", type=Path, help="Signed installer from packaging/windows/build_windows.py")
    parser.add_argument("--output", type=Path, help="Fresh directory; defaults to releases/v<version>")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--build-only", action="store_true", help="Build without uploading (default)")
    mode.add_argument("--publish", action="store_true", help="Publish all four installers to GitHub")
    options = parser.parse_args()
    if not os.environ.get("ANDROID_RELEASE_KEY"):
        raise RuntimeError("ANDROID_RELEASE_KEY is required to sign the release APK")
    for field, name in (("go", "Go"), ("godot", "Godot")):
        setattr(options, field, require_tool(getattr(options, field), name))
    version = re.search(r'^config/version="(\d+\.\d+\.\d+)"$', (ROOT / "godot/project.godot").read_text(), re.M)
    if version is None:
        raise RuntimeError("Set config/version in godot/project.godot to X.Y.Z")
    if options.windows_installer:
        options.windows_installer = options.windows_installer.resolve()
        if options.windows_installer.name != f"TunGo-Setup-{version[1]}-windows-x86_64.exe" or not options.windows_installer.is_file():
            raise RuntimeError("Supply the signed Windows installer for the same version")
    output = (options.output or ROOT / "releases" / f"v{version[1]}").resolve()
    if options.publish:
        gh = require_tool("gh", "GitHub CLI")
        tag = validate_release(version[1])
        notes = release_notes(tag)
    output.mkdir(parents=True)
    artifacts = build_release(options, version[1], output)
    if options.publish:
        if validate_release(version[1]) != tag:
            raise RuntimeError("Release tag changed during build")
        run(gh, "release", "create", tag, "--repo", REPOSITORY, "--verify-tag", "--latest",
            "--title", f"TunGo {version[1]}", "--notes-file", str(notes), *(str(path) for path in artifacts))
    print(f"Release files: {output}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Release stopped: {error}") from None
