"""Export the installer scene from a private subset of the application project."""
from pathlib import Path
import hashlib
import os
import re
import shutil
import subprocess
import tempfile
import zipfile

from build_desktop import ROOT, UI, run_godot


def build_worker(go: str, target: str, files: dict[str, Path], output: Path, *,
                 extension=False, lipo="lipo") -> None:
    """Compile the exact allowlisted files into a standalone Go executable."""
    temp = ROOT / "temp"
    temp.mkdir(exist_ok=True)
    (temp / ".gdignore").touch()
    with tempfile.TemporaryDirectory(dir=temp) as work:
        stage = Path(work)
        if files:
            with zipfile.ZipFile(stage / "bundle.zip", "w", zipfile.ZIP_DEFLATED) as archive:
                for name, path in sorted(files.items()):
                    if path.is_symlink() or not path.is_file():
                        raise ValueError(f"Invalid installer input: {name}")
                    archive.write(path, name)
        source = stage / "main.go"
        source.write_text('package main\nimport ("os"; "tungo-app/installer")\n'
                          + ('import _ "embed"\n//go:embed bundle.zip\n' if files else '')
                          + 'var bundle []byte\n'
                          + f'func main() {{ os.Exit(installer.Main(bundle, {str(extension).lower()})) }}\n')
        binaries = []
        for arch in (("amd64", "arm64") if target == "darwin" else ("amd64",)):
            binary = stage / arch if target == "darwin" else output.resolve()
            subprocess.run([go, "build", "-trimpath", "-ldflags=-s -w", "-o", str(binary),
                            str(source)], cwd=ROOT, check=True,
                           env=dict(os.environ, GOOS=target, GOARCH=arch, CGO_ENABLED="0"))
            binaries.append(binary)
        if target == "darwin":
            subprocess.run([lipo, "-create", *binaries, "-output", output], check=True)


def stage_project(stage: Path, payload: Path, extension: bool = False) -> None:
    for pattern in ("installer/*", "components/vpn/backend_connection.gd*",
                    "components/ui/ui_kit/controls/ui_kit_progress_bar.*",
                    "components/ui/mascot/ui_frog_*", "globals/constants.gd*", "globals/frog_animation.gd*",
                    "resources/themes/frog_*", "assets/ui/mascot/rough/*.png*",
                    "assets/ui/mascot/pupil.png*", "assets/ui/mascot/emotions/grumble_*.png*",
                    "assets/ui/mascot/emotions/sleep_z.png*",
                    "resources/themes/industrial*",
                    "resources/themes/dark.tres", "resources/fonts/roboto_mono_*.tres",
                    "assets/ui/fonts/RobotoMono-Variable.ttf*",
                    "assets/ui/icons/lucide/square.svg*", "assets/ui/icons/lucide/square-check.svg*",
                    "assets/ui/icons/lucide/copy.svg*", "assets/ui/icons/lucide/download.svg*",
                    "assets/generated/frog-chill-*.png*"):
        for source in UI.glob(pattern):
            if source.is_file():
                target = stage / source.relative_to(UI)
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
    project = (UI / "project.godot").read_text()
    project = re.sub(r"^\[(?:autoload|audio|display|editor_plugins|internationalization)\]\n.*?(?=^\[)",
                     "", project, flags=re.M | re.S)
    project = project.replace('name="TunGo"', 'name="TunGo Setup"').replace("TunGo/UI", "TunGo/Setup")
    project = project.replace("app/app.tscn", "installer/ui_setup.tscn")
    digest = hashlib.sha256(payload.read_bytes()).hexdigest()
    project += f"""
[setup]
sha256="{digest}"
extension={str(extension).lower()}

[display]
window/size/viewport_width=500
window/size/viewport_height=400
window/size/resizable=false
"""
    (stage / "project.godot").write_text(project)
    presets = (UI / "export_presets.cfg").read_text().replace("installer/*,", "")
    presets = re.sub(r'^include_filter=.*$', 'include_filter="payload.bin"', presets, flags=re.M)
    presets = presets.replace('bundle_identifier="io.github.jscommander.tungo"',
                              'bundle_identifier="io.github.jscommander.tungo.setup"')
    (stage / "export_presets.cfg").write_text(presets)
    shutil.copyfile(payload, stage / "payload.bin")


def export_installer(godot: str, target: str, payload: Path, output: Path, extension=False) -> None:
    temp = ROOT / "temp"
    temp.mkdir(exist_ok=True)
    (temp / ".gdignore").touch()
    with tempfile.TemporaryDirectory(dir=temp) as work:
        stage = Path(work)
        stage_project(stage, payload, extension)
        command = [godot, "--headless", "--path", str(stage)]
        run_godot(command + ["--editor", "--import", "--quit", "--", "--test-profile"], cwd=stage)
        run_godot(command + ["--export-release", target, str(output.resolve()), "--", "--test-profile"], cwd=stage)
