#!/usr/bin/env python3
"""Build a universal macOS TunGo app, a DMG or ZIP, and matching sources."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
from uuid import uuid4

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import build, require_tool
from network_extension import embed_and_sign

ROOT = Path(__file__).resolve().parents[2]
UI = ROOT / "godot"


def run(arguments: list[str], *, env: dict[str, str] | None = None, cwd: Path = ROOT, check_engine_logs: bool = False) -> str:
    result = subprocess.run(arguments, cwd=cwd, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, check=False)
    print(result.stdout, end="", flush=True)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {arguments[0]}")
    if check_engine_logs and re.search(r"(?im)^\s*(?:SCRIPT )?(?:ERROR|WARNING):|Leaked instance|Resource still in use", result.stdout):
        raise RuntimeError("Godot produced diagnostics; inspect the build log")
    return result.stdout


def create_dmg(app: Path, destination: Path, staging: Path) -> None:
    """Package a bundle with an Applications shortcut in a verified read-only image."""
    if destination.exists() or destination.is_symlink():
        raise RuntimeError(f"DMG already exists; choose a fresh output: {destination}")
    if destination.suffix != ".dmg":
        raise RuntimeError("The macOS disk image output must end in .dmg")
    if app.suffix != ".app" or not (app / "Contents/Info.plist").is_file():
        raise RuntimeError(f"Missing macOS application bundle: {app}")
    staging.mkdir()
    shutil.copytree(app, staging / app.name, symlinks=True)
    (staging / "Applications").symlink_to("/Applications", target_is_directory=True)
    run(["/usr/bin/hdiutil", "create", "-volname", "TunGo", "-srcfolder", str(staging),
         "-fs", "HFS+", "-format", "UDZO", str(destination)])
    run(["/usr/bin/hdiutil", "verify", str(destination)])


def main(options: argparse.Namespace) -> None:
    host = platform.system()
    if host not in ("Darwin", "Linux"):
        raise RuntimeError("Build the macOS bundle on macOS or Linux")
    native = host == "Darwin"
    installer_sign = getattr(options, "installer_sign", None)
    notary_profile = getattr(options, "notary_profile", None)
    app_profile = getattr(options, "network_extension_app_profile", None)
    tunnel_profile = getattr(options, "network_extension_tunnel_profile", None)
    network_extension = app_profile is not None or tunnel_profile is not None
    if network_extension and not (native and app_profile and tunnel_profile and options.sign
                                  and options.sign != "-" and notary_profile):
        raise RuntimeError("Network Extension builds require macOS, Developer ID Application, both provisioning profiles, and a notary profile")
    if installer_sign and (not native or not options.sign or not notary_profile):
        raise RuntimeError("The update package requires macOS, Developer ID Application and Installer identities, and a notary profile")
    package_format = options.format or ("dmg" if native else "zip")
    if not native and package_format == "dmg":
        raise RuntimeError("DMG packaging requires macOS; use --format zip on Linux")
    if not native and options.sign:
        raise RuntimeError("--sign selects a macOS Keychain identity; configure rcodesign for Linux signing")
    go = require_tool(options.go, "Go")
    godot = require_tool(options.godot, "Godot")
    lipo = require_tool(options.lipo or ("lipo" if native else "llvm-lipo"), "Universal Mach-O packager")
    if not native:
        rcodesign = require_tool(options.rcodesign, "rcodesign")
        zip_tool = require_tool("zip", "ZIP packager")
        unzip = require_tool("unzip", "ZIP verifier")
    version = re.search(r'^config/version="([^"]+)"', (UI / "project.godot").read_text(), re.M)[1]
    output = Path(options.output).resolve() if options.output else ROOT / "releases" / f"macos-{version}"
    if output.exists():
        raise RuntimeError(f"Output already exists; choose a fresh --output directory: {output}")
    work = UI / "temp" / f"macos-build-{uuid4().hex[:10]}"
    work.mkdir(parents=True)
    (UI / "temp/.gdignore").touch()
    app = work / "TunGo.app"
    backend, tunnel = build(go, "macos", lipo=lipo)
    run([godot, "--headless", "--path", str(UI), "--editor", "--import", "--quit", "--", "--test-profile"], check_engine_logs=True)
    run([godot, "--headless", "--path", str(UI), "--export-release", "macOS", str(app), "--", "--test-profile"], check_engine_logs=True)
    helper = app / "Contents/MacOS/tungo-tunnel"
    if not network_extension:
        shutil.copy2(tunnel, helper)
        helper.chmod(0o755)
    backend_helper=app/"Contents/MacOS/tungo-backend"
    shutil.copy2(backend,backend_helper)
    backend_helper.chmod(0o755)
    resources = app / "Contents/Resources"
    shutil.copy2(ROOT / "LICENSE", resources / "LICENSE")
    notices = resources / "ThirdPartyNotices.txt"
    run([godot, "--headless", "--path", str(UI), "--script", "res://scripts/build/write_notices.gd", "--", "--test-profile", str(notices)], check_engine_logs=True)
    module_output = subprocess.check_output([go, "list", "-deps", "-json", "./vpn-backend", "./vpn-backend/tunnel-process"], cwd=ROOT, text=True)
    decoder = json.JSONDecoder()
    modules: dict[str, Path] = {}
    while module_output.strip():
        entry, position = decoder.raw_decode(module_output.lstrip())
        module_output = module_output.lstrip()[position:]
        module = entry.get("Module", {})
        if module.get("Dir") and not module.get("Main"):
            modules[module["Path"]] = Path(module["Dir"])
    with notices.open("a") as stream:
        stream.write("\n" + (UI / "resources/licenses/fonts.txt").read_text())
        stream.write("\n" + (UI / "resources/licenses/audio.txt").read_text())
        stream.write("\n" + (UI / "resources/licenses/godot.txt").read_text())
        goroot = Path(subprocess.check_output([go, "env", "GOROOT"], text=True).strip())
        stream.write("\nGo runtime\n" + (goroot / "LICENSE").read_text())
        for name, directory in sorted(modules.items()):
            for license_file in sorted(directory.iterdir()):
                if license_file.is_file() and license_file.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")):
                    stream.write(f"\n{name} / {license_file.name}\n{license_file.read_text(errors='replace')}\n")
    plist_path = app / "Contents/Info.plist"
    with plist_path.open("rb") as stream:
        plist = plistlib.load(stream)
    plist["LSMinimumSystemVersion"] = "13.0"
    plist["NSHighResolutionCapable"] = True
    plist["NSHumanReadableCopyright"] = "AGPL-3.0-only; source: https://github.com/jsCommander/Tungo-UI"
    with plist_path.open("wb") as stream:
        plistlib.dump(plist, stream)
    executable = app / "Contents/MacOS" / plist["CFBundleExecutable"]
    if native:
        identity = options.sign or "-"
        signing_flags = ["--options", "runtime", "--timestamp"] if installer_sign or network_extension else []
        binaries = [backend_helper, *app.rglob("*.dylib")]
        binaries.append(executable if network_extension else helper)
        for binary in binaries:
            run(["/usr/bin/codesign", "--force", *signing_flags, "--sign", identity, str(binary)])
        if network_extension:
            embed_and_sign(go, lipo, app, work, plist, identity, app_profile, tunnel_profile)
            executable = app / "Contents/MacOS" / plist["CFBundleExecutable"]
        else:
            run(["/usr/bin/codesign", "--force", "--deep", *signing_flags, "--sign", identity, str(app)])
        run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)])
        run([str(executable), "--headless", "--quit-after", "10", "--", "--test-profile"],
            check_engine_logs=True)
        if network_extension:
            notary_zip = work / "notarization.zip"
            run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(app), str(notary_zip)])
            run(["xcrun", "notarytool", "submit", str(notary_zip), "--keychain-profile", notary_profile, "--wait"])
            run(["xcrun", "stapler", "staple", str(app)])
            run(["xcrun", "stapler", "validate", str(app)])
    else:
        run([rcodesign, "sign", str(app)])
        for binary in (executable, helper, backend_helper):
            run([lipo, str(binary), "-verify_arch", "arm64", "x86_64"])
            # Ad-hoc signatures have code directories but no CMS signature.
            for index in ("0", "1"):
                run([rcodesign, "extract", "--universal-index", index, "code-directory", str(binary)])
        print("Cross-built on Linux; the macOS launch check requires a Mac.", flush=True)
    output.mkdir(parents=True)
    final_app = output / "TunGo.app"
    shutil.copytree(app, final_app, symlinks=True)
    package_path = output / f"TunGo-{version}-macos-universal.{package_format}"
    if not native:
        run([zip_tool, "-q", "-r", "-y", str(package_path), final_app.name], cwd=output)
        run([unzip, "-tq", str(package_path)])
    elif package_format == "zip":
        run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(final_app), str(package_path)])
        unpacked = work / "unpacked"
        run(["/usr/bin/ditto", "-x", "-k", str(package_path), str(unpacked)])
        run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(unpacked / final_app.name)])
    else:
        create_dmg(final_app, package_path, work / "dmg")
        if network_extension:
            run(["xcrun", "notarytool", "submit", str(package_path), "--keychain-profile", notary_profile, "--wait"])
            run(["xcrun", "stapler", "staple", str(package_path)])
            run(["xcrun", "stapler", "validate", str(package_path)])
    if installer_sign:
        installer = output / f"TunGo-{version}-macos-universal.pkg"
        component = work / "component.pkg"
        components = work / "components.plist"
        app_root = work / "application"
        app_root.mkdir()
        shutil.copytree(final_app, app_root / final_app.name, symlinks=True)
        run(["pkgbuild", "--analyze", "--root", str(app_root), str(components)])
        with components.open("rb") as stream:
            component_info = plistlib.load(stream)
        for bundle in component_info:
            bundle["BundleIsRelocatable"] = False
        with components.open("wb") as stream:
            plistlib.dump(component_info, stream)
        run(["pkgbuild", "--root", str(app_root), "--component-plist", str(components),
             "--identifier", plist["CFBundleIdentifier"] + ".installer", "--version", version,
             "--install-location", "/Applications", str(component)])
        run(["productbuild", "--package", str(component), "--sign", installer_sign, str(installer)])
        run(["xcrun", "notarytool", "submit", str(installer), "--keychain-profile", notary_profile, "--wait"])
        run(["xcrun", "stapler", "staple", str(installer)])
        run(["xcrun", "stapler", "validate", str(installer)])
    source_path = output / f"TunGo-{version}-source.tar.gz"
    core = modules.get("tungo")
    if core is None:
        raise RuntimeError("Cannot include the TunGo library sources in the source archive")
    files = subprocess.check_output(["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=ROOT).decode().split("\0")
    core_files = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"],
                                cwd=core, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if core_files.returncode == 0:
        library_files = [core / relative for relative in core_files.stdout.decode().split("\0") if relative]
    else:
        # A downloaded Go module/source archive need not be a Git checkout.
        library_files = [path for path in core.rglob("*") if path.is_file() and
                         not any(part.startswith(".") for part in path.relative_to(core).parts)]
    go_version = re.search(r"^go (\S+)$", (ROOT / "go.mod").read_text(), re.M)[1]
    workspace = f"go {go_version}\n\nuse ./ui\n\nreplace tungo => ./src\n".encode()
    workspace_info = tarfile.TarInfo(f"TunGo-{version}/go.work")
    workspace_info.size = len(workspace)
    with tarfile.open(source_path, "w:gz") as archive:
        archive.addfile(workspace_info, io.BytesIO(workspace))
        for relative in sorted(set(files)):
            path = ROOT / relative
            if relative and path.is_file():
                archive.add(path, arcname=f"TunGo-{version}/ui/{relative}", recursive=False)
        for path in sorted(set(library_files)):
            if path.is_file():
                archive.add(path, arcname=f"TunGo-{version}/src/{path.relative_to(core)}", recursive=False)
        archive.add(ROOT / "LICENSE", arcname=f"TunGo-{version}/LICENSE", recursive=False)
    hashes = [f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in (package_path, source_path)]
    (output / "SHA256SUMS").write_text("".join(hashes))
    print(f"Ready: {final_app}\nPackage: {package_path}\nCorresponding source: {source_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=shutil.which("godot") or "godot")
    parser.add_argument("--go", default=shutil.which("go") or "go")
    parser.add_argument("--output", help="Fresh directory for app, package, sources and checksums")
    parser.add_argument("--format", choices=("dmg", "zip"), help="Defaults to DMG on Mac or ZIP on Linux")
    parser.add_argument("--sign", help="Optional local signing identity (default: ad-hoc)")
    parser.add_argument("--installer-sign", help="Developer ID Installer identity for the update package")
    parser.add_argument("--notary-profile", help="notarytool keychain profile")
    parser.add_argument("--network-extension-app-profile", type=Path, help="Developer ID provisioning profile for TunGo")
    parser.add_argument("--network-extension-tunnel-profile", type=Path, help="Developer ID provisioning profile for TunGo's packet tunnel")
    parser.add_argument("--lipo", help="Universal Mach-O packager (lipo or llvm-lipo)")
    parser.add_argument("--rcodesign", default="rcodesign", help="macOS bundle signer on Linux")
    main(parser.parse_args())
