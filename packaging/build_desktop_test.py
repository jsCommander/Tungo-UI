"""Desktop build CLI contracts with disposable tools; no Godot or user data."""

import hashlib
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

from prepare_godot_assets import ASSETS


PACKAGING = Path(__file__).resolve().parent
LINUX_X64 = platform.system() == "Linux" and platform.machine() in ("x86_64", "AMD64")
FAKE_TOOL = r'''
import json
import os
from pathlib import Path
import sys

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
if tool == "godot":
    if "--test-profile" not in args:
        raise SystemExit("Godot launch requires --test-profile")
    if "--version" in args:
        print("4.7.2.stable.fixture")
    elif "--dump-extension-api" in args:
        sizes = [{"name": name, "size": size} for name, size in
                 (("Variant", 24), ("String", 8), ("StringName", 8), ("PackedByteArray", 16))]
        Path("extension_api.json").write_text(json.dumps({
            "builtin_class_sizes": [{"build_configuration": "float_64", "sizes": sizes}]}))
        Path("gdextension_interface.h").write_text("fixture public Godot header")
    elif "--import" in args:
        print("Imported fixture")
        if os.environ.get("DIAGNOSTIC_STAGE") == "import":
            print("WARNING: import fixture")
    elif "--export-release" in args:
        app = Path(args[args.index("--export-release") + 2])
        app.write_text("exported application")
        library = app.parent / "native/libfixture.so"
        library.parent.mkdir()
        library.write_text("exported native library")
        if os.environ.get("DIAGNOSTIC_STAGE") == "export":
            print("SCRIPT ERROR: export fixture")
elif tool in ("cc", "zig"):
    Path(args[args.index("-o") + 1]).write_text("compiled tray")
elif tool == "go":
    if args[:2] == ["env", "GOROOT"]:
        print(Path(sys.argv[0]).parent)
    elif args[:2] == ["list", "-m"]:
        print("{}")
    elif args[0] == "build":
        Path(args[args.index("-o") + 1]).write_text(os.environ["GOOS"] + "/" + os.environ["GOARCH"])
'''


class DesktopBuildContractTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "repo"
        self.ui = self.repo / "godot"
        self.ui.mkdir(parents=True)
        self.scripts = self.repo / "packaging"
        (self.scripts / "linux").mkdir(parents=True)
        for name in ("build_desktop.py", "linux/build_linux.py", "linux/build_tray.py",
                     "build_notices.py", "prepare_godot_assets.py"):
            shutil.copy2(PACKAGING / name, self.scripts / name)
        for name, relative in ASSETS.items():
            source = self.repo / relative
            source.parent.mkdir(parents=True, exist_ok=True)
            source.write_bytes(b"fixture " + name.encode())
        descriptor = self.repo / "platforms/linux/tray/linux_tray.gdextension"
        descriptor.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(PACKAGING.parent / "platforms/linux/tray/linux_tray.gdextension", descriptor)
        self.tools = self.root / "tools"
        self.tools.mkdir()
        for name in ("godot", "go", "cc", "zig"):
            tool = self.tools / name
            tool.write_text(f"#!{sys.executable}\n" + FAKE_TOOL)
            tool.chmod(0o755)
        (self.tools / "_sc_").touch()
        self.template = self.tools / "editor_data/export_templates/4.7.2.stable/linux_release.x86_64"
        self.template.parent.mkdir(parents=True)
        self.template.write_text("fixture Linux template")
        (self.tools / "LICENSE").write_text("Go runtime fixture license")
        (self.ui / "project.godot").write_text('config/version="0.3.6"\n')
        for relative in ("LICENSE", "godot/resources/licenses/godot.txt",
                         "godot/resources/licenses/fonts.txt", "godot/resources/licenses/audio.txt"):
            path = self.repo / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("fixture license")
        self.environment = dict(os.environ)
        self.environment.pop("DIAGNOSTIC_STAGE", None)
        self.environment["CC"] = str(self.tools / "cc")
        self.output = self.repo / "releases/fixture"

    def run_build(self, script: str, *arguments: str) -> subprocess.CompletedProcess[str]:
        engine = ["--godot", str(self.tools / "godot")] if script == "build_linux.py" else []
        if script == "build_linux.py" and not LINUX_X64:
            engine.extend(["--zig", str(self.tools / "zig")])
        return subprocess.run(
            [sys.executable, str(self.scripts / ("linux" if script == "build_linux.py" else "") / script),
             "--go", str(self.tools / "go"), *engine, *arguments],
            cwd=self.repo, env=self.environment, text=True, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, timeout=15,
        )

    @unittest.skipUnless(LINUX_X64, "Native Linux x86-64 build")
    def test_desktop_defaults_to_the_host_without_a_c_compiler(self) -> None:
        result = self.run_build("build_desktop.py")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertFalse((self.ui / "native").exists())
        self.assertEqual((self.ui / "temp/bin/linux/tungo-backend").read_text(), "linux/amd64")

    def test_cross_builds_linux_and_windows_go_artifacts(self) -> None:
        for target, suffix in (("linux", ""), ("windows", ".exe")):
            with self.subTest(target=target):
                result = self.run_build("build_desktop.py", "--target", target)
                self.assertEqual(result.returncode, 0, result.stdout)
                for name in ("backend", "tunnel"):
                    self.assertEqual((self.ui / f"temp/bin/{target}/tungo-{name}{suffix}").read_text(),
                                     target + "/amd64")
                for name, relative in ASSETS.items():
                    self.assertEqual((self.ui / "assets/generated" / name).read_bytes(),
                                     (self.repo / relative).read_bytes())

    def test_reports_missing_tools_before_creating_build_artifacts(self) -> None:
        for option, name in (("--go", "Go"), ("--godot", "Godot")):
            with self.subTest(tool=name):
                result = self.run_build("build_linux.py", option, str(self.root / "missing"))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(name + " executable not found", result.stdout)
                self.assertFalse((self.ui / "temp").exists())

    def test_tool_paths_can_be_relative_to_the_invocation_directory(self) -> None:
        result = self.run_build(
            "build_desktop.py", "--target", "linux", "--go", "../tools/go",
        )
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual((self.ui / "temp/bin/linux/tungo-tunnel").read_text(), "linux/amd64")

    def test_tool_symlinks_keep_the_command_name_used_by_dispatchers(self) -> None:
        go = self.tools / "go"
        implementation = self.tools / "tool-dispatcher"
        go.rename(implementation)
        go.symlink_to(implementation)
        result = self.run_build("build_desktop.py", "--target", "linux")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual((self.ui / "temp/bin/linux/tungo-backend").read_text(), "linux/amd64")

    def test_linux_package_includes_nested_libraries_executables_and_matching_checksum(self) -> None:
        result = self.run_build("build_linux.py", "--output", str(self.output))
        self.assertEqual(result.returncode, 0, result.stdout)
        archive = self.output / "TunGo-0.3.6-linux-x86_64.tar.gz"
        self.assertEqual((self.output / "SHA256SUMS").read_text(),
                         hashlib.sha256(archive.read_bytes()).hexdigest() + "  " + archive.name + "\n")
        with tarfile.open(archive) as package:
            self.assertEqual(package.extractfile("TunGo/native/libfixture.so").read(), b"exported native library")
            for name in ("TunGo", "tungo-backend", "tungo-tunnel", "install.sh"):
                self.assertEqual(package.getmember("TunGo/" + name).mode & 0o777, 0o755)
            for name in ("LICENSE", "THIRD-PARTY-NOTICES.txt", "INSTALL.txt",
                         "io.github.jscommander.tungo.policy"):
                self.assertIn("TunGo/" + name, package.getnames())
        self.assertIn("do not require a C IPC library", (self.output / "INSTALL.txt").read_text())

    @unittest.skipUnless(LINUX_X64, "Native Linux x86-64 build")
    def test_native_package_does_not_claim_compatibility_with_older_libc(self) -> None:
        result = self.run_build("build_linux.py", "--output", str(self.output))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("compatibility with older Linux systems is not guaranteed",
                       (self.output / "INSTALL.txt").read_text())

    def test_linux_tray_can_be_cross_compiled_without_a_vpn_native_bridge(self) -> None:
        result = self.run_build("build_linux.py", "--output", str(self.output),
                                "--zig", str(self.tools / "zig"))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual((self.output / "libtungo_tray.linux.x86_64.so").read_text(),
                         "compiled tray")
        self.assertIn('linux.x86_64 = "libtungo_tray.linux.x86_64.so"',
                      (self.output / "linux_tray.gdextension").read_text())
        self.assertIn("tray extension targets glibc 2.31", (self.output / "INSTALL.txt").read_text())

    def test_missing_matching_template_stops_before_compilation(self) -> None:
        self.template.unlink()
        result = self.run_build("build_linux.py", "--output", str(self.output))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing Godot 4.7.2.stable Linux export template", result.stdout)
        self.assertFalse((self.ui / "temp").exists())
        self.assertFalse(self.output.exists())

    def test_godot_diagnostics_prevent_packaging_even_with_zero_exit_status(self) -> None:
        for stage in ("import", "export"):
            with self.subTest(stage=stage):
                self.environment["DIAGNOSTIC_STAGE"] = stage
                output = self.output / stage
                result = self.run_build("build_linux.py", "--output", str(output))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Godot failed or produced diagnostics", result.stdout)
                self.assertEqual(list(output.glob("*.tar.gz")), [])

    def test_existing_output_directory_is_not_overwritten(self) -> None:
        self.output.mkdir(parents=True)
        evidence = self.output / "keep.txt"
        evidence.write_text("existing work")
        result = self.run_build("build_linux.py", "--output", str(self.output))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Choose a fresh output directory", result.stdout)
        self.assertEqual(evidence.read_text(), "existing work")


if __name__ == "__main__":
    unittest.main()
