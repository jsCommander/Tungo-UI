import plistlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from build_macos import check_adhoc, create_zip


class MacSetupTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        self.app = root / "TunGo Setup.app"
        self.binary = self.app / "Contents/MacOS/TunGo Setup"
        self.binary.parent.mkdir(parents=True)
        self.binary.write_bytes(b"fixture")
        self.binary.chmod(0o755)
        (self.app / "Contents/Info.plist").write_bytes(
            plistlib.dumps({"CFBundleExecutable": self.binary.name}))
        self.output = root / "TunGo-Setup-0.3.46-macos-universal.zip"

    def test_only_setup_is_in_zip_and_permissions_survive(self):
        (self.app.parent / "unrelated").touch()
        create_zip(self.app, self.output)
        with zipfile.ZipFile(self.output) as z:
            path = "TunGo Setup.app/Contents/MacOS/TunGo Setup"
            self.assertEqual(set(z.namelist()), {path, "TunGo Setup.app/Contents/Info.plist"})
            self.assertEqual(z.getinfo(path).external_attr >> 16 & 0o777, 0o755)
            self.assertEqual(z.read(path), b"fixture")

    def test_existing_archive_is_preserved(self):
        self.output.write_bytes(b"existing")
        with self.assertRaises(FileExistsError):
            create_zip(self.app, self.output)
        self.assertEqual(self.output.read_bytes(), b"existing")

    def test_missing_executable_permission(self):
        self.binary.chmod(0o644)
        with self.assertRaises(ValueError):
            create_zip(self.app, self.output)

    def test_rejects_link_outside_bundle(self):
        (self.app / "link").symlink_to(self.app.parent)
        with self.assertRaises(ValueError):
            create_zip(self.app, self.output)

    def test_rejects_other_formats(self):
        with self.assertRaises(ValueError):
            create_zip(self.app, self.output.with_suffix(".tar"))

    @patch("build_macos.subprocess.check_output")
    @patch("build_macos.subprocess.run")
    def test_empty_adhoc_cms_cannot_hide_a_hash_error(self, run, info):
        info.return_value = "flags: CodeSignatureFlags(ADHOC)\ncms: null\n" * 2
        cms = "".join(f"@{i}: CMS error: missing further values (at position 0)\n" for i in range(2))
        run.return_value = subprocess.CompletedProcess([], 1, cms, "Error: problems reported during verification\n")
        check_adhoc("rcodesign", "llvm-lipo", self.binary)
        run.return_value.stdout += "@1: invalid code page digest\n"
        with self.assertRaises(RuntimeError):
            check_adhoc("rcodesign", "llvm-lipo", self.binary)
