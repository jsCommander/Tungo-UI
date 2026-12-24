#!/usr/bin/env python3
"""Build the standalone Linux x86-64 TunGo installer."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import ROOT, UI, build, godot_templates, require_tool, run_godot
from build_notices import collect
from build_tray import build_tray
from godot_setup import create_godot_setup


def build_bundle(args: argparse.Namespace, output: Path) -> None:
    backend, tunnel = build(args.go, "linux")
    tray = build_tray(args.godot, args.zig)
    command = [args.godot, "--headless", "--path", str(UI)]
    run_godot(command + ["--editor", "--import", "--quit", "--", "--test-profile"], cwd=ROOT)
    app = output / "TunGo"
    run_godot(command + ["--export-release", "Linux", str(app), "--", "--test-profile"], cwd=ROOT)
    for path in (backend, tunnel, tray, tray.parent / "linux_tray.gdextension", ROOT / "LICENSE"):
        shutil.copy2(path, output / path.name)
    (output / "THIRD-PARTY-NOTICES.txt").write_text(collect(args.go))


def main(args: argparse.Namespace) -> None:
    version = re.search(r'^config/version="([\d.]+)"', (UI / "project.godot").read_text(), re.M)[1]
    output = args.output.resolve() if args.output else ROOT / "releases" / f"linux-{version}"
    if output.exists():
        raise RuntimeError(f"Choose a fresh output directory: {output}")
    args.go = require_tool(args.go, "Go")
    args.godot = require_tool(args.godot, "Godot")
    template = godot_templates(args.godot) / "linux_release.x86_64"
    if not template.is_file():
        raise RuntimeError(f"Missing Godot {template.parent.name} Linux export template: {template}")
    temp = ROOT / "temp"
    temp.mkdir(exist_ok=True)
    (temp / ".gdignore").touch()
    with tempfile.TemporaryDirectory(dir=temp) as work:
        bundle = Path(work)
        build_bundle(args, bundle)
        setup = bundle / f"TunGo-Setup-{version}-linux-x86_64.run"
        create_godot_setup(bundle, setup, args.godot, args.go)
        digest = hashlib.sha256(setup.read_bytes()).hexdigest()
        output.mkdir(parents=True)
        shutil.move(setup, output / setup.name)
        (output / "SHA256SUMS").write_text(f"{digest}  {setup.name}\n")
        print(output / setup.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--go", default=os.environ.get("GO_BIN") or "go")
    parser.add_argument("--zig", help="Zig cross-compiler for the Linux tray (glibc 2.31)")
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--output", type=Path)
    main(parser.parse_args())
