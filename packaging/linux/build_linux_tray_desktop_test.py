"""Exercise the packaged GUI through a real Xfce tray, X server and window manager.

LINUX_TRAY_BUNDLE=/absolute/path/to/exported/bundle python3 packaging/linux/build_linux_tray_desktop_test.py
Requires rootless Podman. No host display, session bus or profiles are mounted.
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import unittest
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[2]


class LinuxTrayDesktopTest(unittest.TestCase):
    def test_close_restore_panel_restart_and_explicit_exit(self) -> None:
        bundle_value = os.environ.get("LINUX_TRAY_BUNDLE")
        if not bundle_value:
            self.skipTest("Set LINUX_TRAY_BUNDLE to an exported Linux bundle")
        runtime = shutil.which("podman")
        self.assertIsNotNone(runtime, "Install rootless Podman for the isolated desktop")
        bundle = Path(bundle_value).resolve()
        for name in ("TunGo", "tungo-backend", "tungo-tunnel", "libtungo_tray.linux.x86_64.so", "linux_tray.gdextension"):
            self.assertTrue((bundle / name).is_file(), f"Missing bundle file: {name}")
        evidence = ROOT / "temp/ui-review" / ("tray-desktop-" + uuid4().hex[:8])
        evidence.mkdir(parents=True)
        (ROOT / "temp/.gdignore").touch()
        support = Path(__file__).with_name("tray_desktop")
        image = "localhost/tungo-tray-desktop"
        print(f"Desktop evidence: {evidence}", flush=True)
        with (evidence / "image.log").open("w") as output:
            built = subprocess.run([runtime, "build", "-q", "-t", image,
                                    "-f", str(support / "Containerfile"), str(support)],
                                   stdout=output, stderr=subprocess.STDOUT, timeout=600)
        self.assertEqual(built.returncode, 0, f"Desktop image failed; see {evidence / 'image.log'}")
        result = subprocess.run(
            [runtime, "run", "--rm", "--userns=keep-id:uid=1000,gid=1000", "--user", "1000",
             "-v", str(bundle) + ":/bundle:ro", "-v", str(support) + ":/input:ro",
             "-v", str(evidence) + ":/evidence:rw", image,
             "dbus-run-session", "--", "python3", "/input/runner.py"],
            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120,
        )
        (evidence / "session.log").write_text(result.stdout)
        self.assertEqual(result.returncode, 0, f"{result.stdout}\nEvidence: {evidence}")
        self.assertIn("PASS actual tray desktop journey", result.stdout)
        print(result.stdout, end="", flush=True)


if __name__ == "__main__":
    unittest.main()
