import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import godot_setup


class LinuxSetupTest(unittest.TestCase):
    def test_payload_and_update_launcher(self):
        with tempfile.TemporaryDirectory() as work:
            bundle = Path(work)
            for name in godot_setup.FILES:
                (bundle / name).write_bytes(b"\x7fELF\x02\x01" + bytes(12) + b"\x3e\x00")
            (bundle / "unrelated").write_text("excluded")
            output = bundle / "setup with spaces.run"

            def worker(_go, target, files, payload):
                self.assertEqual(target, "linux")
                if not files:
                    self.assertEqual(payload.name, "TunGoMaintenance")
                    payload.write_bytes(b"maintenance")
                    return
                self.assertNotIn("unrelated", files)
                self.assertFalse(any(name.endswith(".sh") for name in files))
                for name in (*godot_setup.FILES, "TunGoMaintenance",
                             "tungo-vpn.socket.in", "tungo-vpn@.service.in"):
                    self.assertTrue(files[name].is_file())
                payload.write_bytes(b"worker")

            def export(_godot, target, payload, binary):
                self.assertEqual(target, "Linux")
                self.assertEqual(payload.read_bytes(), b"worker")
                binary.write_text('#!/bin/sh\nprintf "%s" "$1"\n')

            with patch.object(godot_setup, "export_installer", export), patch.object(godot_setup, "build_worker", worker):
                godot_setup.create_godot_setup(bundle, output, "godot")
            result = subprocess.run(["/bin/sh", output, "test argument"], capture_output=True, text=True)
            if os.getuid() == 0:
                self.assertNotEqual(result.returncode, 0)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "test argument")
