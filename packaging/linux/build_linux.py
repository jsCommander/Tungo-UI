#!/usr/bin/env python3
"""Cross-build and package the Linux x86-64 app and privileged tunnel process."""
from __future__ import annotations
import argparse
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import build, require_tool, run_godot
from build_notices import collect
from build_tray import build_tray

ROOT=Path(__file__).resolve().parents[2]
UI=ROOT/"godot"

def linux_template(godot: str) -> Path:
    version_output = subprocess.check_output([godot, "--version", "--", "--test-profile"], text=True).strip()
    match = re.match(r"^(\d+\.\d+(?:\.\d+)?\.[^.]+)", version_output)
    if not match:
        raise RuntimeError(f"Cannot determine Godot template version from: {version_output}")
    engine_directory = Path(godot).resolve().parent
    if any((engine_directory / marker).exists() for marker in ("_sc_", "._sc_")):
        data = engine_directory / "editor_data"
    elif platform.system() == "Darwin":
        data = Path.home() / "Library/Application Support/Godot"
    elif platform.system() == "Windows":
        data = Path(os.environ.get("APPDATA", str(Path.home() / "AppData/Roaming"))) / "Godot"
    else:
        data = Path(os.environ.get("XDG_DATA_HOME", str(Path.home() / ".local/share"))) / "godot"
    template = data / "export_templates" / match[1] / "linux_release.x86_64"
    if not template.is_file():
        raise RuntimeError(
            f"Missing Godot {match[1]} Linux export template: {template}\n"
            "Install the export templates matching this Godot version before building."
        )
    return template


def main(args: argparse.Namespace) -> None:
    version=re.search(r'^config/version="([^"]+)"',(UI/"project.godot").read_text(),re.M)[1]
    output=Path(args.output).resolve() if args.output else ROOT/"releases"/f"linux-{version}"
    if output.exists(): raise RuntimeError(f"Choose a fresh output directory: {output}")
    args.go=require_tool(args.go,"Go")
    args.godot=require_tool(args.godot,"Godot")
    print(f"Linux export template: {linux_template(args.godot)}",flush=True)
    backend,tunnel=build(args.go,"linux")
    tray=build_tray(args.godot,args.zig)
    run_godot([args.godot,"--headless","--path",str(UI),"--editor","--import","--quit","--","--test-profile"],cwd=ROOT)
    output.mkdir(parents=True)
    app=output/"TunGo"
    run_godot([args.godot,"--headless","--path",str(UI),"--export-release","Linux",str(app),"--","--test-profile"],cwd=ROOT)
    for path in (backend,tunnel,tray,tray.parent/"linux_tray.gdextension"):shutil.copy2(path,output/path.name)
    for path in (app,output/"tungo-backend",output/"tungo-tunnel"):path.chmod(0o755)
    shutil.copy2(ROOT/"LICENSE",output/"LICENSE")
    (output/"THIRD-PARTY-NOTICES.txt").write_text(collect(args.go))
    (output/"install.sh").write_text('''#!/bin/sh
set -eu
if [ "$(id -u)" != 0 ]; then
    echo "Run sudo ./install.sh to install only the privileged tunnel process."
    exit 1
fi
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
install -d -m 755 /usr/local/lib/tungo /usr/share/polkit-1/actions
install -o root -g root -m 755 "$HERE/tungo-tunnel" /usr/local/lib/tungo/tungo-tunnel
install -o root -g root -m 644 "$HERE/io.github.jscommander.tungo.policy" /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy
echo "Tunnel process installed. Run ./TunGo as your normal user."
''')
    (output/"install.sh").chmod(0o755)
    (output/"io.github.jscommander.tungo.policy").write_text('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
<policyconfig><action id="io.github.jscommander.tungo.tunnel">
<description>Start the TunGo tunnel process</description><message>Allow TunGo to create a VPN tunnel?</message>
<defaults><allow_any>no</allow_any><allow_inactive>no</allow_inactive><allow_active>auth_admin</allow_active></defaults>
<annotate key="org.freedesktop.policykit.exec.path">/usr/local/lib/tungo/tungo-tunnel</annotate>
</action></policyconfig>
''')
    compatibility=("The tray extension targets glibc 2.31; other binaries retain their own system requirements.\n" if args.zig else
                   "The tray extension uses the build host's libc; compatibility with older Linux systems is not guaranteed.\n")
    (output/"INSTALL.txt").write_text("TunGo "+version+" / Linux x86-64\n\n1. Install iproute2, iptables, polkit and a graphical polkit authentication agent.\n2. Run sudo ./install.sh once to install the root-owned tunnel process.\n3. Run ./TunGo WITHOUT sudo. Import your TunGo configuration and press Connect.\n\nThe UI and controller run as your normal user. Connect requests system authorization.\nClosing the window keeps the VPN running when a system tray is available; use tray > Exit to disconnect and quit.\nThe tray needs libdbus-1 and a StatusNotifierItem host (GNOME may need an extension). Without a tray, closing exits and stops VPN.\nX11/XWayland hides the window from the taskbar; native Wayland minimizes it.\nThe Go controller and tunnel process do not require a C IPC library.\nThis build requires a graphical desktop.\n"+compatibility+"Device-level VPN connectivity/routes/DNS still require testing with your profile.\n")
    archive=output/f"TunGo-{version}-linux-x86_64.tar.gz"
    with tarfile.open(archive,"w:gz") as tar:
        for path in sorted(output.iterdir()):
            if path!=archive:tar.add(path,arcname="TunGo/"+path.name)
    artifacts=[archive]
    if args.binarycreator:
        from build_linux_setup import create_setup
        setup=output/f"TunGo-Setup-{version}-linux-x86_64.run"
        create_setup(output,setup,args.binarycreator,args.installerbase,args.setup_runtime,args.container)
        artifacts.append(setup)
        print(setup)
    (output/"SHA256SUMS").write_text("".join(hashlib.sha256(path.read_bytes()).hexdigest()+"  "+path.name+"\n" for path in artifacts))
    print(archive)

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--go",default=os.environ.get("GO_BIN") or shutil.which("go") or "go")
    p.add_argument("--binarycreator",help="Qt IFW binarycreator: also create a graphical .run installer")
    p.add_argument("--installerbase",help="Linux x86-64 Qt IFW installerbase for cross-packaging")
    p.add_argument("--setup-runtime",type=Path,help="Reuse a Qt IFW runtime collected by build_linux_setup.py")
    p.add_argument("--container",help="Podman or Docker for collecting portable setup libraries")
    p.add_argument("--zig",help="Zig cross-compiler for the Linux tray (glibc 2.31)")
    p.add_argument("--godot",default=shutil.which("godot") or "godot");p.add_argument("--output")
    main(p.parse_args())
