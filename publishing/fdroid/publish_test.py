"""Publishing contracts with disposable data; no real keys or remote writes."""
from __future__ import annotations

from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import publish as publisher

PACKAGE = "io.github.jscommander.tungo"
PANDA = "io.github.jscommander.panda"
PRESET = '''[preset.0]
name="Other"
[preset.0.options]
version/code=5
[preset.1]
name="Android"
[preset.1.options]
version/code=400
version/name="0.3.0"
'''


class FdroidPublishingTest(unittest.TestCase):
    def test_cached_catalog_accepts_transport_rewrite_but_rejects_another_origin(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            source = root / "sources/jsCommander/fdroid-repo.git"
            source.mkdir(parents=True)
            def git(*args: str, cwd: Path = source) -> None:
                subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True)
            git("init", "-b", "main")
            (source / ".nojekyll").touch()
            git("add", ".nojekyll")
            git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                "-c", "commit.gpgsign=false", "commit", "-m", "Fixture catalog")
            cache = root / "temp/fdroid/catalog-cache/jsCommander/fdroid-repo.git"
            cache.mkdir(parents=True)
            git("init", "--bare", cwd=cache)
            git("remote", "add", "origin", "git@github.com:jsCommander/fdroid-repo.git", cwd=cache)
            config = {"repository": "jsCommander/fdroid-repo", "branch": "main"}
            # A local fixture replaces the GitHub transport; no remote access or
            # machine-wide Git settings are needed for the real checkout path.
            env = {"GIT_CONFIG_COUNT": "1",
                   "GIT_CONFIG_KEY_0": f"url.{(root / 'sources').as_uri()}/.insteadOf",
                   "GIT_CONFIG_VALUE_0": "git@github.com:"}
            with patch.dict(os.environ, env), redirect_stdout(io.StringIO()):
                site = root / "public"
                publisher.prepare_public_checkout(site, root, config, {"default_branch": "main"})
                self.assertTrue((site / ".nojekyll").is_file())
                git("remote", "set-url", "origin", "git@github.com:other/catalog.git", cwd=cache)
                rejected = root / "rejected"
                with self.assertRaisesRegex(RuntimeError, "not the expected bare repository"):
                    publisher.prepare_public_checkout(rejected, root, config, {"default_branch": "main"})
                self.assertFalse(rejected.exists())

    def test_patch_version_and_monotonic_android_code(self) -> None:
        self.assertEqual(publisher.next_version("0.3.0"), "0.3.1")
        self.assertEqual(publisher.next_version("0.3.9"), "0.3.10")
        with self.assertRaises(ValueError):
            publisher.next_version("v0.3.0")
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "export_presets.cfg"
            path.write_text(PRESET)
            self.assertEqual(publisher.bump_android_preset(path, 500), (501, "0.3.1"))
            self.assertIn("version/code=5\n", path.read_text())
            self.assertIn("version/code=501\n", path.read_text())

    def test_release_reservation_synchronizes_displayed_and_packaged_version(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            godot = root / "godot"
            godot.mkdir()
            (godot / "export_presets.cfg").write_text(PRESET)
            (godot / "project.godot").write_text('config/version="0.3.0"\n')
            for name, content in (("godot/globals/constants.gd", 'const VERSION: String = "0.3.0"\n'),
                                  ("godot/addons/tungo/plugin.cfg", 'version="0.3.0"\n'),
                                  ("vpn-backend/controllers/application.go", 'Version: "0.3.0",\n')):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content)
            with redirect_stdout(io.StringIO()):
                version = publisher.reserve_android_version(root, PACKAGE, {})
            self.assertEqual(version, (401, "0.3.1"))
            for name in ("godot/export_presets.cfg", "godot/project.godot", "godot/globals/constants.gd",
                         "godot/addons/tungo/plugin.cfg", "vpn-backend/controllers/application.go"):
                self.assertIn("0.3.1", (root / name).read_text())

    def test_catalog_config_contains_only_environment_references(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            config = {"url": "https://example.org/repo", "repo_name": "Fixture", "repo_description": "Fixture"}
            publisher.write_fdroid_configuration(root, config, "/fixture/sdk")
            stored = json.loads((root / "config.yml").read_text())
            for field, variable in (("keystore", "FDROID_KEYSTORE"), ("repo_keyalias", "FDROID_KEY_ALIAS"),
                                    ("keystorepass", "FDROID_KEYSTORE_PASSWORD"), ("keypass", "FDROID_KEY_PASSWORD")):
                self.assertEqual(stored[field], {"env": variable})
            self.assertEqual((root / "config.yml").stat().st_mode & 0o777, 0o600)

    def test_retention_removes_only_this_apps_older_catalog_apks(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for name in (f"{PACKAGE}_400.apk", f"{PACKAGE}_401.apk", f"{PANDA}_28.apk"):
                (root / name).write_bytes(b"fixture")
            publisher.prune_old_app_versions(root, PACKAGE, 1)
            self.assertEqual({path.name for path in root.iterdir()}, {f"{PACKAGE}_401.apk", f"{PANDA}_28.apk"})

    def test_catalog_key_and_other_apps_must_remain_unchanged(self) -> None:
        previous = {"packages": {PANDA: [{"versionCode": 28, "hash": "panda"}]}}
        current = {"packages": {PANDA: [{"versionCode": 28, "hash": "panda"}], PACKAGE: [{"versionCode": 401, "hash": "tungo"}]}}
        publisher.verify_catalog_continuity(previous, current, "CERT", "CERT", PACKAGE)
        with self.assertRaisesRegex(RuntimeError, "Catalog signing key changed"):
            publisher.verify_catalog_continuity(previous, current, "CERT", "OTHER", PACKAGE)
        current["packages"][PANDA][0]["hash"] = "changed"
        with self.assertRaisesRegex(RuntimeError, "Another app's versions changed"):
            publisher.verify_catalog_continuity(previous, current, "CERT", "CERT", PACKAGE)

    def test_app_icon_changes_without_rebranding_the_shared_catalog(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "repo/icons").mkdir(parents=True)
            (root / "repo/icons/repo-icon.png").write_bytes(b"shared")
            frog = root / "frog.png"
            frog.write_bytes(b"frog")
            publisher.copy_catalog_icons(frog, root, PACKAGE)
            self.assertEqual((root / "repo-icon.png").read_bytes(), b"shared")
            self.assertEqual((root / "metadata" / PACKAGE / "en-US/images/icon.png").read_bytes(), b"frog")

    def test_publisher_builds_release_with_the_existing_builder(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            (root / "godot").mkdir()
            (root / "godot/project.godot").write_text('config/version="0.3.1"\n')
            with patch.object(publisher, "run_command_to_log") as run:
                apk = publisher.build_android_apk(root, root / "output", {"GO_BIN": "/fixture/go"})
            command = run.call_args.args[0]
            self.assertEqual(command[:4], [sys.executable, str(root / "packaging/android/build_android.py"), "--go", "/fixture/go"])
            self.assertIn("--release", command)
            self.assertIn(str(apk.parent), command)
            self.assertEqual(apk.name, "TunGo-0.3.1-android-arm64.apk")

    def test_only_the_public_checkout_is_committed_and_pushed_without_force(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            site = Path(work)
            config = {"repo_name": "Fixture", "branch": "main"}
            with patch.object(publisher, "run_command") as run:
                publisher.commit_and_push_catalog(site, config, publisher.AndroidVersion(401, "0.3.1"))
            for call in run.call_args_list:
                self.assertEqual(call.args[1], site)
                self.assertNotIn("--force", call.args[0])
            self.assertEqual(run.call_args.args[0], ["git", "push", "origin", "HEAD:main"])
            self.assertIn("TunGo 0.3.1", run.call_args_list[1].args[0])


if __name__ == "__main__":
    unittest.main()
