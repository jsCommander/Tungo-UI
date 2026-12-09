"""Collect notices for the bundled engine, Go modules and UI assets."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
UI = ROOT / "godot"


def collect(go: str) -> str:
    sections = []
    for path in [UI / "resources/licenses/godot.txt", UI / "resources/licenses/fonts.txt",
                 UI / "resources/licenses/audio.txt"]:
        sections.append(f"\n{path.relative_to(ROOT)}\n{path.read_text()}")
    goroot = Path(subprocess.check_output([go, "env", "GOROOT"], cwd=ROOT, text=True).strip())
    sections.append("\nGo runtime\n" + (goroot / "LICENSE").read_text())
    raw = subprocess.check_output([go, "list", "-m", "-json", "all"], cwd=ROOT, text=True)
    decoder = json.JSONDecoder()
    while raw.strip():
        module, end = decoder.raw_decode(raw.lstrip())
        raw = raw.lstrip()[end:]
        if not module.get("Dir") or module.get("Main"):
            continue
        for path in sorted(Path(module["Dir"]).iterdir()):
            if path.is_file() and path.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")):
                sections.append(f"\n{module['Path']} / {path.name}\n{path.read_text(errors='replace')}")
    return "\n".join(sections)
