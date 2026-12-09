"""Generated Godot icon inputs; no engine or real user data are accessed."""

from pathlib import Path
import tempfile
import unittest

from prepare_godot_assets import ASSETS, prepare_godot_assets


class PrepareGodotAssetsTest(unittest.TestCase):
    def test_copies_only_required_icons_without_changing_shared_sources(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for name, relative in ASSETS.items():
                source = root / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_bytes(name.encode())
            (root / "branding/unused.png").write_bytes(b"unused")
            prepare_godot_assets(root)
            output = root / "godot/assets/generated"
            self.assertEqual({path.name for path in output.iterdir()}, set(ASSETS))
            for name, relative in ASSETS.items():
                self.assertEqual((output / name).read_bytes(), name.encode())
                self.assertEqual((root / relative).read_bytes(), name.encode())

    def test_refreshes_changed_icons_without_rewriting_unchanged_inputs_or_imports(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for relative in ASSETS.values():
                source = root / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_bytes(b"first")
            prepare_godot_assets(root)
            output = root / "godot/assets/generated"
            names = list(ASSETS)
            unchanged = output / names[1]
            timestamp = unchanged.stat().st_mtime_ns
            metadata = output / (names[0] + ".import")
            metadata.write_text("Godot import metadata")
            (root / ASSETS[names[0]]).write_bytes(b"updated")
            prepare_godot_assets(root)
            self.assertEqual((output / names[0]).read_bytes(), b"updated")
            self.assertEqual(unchanged.stat().st_mtime_ns, timestamp)
            self.assertEqual(metadata.read_text(), "Godot import metadata")


if __name__ == "__main__":
    unittest.main()
