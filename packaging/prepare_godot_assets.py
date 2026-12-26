#!/usr/bin/env python3
"""Prepare Godot icon inputs from shared artwork and platform-specific sources."""

from pathlib import Path
import shutil


ROOT = Path(__file__).resolve().parents[1]
ASSETS = {
    "frog-chill-dark-1024.png": "branding/frog-chill-dark-1024.png",
    "frog-chill-transparent-1024.png": "branding/frog-chill-transparent-1024.png",
    "android-launcher-background.png": "platforms/android/launcher/background.png",
    "android-launcher-foreground.png": "platforms/android/resources/drawable-nodpi/frog_launcher_chill_foreground.png",
}


def prepare_godot_assets(root: Path = ROOT) -> None:
    output = root / "godot/assets/generated"
    output.mkdir(parents=True, exist_ok=True)
    for name, relative in ASSETS.items():
        source = root / relative
        destination = output / name
        if not destination.exists() or destination.read_bytes() != source.read_bytes():
            shutil.copy2(source, destination)


if __name__ == "__main__":
    prepare_godot_assets()
