"""Package only the allowlisted Linux bundle and setup inputs."""
from pathlib import Path
import sys
import shutil
import tarfile
import tempfile
import gzip

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_desktop import UI
from build_installer import export_installer
from build_tray import LIBRARY

COMPONENT = "io.github.jscommander.tungo"
TEMPLATES = Path(__file__).with_name("setup")
FILES = ("TunGo", "tungo-backend", "tungo-tunnel", LIBRARY,
         "linux_tray.gdextension", "LICENSE", "THIRD-PARTY-NOTICES.txt")


def require_linux_x64(path: Path) -> None:
    if path.is_symlink() or not path.is_file():
        raise RuntimeError(f"Missing regular Linux build artifact: {path}")
    with path.open("rb") as stream:
        header = stream.read(20)
    if header[:6] != b"\x7fELF\x02\x01" or header[18:20] != b"\x3e\x00":
        raise RuntimeError(f"Expected a Linux x86-64 ELF binary: {path}")


def create_godot_setup(bundle: Path, output: Path, godot: str) -> None:
    if output.exists() or output.is_symlink():
        raise FileExistsError(output)
    for name in FILES[:4]:
        require_linux_x64(bundle / name)
    with tempfile.TemporaryDirectory(dir=bundle) as work:
        stage = Path(work)
        shutil.copyfile(UI.parent / "branding/frog-chill-192.png", stage / "tungo.png")
        for suffix, title, command in (("", "TunGo", "TunGo"),
                                       (".maintenance", "Uninstall TunGo", "TunGoMaintenance")):
            (stage / f"{COMPONENT}{suffix}.desktop").write_text(
                f"[Desktop Entry]\nType=Application\nName={title}\nExec=/opt/TunGo/{command}\n"
                f"Terminal={'true' if suffix else 'false'}\nIcon=/opt/TunGo/tungo.png\nCategories=Network;\n")
        payload = stage / "payload.tar.gz"
        sources = [*stage.iterdir(), *(bundle / name for name in FILES),
                   *(TEMPLATES / name for name in ("setup.sh", "install.sh", "uninstall.sh",
                                                    "tungo-vpn.socket.in", "tungo-vpn@.service.in"))]
        with tarfile.open(payload, "w:gz") as archive:
            for source in sources:
                if source.is_symlink() or not source.is_file():
                    raise ValueError(f"Invalid installer input: {source.name}")
                archive.add(source, arcname=source.name)
        binary = stage / "TunGoSetup"
        export_installer(godot, "Linux", payload, binary)
        # Existing TunGo versions invoke /bin/sh <update.run>.
        header = b"""#!/bin/sh
set -eu
if [ "$(id -u)" = 0 ]; then
    echo "Run the installer as your regular user." >&2
    exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/tungo.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
tail -c +@OFFSET@ -- "$0" | gzip -dc > "$work/TunGoSetup"
chmod 700 "$work/TunGoSetup"
"$work/TunGoSetup" "$@"
exit $?
"""
        with output.open("xb") as stream:
            stream.write(header.replace(b"@OFFSET@", f"{len(header)+1:08d}".encode()))
            with gzip.GzipFile(fileobj=stream, mode="wb", compresslevel=4) as compressed, binary.open("rb") as src:
                shutil.copyfileobj(src, compressed)
        output.chmod(0o755)
