#!/usr/bin/env python3
"""Build TunGo packages and publish them as the latest GitHub Release in jsCommander/Tungo-UI."""

from __future__ import annotations

import argparse
import configparser
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
REPOSITORY = "jsCommander/Tungo-UI"
ED25519_PUBLIC_KEY_PREFIX = bytes.fromhex("302a300506032b6570032100")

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


def update_public_key(openssl: str, key: Path) -> str:
    encoded = subprocess.check_output([openssl, "pkey", "-in", str(key), "-pubout", "-outform", "DER"])
    if not encoded.startswith(ED25519_PUBLIC_KEY_PREFIX) or len(encoded) != len(ED25519_PUBLIC_KEY_PREFIX) + 32:
        raise RuntimeError("The update signing key must be Ed25519")
    return encoded[len(ED25519_PUBLIC_KEY_PREFIX):].hex()


def sign_update_manifest(options: argparse.Namespace, version: str, output: Path, packages: dict[str, Path]) -> tuple[Path, Path]:
    records = {}
    for target, path in packages.items():
        with path.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        records[target] = {"file": path.name, "size": path.stat().st_size, "sha256": digest}
    presets = configparser.ConfigParser(interpolation=None)
    presets.read(ROOT / "godot/export_presets.cfg")
    records["android/arm64"]["version_code"] = presets.getint("preset.2.options", "version/code")
    manifest = output / "update.json"
    signature = output / "update.json.sig"
    manifest.write_text(json.dumps({"schema": 1, "version": version, "packages": records}, indent=2) + "\n")
    run(options.openssl, "pkeyutl", "-sign", "-rawin", "-inkey", str(options.update_signing_key),
        "-in", str(manifest), "-out", str(signature))
    return manifest, signature


