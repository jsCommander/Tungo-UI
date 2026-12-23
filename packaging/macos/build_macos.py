#!/usr/bin/env python3
"""Build the universal macOS Godot installer and corresponding sources."""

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
from build_installer import export_installer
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
    """Expose just the setup application in a verified read-only disk image."""
    if destination.exists() or destination.is_symlink():
        raise RuntimeError(f"DMG already exists; choose a fresh output: {destination}")
    if destination.suffix != ".dmg":
        raise RuntimeError("The macOS disk image output must end in .dmg")
    if app.suffix != ".app" or not (app / "Contents/Info.plist").is_file():
        raise RuntimeError(f"Missing macOS application bundle: {app}")
    staging.mkdir()
    shutil.copytree(app, staging / app.name, symlinks=True)
    run(["/usr/bin/hdiutil", "create", "-volname", "TunGo Setup", "-srcfolder", str(staging),
         "-fs", "HFS+", "-format", "UDZO", str(destination)])
    run(["/usr/bin/hdiutil", "verify", str(destination)])


def main(options: argparse.Namespace) -> None:
    if platform.system() != "Darwin":
        raise RuntimeError("Build and notarize the macOS installer on a Mac")
    installer_sign = options.installer_sign
    notary_profile = options.notary_profile
    app_profile = getattr(options, "network_extension_app_profile", None)
    tunnel_profile = getattr(options, "network_extension_tunnel_profile", None)
    network_extension = app_profile is not None or tunnel_profile is not None
    if network_extension and not (app_profile and tunnel_profile):
        raise RuntimeError("Network Extension builds require both provisioning profiles")
    if options.unsigned and (installer_sign or options.sign or notary_profile or network_extension):
        raise RuntimeError("--unsigned is only available for launchd without signing options")
    if not options.unsigned and (not installer_sign or not options.sign or options.sign == "-" or not notary_profile):
        raise RuntimeError("Developer ID Application and Installer identities and a notary profile are required")
    go = require_tool(options.go, "Go")
    godot = require_tool(options.godot, "Godot")
    lipo = require_tool(options.lipo or "lipo", "Universal Mach-O packager")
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
    # Apple Silicon requires ad hoc code signatures even without Developer ID.
    signing_flags = ["--sign", "-"] if options.unsigned else ["--options", "runtime", "--timestamp", "--sign", options.sign]
    for binary in [backend_helper, *app.rglob("*.dylib"), executable if network_extension else helper]:
        run(["/usr/bin/codesign", "--force", *signing_flags, str(binary)])
    if network_extension:
        embed_and_sign(go, lipo, app, work, plist, options.sign, app_profile, tunnel_profile)
        executable = app / "Contents/MacOS" / plist["CFBundleExecutable"]
        notary_zip = work / "notarization.zip"
        run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(app), str(notary_zip)])
        run(["xcrun", "notarytool", "submit", str(notary_zip), "--keychain-profile", notary_profile, "--wait"])
        run(["xcrun", "stapler", "staple", str(app)])
        run(["xcrun", "stapler", "validate", str(app)])
    else:
        run(["/usr/bin/codesign", "--force", "--deep", *signing_flags, str(app)])
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)])
    run([str(executable), "--headless", "--quit-after", "10", "--", "--test-profile"],
        check_engine_logs=True)
    output.mkdir(parents=True)
    image = output / f"TunGo-Setup-{version}-macos-universal.dmg"

    def build_setup() -> None:
        installer = work / "payload.pkg"
        component = work / "component.pkg"
        components = work / "components.plist"
        app_root = work / "application"
        app_root.mkdir()
        shutil.copytree(app, app_root / app.name, symlinks=True)
        run(["pkgbuild", "--analyze", "--root", str(app_root), str(components)])
        with components.open("rb") as stream:
            component_info = plistlib.load(stream)
        for bundle in component_info:
            bundle["BundleIsRelocatable"] = False
        with components.open("wb") as stream:
            plistlib.dump(component_info, stream)
        script_args = []
        if not network_extension:
            scripts = work / "scripts"
            scripts.mkdir()
            post = scripts / "postinstall"
            shutil.copyfile(Path(__file__).with_name("postinstall"), post)
            post.chmod(0o755)
            script_args = ["--scripts", str(scripts)]
        run(["pkgbuild", *script_args, "--root", str(app_root), "--component-plist", str(components),
             "--identifier", plist["CFBundleIdentifier"] + ".installer", "--version", version,
             "--install-location", "/Applications", str(component)])
        if options.unsigned:
            component.rename(installer)
        else:
            run(["productbuild", "--package", str(component), "--sign", installer_sign, str(installer)])
            run(["xcrun", "notarytool", "submit", str(installer), "--keychain-profile", notary_profile, "--wait"])
            run(["xcrun", "stapler", "staple", str(installer)])
            run(["xcrun", "stapler", "validate", str(installer)])
        setup = work / "TunGo Setup.app"
        export_installer(godot, "macOS", installer, setup, network_extension)
        run(["/usr/bin/codesign", "--force", "--deep", *signing_flags, str(setup)])
        run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(setup)])
        with (setup / "Contents/Info.plist").open("rb") as stream:
            setup_executable = setup / "Contents/MacOS" / plistlib.load(stream)["CFBundleExecutable"]
        run([str(setup_executable), "--headless", "--", "--test-profile", "--check-package"],
            check_engine_logs=True)
        create_dmg(setup, image, work / "setup-image")
        if not options.unsigned:
            run(["xcrun", "notarytool", "submit", str(image), "--keychain-profile", notary_profile, "--wait"])
            run(["xcrun", "stapler", "staple", str(image)])
            run(["xcrun", "stapler", "validate", str(image)])
    build_setup()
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
    artifacts = [image, source_path]
    hashes = [f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in artifacts]
    (output / "SHA256SUMS").write_text("".join(hashes))
    print(f"Installer: {image}\nCorresponding source: {source_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=shutil.which("godot") or "godot")
    parser.add_argument("--go", default=shutil.which("go") or "go")
    parser.add_argument("--output", help="Fresh directory for app, package, sources and checksums")
    parser.add_argument("--unsigned", action="store_true", help="Ad hoc launchd build without Developer ID or notarization")
    parser.add_argument("--sign", help="Developer ID Application identity")
    parser.add_argument("--installer-sign", help="Developer ID Installer identity for the embedded package")
    parser.add_argument("--notary-profile", help="notarytool keychain profile")
    parser.add_argument("--network-extension-app-profile", type=Path, help="Developer ID provisioning profile for TunGo")
    parser.add_argument("--network-extension-tunnel-profile", type=Path, help="Developer ID provisioning profile for TunGo's packet tunnel")
    parser.add_argument("--lipo", help="Universal Mach-O packager")
    main(parser.parse_args())
