import argparse
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import publish


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.output = Path(work.name)
        self.options = argparse.Namespace(
            go="go", godot="godot", zig=None, lipo=None, macos_sign=None,
            macos_app_profile=None, macos_tunnel_profile=None, macos_notary_profile=None,
            windows_installer=self.output / "input/TunGo-Setup-1.2.3-windows-x86_64.exe")
        self.options.windows_installer.parent.mkdir()
        self.options.windows_installer.write_bytes(b"exe")

    @staticmethod
    def fake_build(*args):
        target = Path(args[args.index("--output") + 1])
        target.mkdir()
        name = {"linux": "TunGo-Setup-1.2.3-linux-x86_64.run",
                "macos": "TunGo-Setup-1.2.3-macos-universal.zip",
                "android": "TunGo-1.2.3-android-arm64.apk"}[target.name]
        (target / name).write_bytes(b"fixture")
        (target / "SHA256SUMS").touch()
        (target / "source.tar.gz").touch()

    def test_release_requires_matching_notes_for_its_tag(self):
        with patch.object(publish, "ROOT", self.output):
            notes = self.output / "publishing/github_releases/notes/v1.2.3.md"
            notes.parent.mkdir(parents=True)
            notes.write_text("## Что нового\n- Первый пункт\n\n## What's new\n- First item\n")
            self.assertEqual(publish.release_notes("v1.2.3"), notes)
            with self.assertRaises(RuntimeError):
                publish.release_notes("v1.2.4")
            for extra in ("- Extra item", "Developer details"):
                notes.write_text("## Что нового\n- Пункт\n## What's new\n" + extra + "\n- Item")
                with self.assertRaises(RuntimeError):
                    publish.release_notes("v1.2.3")

    def test_only_four_installers_are_uploaded(self):
        with patch.object(publish, "run", self.fake_build):
            artifacts = publish.build_release(self.options, "1.2.3", self.output)
        self.assertEqual(len(artifacts), 4)
        self.assertEqual({p.suffix for p in artifacts}, {".run", ".exe", ".apk", ".zip"})
        self.assertTrue(all(p.parent == self.output and p.is_file() for p in artifacts))
        self.assertEqual(len((self.output / "build/SHA256SUMS").read_text().splitlines()), 4)

    def test_incomplete_release_is_rejected(self):
        self.options.windows_installer.write_bytes(b"")
        with patch.object(publish, "run", self.fake_build), self.assertRaises(RuntimeError):
            publish.build_release(self.options, "1.2.3", self.output)

    def test_unverified_wintun_is_rejected_before_build(self):
        self.options.wintun_archive = self.options.windows_installer
        self.options.windows_installer = None
        with patch.object(publish, "run") as run, self.assertRaisesRegex(RuntimeError, "wintun"):
            publish.build_release(self.options, "1.2.3", self.output)
        run.assert_not_called()