def build_release(options: argparse.Namespace, version: str, output: Path) -> list[Path]:
    linux, macos, android = (output / name for name in ("linux", "macos", "android"))
    common = ["--go", options.go, "--godot", options.godot]
    linux_args = ["--zig", options.zig, "--binarycreator", options.binarycreator, "--installer-only"]
    for flag, path in (("--installerbase", options.installerbase),
                       ("--setup-runtime", options.setup_runtime), ("--container", options.container)):
        if path:
            linux_args.extend((flag, path))
    macos_args = ["--rcodesign", options.rcodesign]
    for flag, value in (("--lipo", options.lipo), ("--sign", options.macos_sign)):
        if value:
            macos_args.extend((flag, value))
    update_key = options.update_signing_key
    if update_key:
        macos_args.extend(("--installer-sign", options.macos_installer_sign, "--notary-profile", options.macos_notary_profile))
    run(sys.executable, "packaging/linux/build_linux.py", *common, "--output", str(linux), *linux_args)
    run(sys.executable, "packaging/macos/build_macos.py", *common, "--output", str(macos),
        "--format", "zip", *macos_args)
    run(sys.executable, "packaging/android/build_android.py", *common, "--output", str(android), "--release",
        "--update-channel", "github")

    artifacts = [
        linux / f"TunGo-Setup-{version}-linux-x86_64.run",
        macos / f"TunGo-{version}-macos-universal.zip",
        android / f"TunGo-{version}-android-arm64.apk",
        macos / f"TunGo-{version}-source.tar.gz",
    ]
    if options.windows_portable:
        artifacts.append(options.windows_portable)
    if update_key:
        mac_installer = macos / f"TunGo-{version}-macos-universal.pkg"
        windows_installer = output / options.windows_installer.name
        shutil.copy2(options.windows_installer, windows_installer)
        artifacts.extend((mac_installer, windows_installer))
        artifacts.extend(sign_update_manifest(options, version, output, {
            "linux/amd64": artifacts[0],
            "darwin/amd64": mac_installer,
            "darwin/arm64": mac_installer,
            "android/arm64": artifacts[2],
            "windows/amd64": windows_installer,
        }))
    checksums = []
    for artifact in artifacts:
        if not artifact.is_file() or artifact.stat().st_size == 0:
            raise RuntimeError(f"Missing release artifact: {artifact}")
        with artifact.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        checksums.append(f"{digest}  {artifact.name}\n")
    manifest = output / "SHA256SUMS"
    manifest.write_text("".join(checksums))
    return [*artifacts, manifest]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default=os.environ.get("GO_BIN") or "go")
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN") or "godot")
    parser.add_argument("--zig", default="zig", help="Linux x86-64 tray compiler")
    parser.add_argument("--binarycreator", default=os.environ.get("BINARYCREATOR") or "binarycreator",
                        help="Qt IFW binarycreator for the current host")
    parser.add_argument("--installerbase", help="Qt IFW Linux x86-64 installerbase for collecting a new runtime")
    parser.add_argument("--setup-runtime", help="Use an existing Linux Qt IFW runtime instead of a container")
    parser.add_argument("--container", help="Docker or Podman executable for the Linux installer runtime")
    parser.add_argument("--lipo", help="Universal Mach-O packager; defaults to lipo or llvm-lipo")
    parser.add_argument("--macos-sign", help="Optional Keychain signing identity on macOS")
    parser.add_argument("--macos-installer-sign", help="Developer ID Installer signing identity for updates")
    parser.add_argument("--macos-notary-profile", help="notarytool keychain profile")
    parser.add_argument("--windows-installer", type=Path, help="Signed installer produced by packaging/windows/build_windows.py")
    parser.add_argument("--windows-portable", type=Path, help="Windows ZIP produced by packaging/windows/build_windows.py --portable")
    parser.add_argument("--update-signing-key", type=Path, help="Ed25519 private key file outside the repository")
    parser.add_argument("--openssl", default="openssl", help="OpenSSL 3 executable")
    parser.add_argument("--rcodesign", default="rcodesign", help="macOS bundle signer on Linux")
    parser.add_argument("--output", type=Path, help="Fresh directory; defaults to releases/v<version>")
    parser.add_argument("--build-only", action="store_true", help="Build and verify without uploading to GitHub")
    options = parser.parse_args()
    host = platform.system()
    if host not in ("Darwin", "Linux"):
        raise RuntimeError("Run the release script on macOS or Linux")
    if host == "Darwin" and not (options.installerbase or options.setup_runtime):
        raise RuntimeError("On macOS, pass --setup-runtime or the Linux Qt IFW --installerbase")
    if host == "Linux" and options.macos_sign:
        raise RuntimeError("--macos-sign selects a Keychain identity; configure rcodesign on Linux")
    if not os.environ.get("ANDROID_RELEASE_KEY"):
        raise RuntimeError("ANDROID_RELEASE_KEY is required to sign the release APK")
    for field, name in (("go", "Go"), ("godot", "Godot"), ("zig", "Zig"), ("binarycreator", "Qt IFW binarycreator")):
        setattr(options, field, require_tool(getattr(options, field), name))
    if options.setup_runtime:
        options.setup_runtime = str(Path(options.setup_runtime).expanduser().resolve())
        if not (Path(options.setup_runtime) / "installerbase").is_file():
            raise RuntimeError(f"Linux installerbase not found in runtime: {options.setup_runtime}")
    else:
        if options.installerbase and not Path(options.installerbase).is_file():
            raise RuntimeError(f"Linux installerbase not found: {options.installerbase}")
        options.container = require_tool(options.container or shutil.which("podman") or "docker",
                                         "Podman or Docker for the Qt IFW runtime")
        subprocess.run([options.container, "info"], cwd=ROOT, stdout=subprocess.DEVNULL, check=True)
    if host == "Linux":
        options.rcodesign = require_tool(options.rcodesign, "rcodesign")
        options.lipo = require_tool(options.lipo or "llvm-lipo", "llvm-lipo")
    version = re.search(r'^config/version="(\d+\.\d+\.\d+)"$', (ROOT / "godot/project.godot").read_text(), re.M)
    if version is None:
        raise RuntimeError("Set config/version in godot/project.godot to X.Y.Z")
    if options.windows_portable:
        options.windows_portable = options.windows_portable.resolve()
        if options.windows_portable.name != f"TunGo-{version[1]}-windows-x86_64.zip" or not options.windows_portable.is_file():
            raise RuntimeError("Supply the portable Windows ZIP for the same version")
    elif not options.build_only and not options.update_signing_key:
        raise RuntimeError("Supply --windows-portable to publish all four platforms")
    if options.update_signing_key:
        if host != "Darwin" or not all((options.macos_sign, options.macos_installer_sign, options.macos_notary_profile)):
            raise RuntimeError("An all-platform update release requires macOS and the Apple signing and notary options")
        key = options.update_signing_key.resolve()
        if key.is_relative_to(ROOT) or not key.is_file():
            raise RuntimeError("Keep the update signing key in a file outside the repository")
        options.update_signing_key = key
        windows = options.windows_installer
        if windows is None or not windows.is_file() or windows.name != f"TunGo-Setup-{version[1]}-windows-x86_64.exe":
            raise RuntimeError("Supply the signed Windows installer for the same version")
        options.windows_installer = windows.resolve()
        options.openssl = require_tool(options.openssl, "OpenSSL 3")
        public_key = update_public_key(options.openssl, key)
        windows_key = windows.with_suffix(".update-key")
        if not windows_key.is_file() or windows_key.read_text().strip().lower() != public_key:
            raise RuntimeError("The Windows installer must be built with the same update public key")
        os.environ["TUNGO_UPDATE_PUBLIC_KEY"] = public_key
    else:
        os.environ.pop("TUNGO_UPDATE_PUBLIC_KEY", None)
    output = (options.output or ROOT / "releases" / f"v{version[1]}").resolve()
    if not options.build_only:
        gh = require_tool("gh", "GitHub CLI")
        tag = validate_release(version[1])
    output.mkdir(parents=True)
    artifacts = build_release(options, version[1], output)
    if not options.build_only:
        run(gh, "release", "create", tag, "--repo", REPOSITORY, "--verify-tag", "--latest",
            "--title", f"TunGo {version[1]}", "--generate-notes", *(str(path) for path in artifacts))
    print(f"Release files: {output}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Release stopped: {error}") from None
