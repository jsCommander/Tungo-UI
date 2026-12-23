import os
from pathlib import Path
import subprocess
import tarfile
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

            def export(_godot, target, payload, binary):
                self.assertEqual(target, "Linux")
                with tarfile.open(payload) as package:
                    members = package.getnames()
                    self.assertNotIn("unrelated", members)
                    for name in (*godot_setup.FILES, "install.sh", "uninstall.sh",
                                 "setup.sh", "tungo-vpn.socket.in", "tungo-vpn@.service.in"):
                        self.assertIn(name, members)
                binary.write_text('#!/bin/sh\nprintf "%s" "$1"\n')

            with patch.object(godot_setup, "export_installer", export):
                godot_setup.create_godot_setup(bundle, output, "godot")
            result = subprocess.run(["/bin/sh", output, "test argument"], capture_output=True, text=True)
            if os.getuid() == 0:
                self.assertNotEqual(result.returncode, 0)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "test argument")
