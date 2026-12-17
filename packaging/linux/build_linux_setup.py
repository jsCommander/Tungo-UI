#!/usr/bin/env python3
"""Wrap an exported Linux x86-64 bundle in a graphical Qt IFW .run installer."""

from __future__ import annotations

import argparse
from datetime import date
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
from uuid import uuid4
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import require_tool
from build_tray import LIBRARY

UI = Path(__file__).resolve().parents[2] / "godot"
TEMPLATES = Path(__file__).with_name("setup")
COMPONENT = "io.github.jscommander.tungo"
FILES = ("TunGo", "tungo-backend", "tungo-tunnel", LIBRARY,
         "linux_tray.gdextension", "LICENSE", "THIRD-PARTY-NOTICES.txt", "io.github.jscommander.tungo.policy")


def require_linux_x64(path: Path) -> None:
    if path.is_symlink() or not path.is_file():
        raise RuntimeError(f"Missing regular Linux build artifact: {path}")
    with path.open("rb") as stream:
        header = stream.read(20)
    if header[:6] != b"\x7fELF\x02\x01" or header[18:20] != b"\x3e\x00":
        raise RuntimeError(f"Expected a Linux x86-64 ELF binary: {path}")


def write_xml(path: Path, tag: str, values: dict[str, str],
              translations: tuple[str, ...] = (), interfaces: tuple[str, ...] = ()) -> None:
    root = ET.Element(tag)
    for key, value in values.items():
        ET.SubElement(root, key).text = value
    if translations:
        catalogues = ET.SubElement(root, "Translations")
        for translation in translations:
            ET.SubElement(catalogues, "Translation").text = translation
    if interfaces:
        widgets = ET.SubElement(root, "UserInterfaces")
        for interface in interfaces:
            ET.SubElement(widgets, "UserInterface").text = interface
    ET.indent(root)
    ET.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)


def prepare_runtime(base: Path, destination: Path, container: str) -> Path:
    """Collect the installer's shared libraries from a stable, older Linux."""
    runtime = require_tool(container, "Podman or Docker")
    destination.mkdir()
    script = r'''
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update
 apt-get install -y --no-install-recommends patchelf fonts-dejavu-core libxkbcommon-x11-0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-render-util0 libxcb-randr0 libxcb-xkb1 libxcb-sync1 libxcb-xfixes0 libxcb-shape0 libx11-xcb1 libfreetype6 libfontconfig1 libdbus-1-3 libzstd1 zlib1g libbz2-1.0 liblzma5 libstdc++6
cp /input/installerbase /output/installerbase
chmod u+w /output/installerbase
patchelf --force-rpath --set-rpath '$ORIGIN/qt-libs' /output/installerbase
mkdir /output/qt-libs /output/runtime-licenses /output/qt-fonts
cp /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf /output/qt-fonts/
ldd /input/installerbase > /output/dependencies.txt
if grep -q 'not found' /output/dependencies.txt; then cat /output/dependencies.txt; exit 1; fi
awk '/=> \// {print $3}' /output/dependencies.txt | while read -r library; do
    case "$(basename "$library")" in
        libc.so.*|libm.so.*|libpthread.so.*|libdl.so.*|librt.so.*|libutil.so.*|libresolv.so.*) continue ;;
    esac
    cp -L "$library" /output/qt-libs/
done
for directory in /usr/share/doc/*; do
    [ ! -f "$directory/copyright" ] || cp -L "$directory/copyright" "/output/runtime-licenses/$(basename "$directory").copyright"
done
dpkg-query -W -f='${binary:Package} ${Version} source=${source:Package} ${source:Version}\n' > /output/runtime-licenses/packages.txt
printf '%s\n' 'Libraries obtained from Debian 12. Corresponding sources: https://sources.debian.org/ and https://deb.debian.org/debian/pool/; package/source versions are listed in packages.txt.' > /output/runtime-licenses/SOURCES.txt
'''
    subprocess.run([runtime, "run", "--rm", "--platform", "linux/amd64",
                    "-v", str(base.resolve()) + ":/input/installerbase:ro",
                    "-v", str(destination.resolve()) + ":/output:rw",
                    "docker.io/library/debian:12-slim", "/bin/sh", "-c", script], check=True)
    return destination


