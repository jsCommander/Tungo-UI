"""Published setup file contracts; fake Qt tooling, no root or real profiles."""

import hashlib
import io
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from xml.etree import ElementTree as ET
from zipfile import ZipFile


LINUX = Path(__file__).resolve().parent
ELF = b"\x7fELF\x02\x01" + bytes(12) + b"\x3e\x00" + bytes(44)
CREATOR = r'''
import os
from pathlib import Path
import sys
from xml.etree import ElementTree as ET
from zipfile import ZipFile
if os.environ.get("FAIL_CREATOR"):
    raise SystemExit(4)
args = sys.argv[1:]
output = Path(args[-1])
output.write_bytes(Path(args[args.index("-t") + 1]).read_bytes())
packages = Path(args[args.index("-p") + 1])
config = Path(args[args.index("-c") + 1])
with ZipFile(output, "a") as archive:
    archive.write(config, "config.xml")
    for path in config.parent.iterdir():
        if path.is_file() and path != config:
            archive.write(path, "config/" + path.name)
    resource = Path(args[args.index("-r") + 1])
    for section in ET.parse(resource).getroot().findall("qresource"):
        for item in section.findall("file"):
            archive.write(resource.parent / item.text,
                          "resources" + section.attrib["prefix"] + "/" + item.attrib["alias"])
    for path in packages.rglob("*"):
        if path.is_file():
            archive.write(path, path.relative_to(packages).as_posix())
'''


class LinuxSetupContractTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.ui = self.root / "godot"
        self.ui.mkdir()
        self.scripts = self.root / "packaging/linux"
        self.scripts.mkdir(parents=True)
        shutil.copy2(LINUX / "build_linux_setup.py", self.scripts / "build_linux_setup.py")
        shutil.copy2(LINUX / "build_tray.py", self.scripts / "build_tray.py")
        for name in ("build_desktop.py", "prepare_godot_assets.py"):
            shutil.copy2(LINUX.parent / name, self.scripts.parent / name)
        shutil.copytree(LINUX / "setup", self.scripts / "setup")
        (self.ui / "project.godot").write_text('config/version="0.3.6"\n')
        icon = self.root / "branding/frog-chill-dark-1024.png"
        icon.parent.mkdir(parents=True, exist_ok=True)
        icon.write_bytes(b"fixture icon")
        fonts = self.ui / "assets/ui/fonts"
        fonts.mkdir(parents=True)
        (fonts / "RobotoMono-Variable.ttf").write_bytes(b"fixture application font")
        journal_icons = self.ui / "assets/ui/journal"
        journal_icons.mkdir()
        for name in ("copy.png", "save.png"):
            (journal_icons / name).write_bytes(b"fixture journal icon")
        self.bundle = self.root / "bundle"
        self.bundle.mkdir()
        for name in ("TunGo", "tungo-backend", "tungo-tunnel", "libtungo_tray.linux.x86_64.so"):
            (self.bundle / name).write_bytes(ELF)
        for name in ("linux_tray.gdextension", "LICENSE", "THIRD-PARTY-NOTICES.txt", "io.github.jscommander.tungo.policy"):
            (self.bundle / name).write_text("fixture " + name)
        (self.bundle / "INSTALL.txt").write_text("TunGo 0.3.6 / Linux x86-64\n")
        self.runtime = self.root / "runtime"
        (self.runtime / "qt-libs").mkdir(parents=True)
        (self.runtime / "qt-libs/libfixture.so").write_bytes(b"fixture library")
        (self.runtime / "runtime-licenses").mkdir()
        (self.runtime / "runtime-licenses/SOURCES.txt").write_text("fixture source notice")
        (self.runtime / "qt-fonts").mkdir()
        (self.runtime / "qt-fonts/DejaVuSans.ttf").write_bytes(b"fixture font")
        (self.runtime / "installerbase").write_bytes(ELF)
        self.creator = self.root / "binarycreator"
        self.creator.write_text(f"#!{sys.executable}\n" + CREATOR)
        self.creator.chmod(0o755)
        self.output = self.root / "release/TunGo-Setup.run"
        self.environment = dict(os.environ)
        self.environment.pop("FAIL_CREATOR", None)
        self.environment.pop("DISPLAY", None)
        self.environment.pop("WAYLAND_DISPLAY", None)
        self.environment["XDG_STATE_HOME"] = str(self.root / "state")

    def build(self, *arguments: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(self.scripts / "build_linux_setup.py"), "--bundle", str(self.bundle),
             "--output", str(self.output), "--binarycreator", str(self.creator),
              "--installerbase", str(self.runtime / "installerbase"), "--runtime", str(self.runtime),
              *arguments],
            env=self.environment, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15,
        )

    def test_setup_packaging_needs_no_go_or_vpn_core_checkout(self) -> None:
        self.environment["GO_BIN"] = "/nonexistent/go"
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertFalse((self.root / "src").exists())

    @unittest.skipUnless(sys.platform.startswith("linux"), "Uses the Linux mktemp implementation")
    def test_saving_the_journal_creates_private_copies_without_overwriting(self) -> None:
        journal = self.root / "installer.log"
        journal.write_bytes(b"fixture installation journal\n")
        destination = self.root / "journal copies"
        destination.mkdir()
        names = []
        for _ in range(2):
            name = subprocess.check_output(
                ["/bin/sh", self.scripts / "setup/setup.sh", "save-log",
                 str(os.getuid()), str(os.getgid()), journal, destination], text=True,
            ).strip()
            names.append(name)
            copy = destination / name
            self.assertEqual(copy.read_bytes(), journal.read_bytes())
            self.assertEqual(copy.stat().st_mode & 0o777, 0o600)
        self.assertNotEqual(*names)

    def test_setup_contains_application_privileged_component_runtime_and_desktop_entries(self) -> None:
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.output.stat().st_mode & 0o777, 0o755)
        content = self.output.read_bytes()
        first_line = int(re.search(rb"tail -n \+(\d+)", content)[1])
        payload = content.split(b"\n", first_line - 1)[-1]
        with tarfile.open(fileobj=io.BytesIO(payload), mode="r:gz") as archive:
            self.assertNotIn("tungo-setup-helper", archive.getnames())
            self.assertNotIn("payload.json", archive.getnames())
            self.assertEqual([name for name in archive.getnames() if name.endswith(".sh")], ["setup.sh"])
            setup = archive.extractfile("setup.sh").read()
            self.assertEqual(archive.extractfile("qt-libs/libfixture.so").read(), b"fixture library")
            self.assertEqual(archive.extractfile("qt-fonts/RobotoMono-Variable.ttf").read(),
                             b"fixture application font")
            with ZipFile(io.BytesIO(archive.extractfile("TunGoSetup").read())) as installer:
                root = "io.github.jscommander.tungo/"
                config = ET.fromstring(installer.read("config.xml"))
                self.assertEqual(config.findtext("TargetDir"), "/opt/TunGo")
                self.assertEqual(config.findtext("RemoveTargetDir"), "true")
                self.assertEqual(config.findtext("StyleSheet"), "style.qss")
                self.assertEqual(config.findtext("WizardStyle"), "Aero")
                self.assertIsNone(config.find("Watermark"))
                self.assertEqual(config.findtext("PageListPixmap"), "wordmark.png")
                self.assertEqual([item.text for item in config.findall("Translations/Translation")],
                                 ["ifw_ru", "qt_ru", "tungo_ru"])
                self.assertGreater(len(installer.read("resources/translations/tungo_ru.qm")), 0)
                self.assertIn("resources/tungo-installer/icons/copy.png", installer.namelist())
                self.assertIn("resources/tungo-installer/icons/copy-confirmed.png", installer.namelist())
                self.assertIn("resources/tungo-installer/icons/save.png", installer.namelist())
                metadata = ET.fromstring(installer.read(root + "meta/package.xml"))
                self.assertEqual(metadata.findtext("RequiresAdminRights"), "true")
                for name in ("TunGo", "tungo-backend", "tungo-tunnel", "libtungo_tray.linux.x86_64.so"):
                    self.assertEqual(installer.read(root + "data/" + name), ELF)
                self.assertIn(b"SocketUser=@UID@", installer.read(root + "data/installer/tungo-vpn.socket.in"))
                self.assertIn(b"StandardInput=socket", installer.read(root + "data/installer/tungo-vpn@.service.in"))
                self.assertEqual(installer.read(root + "data/installer/setup.sh"), setup)
                self.assertIn("fixture linux_tray.gdextension",
                              installer.read(root + "data/linux_tray.gdextension").decode())
                desktop = installer.read(root + "data/installer/tungo.desktop").decode()
                self.assertIn("Exec=/opt/TunGo/TunGo\n", desktop)
                self.assertNotIn("sudo", desktop)
                self.assertIn(root + "data/installer-runtime-licenses/SOURCES.txt", installer.namelist())
        self.assertEqual(self.output.with_name(self.output.name + ".sha256").read_text(),
                         hashlib.sha256(content).hexdigest() + "  " + self.output.name + "\n")

    def test_missing_bundle_artifact_fails_before_creating_an_installer(self) -> None:
        (self.bundle / "tungo-tunnel").unlink()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing regular Linux build artifact", result.stdout)
        self.assertFalse(self.output.exists())

    def test_missing_tray_library_cannot_produce_a_trayless_setup(self) -> None:
        (self.bundle / "libtungo_tray.linux.x86_64.so").unlink()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing regular Linux build artifact", result.stdout)
        self.assertFalse(self.output.exists())

    def test_missing_translation_does_not_publish_an_english_only_installer(self) -> None:
        (self.scripts / "setup/tungo_ru.qm").unlink()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())

    def test_wrong_platform_template_is_not_mislabeled_as_a_linux_setup(self) -> None:
        (self.runtime / "installerbase").write_bytes(b"MZWindows")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Linux x86-64 ELF", result.stdout)
        self.assertFalse(self.output.exists())

    def test_symbolic_link_is_not_accepted_as_the_privileged_tunnel_process(self) -> None:
        tunnel = self.bundle / "tungo-tunnel"
        tunnel.unlink()
        tunnel.symlink_to(self.bundle / "tungo-backend")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing regular Linux build artifact", result.stdout)

    def test_bundle_version_must_match_the_installers_displayed_version(self) -> None:
        (self.bundle / "INSTALL.txt").write_text("TunGo 0.1.0 / Linux x86-64")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Bundle version does not match", result.stdout)

    def test_existing_installer_is_not_overwritten(self) -> None:
        self.output.parent.mkdir()
        self.output.write_text("existing work")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(), "existing work")

    def test_qt_packaging_failure_does_not_publish_a_successful_setup(self) -> None:
        self.environment["FAIL_CREATOR"] = "1"
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())

    @unittest.skipIf(os.geteuid() == 0, "This contract exercises an unprivileged user")
    def test_system_preparation_refuses_to_mutate_the_system_without_authorization(self) -> None:
        result = subprocess.run(
            ["/bin/sh", str(self.scripts / "setup/setup.sh"), "prepare-system"],
            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=5,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Administrator rights are required", result.stdout)

    def test_damaged_payload_is_rejected_before_launch_and_temporary_files_are_removed(self) -> None:
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stdout)
        content = bytearray(self.output.read_bytes())
        content[-10] ^= 1
        self.output.write_bytes(content)
        temporary = self.root / "extraction"
        temporary.mkdir()
        result = subprocess.run(
            ["/bin/sh", str(self.output), "--help"], env=dict(self.environment, TMPDIR=str(temporary)),
            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("checksum did NOT match", result.stdout)
        self.assertEqual(list(temporary.iterdir()), [])
        log, = (self.root / "state/TunGo/installer").glob("install.*.log")
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        self.assertIn("checksum did NOT match", log.read_text())


if __name__ == "__main__":
    unittest.main()
