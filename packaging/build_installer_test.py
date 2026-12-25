import hashlib
from pathlib import Path
import tempfile
import unittest

from build_installer import stage_project, UI


class InstallerExportTest(unittest.TestCase):
    def test_isolated_export(self):
        project = (UI / "project.godot").read_bytes()
        with tempfile.TemporaryDirectory() as work:
            fixture = Path(work) / "fixture"
            fixture.write_bytes(b"fixture")
            stage = Path(work) / "stage"
            stage_project(stage, fixture)
            settings = (stage / "project.godot").read_text()
            self.assertIn('run/main_scene="res://installer/ui_setup.tscn"', settings)
            self.assertIn('config/custom_user_dir_name="TunGo/Setup"', settings)
            self.assertNotIn("[autoload]", settings)
            self.assertNotIn("[editor_plugins]", settings)
            self.assertFalse((stage / "app").exists())
            self.assertTrue((stage / "installer/ui_setup.tscn").is_file())
            self.assertTrue((stage / "installer/ui_install_journal.gd").is_file())
            for icon in ("copy", "download"):
                self.assertTrue((stage / f"assets/ui/icons/lucide/{icon}.svg").is_file())
            self.assertTrue((stage / "components/ui/mascot/ui_frog_mascot.tscn").is_file())
            for side in ("L", "R"):
                self.assertTrue((stage / f"assets/ui/mascot/715/leg.{side}.png").is_file())
            self.assertTrue((stage / "assets/ui/mascot/frog_715_moves.tres").is_file())
            for name in ("monitor", "keyboard", "phone", "thought", "coffee", "coffee.tilt", "coffee.bottom", "glasses"):
                self.assertTrue((stage / f"assets/ui/mascot/715/{name}.png").is_file())
            self.assertTrue((stage / "components/ui/mascot/ui_frog_light.gdshader").is_file())
            self.assertTrue((stage / "resources/fonts/roboto_mono_bold.tres").is_file())
            self.assertFalse((stage / "assets/generated/frog-sleep-192.png").exists())
            self.assertTrue((stage / "resources/themes/dark.tres").is_file())
            self.assertEqual((stage / "payload.bin").read_bytes(), fixture.read_bytes())
            self.assertIn(hashlib.sha256(fixture.read_bytes()).hexdigest(), settings)
            presets = (stage / "export_presets.cfg").read_text()
            self.assertNotIn("installer/*", presets)
            self.assertIn('include_filter="payload.bin"', presets)
        self.assertEqual(project, (UI / "project.godot").read_bytes())
