"""macOS disk image contracts using hdiutil; no engine or real user profiles."""

import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


from build_macos import create_dmg


class MacOSBuildContractTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory(prefix="tungo macos dmg ")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.app = self.root / "TunGo Setup.app"
        self.macos = self.app / "Contents/MacOS"
        self.macos.mkdir(parents=True)
        (self.app / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": "TunGo",
            "CFBundleIdentifier": "io.github.jscommander.tungo.fixture",
            "CFBundlePackageType": "APPL",
        }))
        for name in ("TunGo", "tungo-backend", "tungo-tunnel"):
            executable = self.macos / name
            executable.write_text("#!/bin/sh\nexit 0\n")
            executable.chmod(0o755)
        resources = self.app / "Contents/Resources"
        resources.mkdir()
        (resources / "TunGo.pck").write_bytes(b"fixture application resources")
        (resources / "current").symlink_to("TunGo.pck")
        self.output = self.root / "TunGo-0.3.6-macos-universal.dmg"
        self.staging = self.root / "staging"

    def run_tool(self, *arguments: str) -> bytes:
        result = subprocess.run(arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        return result.stdout

    @unittest.skipUnless(sys.platform == "darwin", "Requires macOS disk image tooling")
    def test_disk_image_contains_only_the_setup_bundle(self) -> None:
        create_dmg(self.app, self.output, self.staging)
        mount = self.root / "mounted"
        mount.mkdir()
        self.run_tool("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint",
                      str(mount), str(self.output))
        try:
            installed = mount / self.app.name
            self.assertTrue(installed.is_dir())
            self.assertFalse((mount / "Applications").is_symlink())
            self.assertEqual(list(mount.glob("*.app")), [installed])
            for name in ("TunGo", "tungo-backend", "tungo-tunnel"):
                executable = installed / "Contents/MacOS" / name
                self.assertEqual(executable.read_bytes(), (self.macos / name).read_bytes())
                self.assertEqual(executable.stat().st_mode & 0o777, 0o755)
            resources = installed / "Contents/Resources"
            self.assertEqual((resources / "TunGo.pck").read_bytes(), b"fixture application resources")
            self.assertEqual(os.readlink(resources / "current"), "TunGo.pck")
            with self.assertRaises(OSError):
                (mount / "unexpected.txt").write_text("read-only image")
        finally:
            self.run_tool("/usr/bin/hdiutil", "detach", str(mount))

    def test_existing_disk_image_is_not_overwritten(self) -> None:
        self.output.write_bytes(b"existing work")
        with self.assertRaisesRegex(RuntimeError, "DMG already exists"):
            create_dmg(self.app, self.output, self.staging)
        self.assertEqual(self.output.read_bytes(), b"existing work")

    def test_disk_image_symlink_is_not_followed_or_overwritten(self) -> None:
        target = self.root / "missing"
        self.output.symlink_to(target)
        with self.assertRaisesRegex(RuntimeError, "DMG already exists"):
            create_dmg(self.app, self.output, self.staging)
        self.assertTrue(self.output.is_symlink())
        self.assertFalse(target.exists())

    def test_missing_bundle_is_rejected_without_publishing_a_disk_image(self) -> None:
        with self.assertRaisesRegex(RuntimeError, "Missing macOS application bundle"):
            create_dmg(self.root / "missing.app", self.output, self.staging)
        self.assertFalse(self.output.exists())

    def test_disk_image_requires_a_dmg_extension(self) -> None:
        output = self.output.with_suffix(".zip")
        with self.assertRaisesRegex(RuntimeError, "must end in .dmg"):
            create_dmg(self.app, output, self.staging)
        self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