def create_setup(bundle: Path, output: Path, binarycreator: str, installerbase: str | None = None,
                 runtime_directory: Path | None = None, container: str | None = None) -> Path:
    creator = require_tool(binarycreator, "Qt IFW binarycreator")
    base = Path(installerbase).resolve() if installerbase else Path(creator).parent / "installerbase"
    if runtime_directory is None:
        require_linux_x64(base)
    bundle, output = bundle.resolve(), output.absolute()
    if output.exists():
        raise RuntimeError(f"Setup already exists; choose a fresh output: {output}")
    if output.suffix != ".run":
        raise RuntimeError("The Linux installer output must end in .run")
    for name in FILES:
        path = bundle / name
        if path.is_symlink() or not path.is_file():
            raise RuntimeError(f"Missing regular Linux build artifact: {path}")
    for name in FILES[:4]:
        require_linux_x64(bundle / name)
    version = re.search(r'^config/version="([^"]+)"', (UI / "project.godot").read_text(), re.M)[1]
    if not (bundle / "INSTALL.txt").read_text().startswith(f"TunGo {version} / Linux x86-64"):
        raise RuntimeError("Bundle version does not match project.godot; rebuild the Linux bundle")
    work = UI / "temp" / ("linux-setup-" + uuid4().hex[:8])
    config = work / "config"
    package = work / "packages" / COMPONENT
    data, meta = package / "data", package / "meta"
    for path in (config, data / "installer", meta):
        path.mkdir(parents=True)
    (UI / "temp/.gdignore").touch()
    runtime = runtime_directory.resolve() if runtime_directory else prepare_runtime(
        base, work / "runtime", container or shutil.which("podman") or "docker")
    require_linux_x64(runtime / "installerbase")
    if not all((runtime / directory).is_dir() for directory in ("qt-libs", "qt-fonts", "runtime-licenses")):
        raise RuntimeError("Installer runtime must include qt-libs, qt-fonts and runtime-licenses")
    shutil.copytree(runtime / "qt-libs", data / "qt-libs")
    shutil.copytree(runtime / "runtime-licenses", data / "installer-runtime-licenses")
    shutil.copytree(runtime / "qt-fonts", data / "qt-fonts")
    shutil.copy2(UI / "assets/ui/fonts/RobotoMono-Variable.ttf", data / "qt-fonts")
    fontconfig = (
        '<?xml version="1.0"?>\n<!DOCTYPE fontconfig SYSTEM "fonts.dtd">\n'
        '<fontconfig><dir prefix="relative">qt-fonts</dir>'
        '<cachedir prefix="xdg">tungo-installer-fontconfig</cachedir>'
        '<alias><family>sans-serif</family><prefer><family>DejaVu Sans</family></prefer></alias>'
        '</fontconfig>\n')
    (data / "installer-fonts.conf").write_text(fontconfig)
    for name in FILES:
        shutil.copy2(bundle / name, data / name)
    for name in FILES[:4]:
        (data / name).chmod(0o755)
    shutil.copy2(UI.parent / "branding/frog-chill-dark-1024.png", data / "tungo.png")
    shutil.copy2(data / "tungo.png", config / "tungo.png")
    shutil.copy2(TEMPLATES / "prepare.sh", data / "installer/prepare.sh")
    shutil.copy2(TEMPLATES / "stop.sh", data / "installer/stop.sh")
    shutil.copy2(TEMPLATES / "installscript.qs", meta / "installscript.qs")
    shutil.copy2(TEMPLATES / "installation_logs.ui", meta / "installation_logs.ui")
    shutil.copy2(TEMPLATES / "controller.qs", config / "controller.qs")
    for name in ("style.qss", "wordmark.png", "wordmark@2x.png"):
        shutil.copy2(TEMPLATES / name, config / name)
    for filename, name, executable in (
        ("tungo.desktop", "TunGo", "/opt/TunGo/TunGo"),
        ("tungo-maintenance.desktop", "Удаление TunGo",
         "env FONTCONFIG_FILE=/opt/TunGo/installer-fonts.conf FONTCONFIG_PATH=/opt/TunGo /opt/TunGo/TunGoMaintenance"),
    ):
        (data / "installer" / filename).write_text(
            "[Desktop Entry]\nType=Application\nName=" + name + "\n"
            "Exec=" + executable + "\nIcon=/opt/TunGo/tungo.png\n"
            "Terminal=false\nCategories=Network;\n",
            encoding="utf-8",
        )
    # Keep installed files root-writable only, regardless of the build umask.
    for path in sorted(data.rglob("*")):
        if path.is_file():
            mode = 0o755 if path.stat().st_mode & 0o111 else 0o644
            path.chmod(mode)
    write_xml(config / "config.xml", "Installer", {
        "Name": "TunGo", "Version": version, "Title": "Установка TunGo",
        "Publisher": "TunGo", "ProductUrl": "https://github.com/jsCommander/Tungo-UI",
        "TargetDir": "/opt/TunGo", "AdminTargetDir": "/opt/TunGo",
        "InstallerWindowIcon": "tungo.png", "ControlScript": "controller.qs",
        # IFW forces an empty banner in Classic and Modern styles.
        "WizardStyle": "Aero", "StyleSheet": "style.qss",
        "WizardDefaultWidth": "900", "WizardDefaultHeight": "520",
        "WizardMinimumWidth": "760", "WizardMinimumHeight": "480",
        "PageListPixmap": "wordmark.png",
        "MaintenanceToolName": "TunGoMaintenance", "RemoveTargetDir": "false",
        "AllowRepositoriesForOfflineInstaller": "false", "SupportsModify": "false",
        "DisableAuthorizationFallback": "true",
    }, translations=("ifw_ru", "qt_ru", "tungo_ru"))
    write_xml(meta / "package.xml", "Package", {
        "DisplayName": "TunGo", "Description": (
            "TunGo и всё необходимое для подключения к VPN."),
        "Name": COMPONENT, "Version": version, "ReleaseDate": date.today().isoformat(),
        "Default": "true", "ForcedInstallation": "true", "RequiresAdminRights": "true",
        "Script": "installscript.qs",
    }, interfaces=("installation_logs.ui",))
    output.parent.mkdir(parents=True, exist_ok=True)
    inner = work / "TunGoSetup"
    subprocess.run([creator, "--offline-only", "-r", str(TEMPLATES / "translations.qrc"),
                    "-t", str(runtime / "installerbase"), "-c", str(config / "config.xml"),
                    "-p", str(work / "packages"), str(inner)], check=True)
    mac_bundle = inner.with_suffix(".app") / "Contents"
    if not inner.exists() and mac_bundle.is_dir():
        executable = mac_bundle / "MacOS" / inner.name
        require_linux_x64(executable)
        # Qt IFW writes the same payload to installer.dat on macOS and appends
        # it to the executable on Linux. Its offsets are relative to the payload.
        installer_data = mac_bundle / "Resources" / "installer.dat"
        if not installer_data.is_file() or not installer_data.stat().st_size:
            raise RuntimeError(f"Missing Qt IFW payload: {installer_data}")
        with inner.open("wb") as installer:
            for part in (executable, installer_data):
                with part.open("rb") as source:
                    shutil.copyfileobj(source, installer)
        inner.chmod(0o755)
    require_linux_x64(inner)
    payload = work / "payload.tar.gz"
    with tarfile.open(payload, "w:gz") as archive:
        archive.add(inner, arcname="TunGoSetup")
        archive.add(runtime / "qt-libs", arcname="qt-libs")
        archive.add(data / "qt-fonts", arcname="qt-fonts")
        archive.add(data / "installer-fonts.conf", arcname="fonts.conf")
        for name in ("stop.sh", "prepare.sh", "replace.sh", "save-log.sh"):
            archive.add(TEMPLATES / name, arcname=name)
    header = (TEMPLATES / "bootstrap.sh.in").read_text()
    header = header.replace("@VERSION@", version)
    header = header.replace("@SHA256@", hashlib.sha256(payload.read_bytes()).hexdigest())
    header = header.replace("@ARCHIVE_LINE@", str(len(header.splitlines()) + 1))
    with output.open("wb") as stream:
        stream.write(header.encode())
        with payload.open("rb") as source:
            shutil.copyfileobj(source, stream)
    output.chmod(0o755)
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True, help="Exported build_linux.py output directory")
    parser.add_argument("--output", type=Path, required=True, help="New .run file")
    parser.add_argument("--binarycreator", default=os.environ.get("BINARYCREATOR") or "binarycreator")
    parser.add_argument("--installerbase", help="Linux x86-64 installerbase; required when packaging on another OS")
    parser.add_argument("--runtime", type=Path, help="Reuse a previously collected installer runtime directory")
    parser.add_argument("--container", help="Podman or Docker executable used to collect Debian 12 runtime libraries")
    args = parser.parse_args()
    result = create_setup(args.bundle, args.output, args.binarycreator, args.installerbase, args.runtime,
                          args.container)
    result.with_name(result.name + ".sha256").write_text(
        hashlib.sha256(result.read_bytes()).hexdigest() + "  " + result.name + "\n")
    print(result)
