"""External log/command contracts. These tests never launch Godot or the app."""

import subprocess
import sys
import unittest

from godot_diagnostics_test import diagnostics, launch


class DiagnosticsContractTest(unittest.TestCase):
    def test_reports_engine_errors_warnings_and_leaks_but_not_normal_output(self) -> None:
        clean = "Godot Engine\nPASS story: 1 tests, 0 failed; 2 assertions, 0 failures\n"
        self.assertEqual(diagnostics(clean), [])
        messages = ["WARNING: unused resource", "SCRIPT ERROR: invalid input",
                    "SHADER ERROR: invalid shader", "Parse Error: invalid script",
                    "[ERROR] backend failure", "Leaked instance: Object",
                    "Resource still in use: res://fixture"]
        self.assertEqual(diagnostics(clean + "\n".join(messages)), messages)
        self.assertEqual(diagnostics("\x1b[31mERROR: colored diagnostic\x1b[0m"),
                         ["ERROR: colored diagnostic"])

    def test_command_returns_complete_output_and_the_real_exit_status(self) -> None:
        result = launch([sys.executable, "-c",
                         "import sys; print('строка', flush=True); "
                         "print('diagnostic', file=sys.stderr, flush=True); sys.exit(3)"], timeout=5)
        self.assertEqual(result.returncode, 3)
        self.assertEqual(result.stdout.splitlines(), ["строка", "diagnostic"])

    def test_command_timeout_returns_captured_output_instead_of_waiting_forever(self) -> None:
        with self.assertRaises(subprocess.TimeoutExpired) as captured:
            launch([sys.executable, "-c", "import time; print('started', flush=True); time.sleep(10)"], timeout=1)
        self.assertIn("started", captured.exception.output)


if __name__ == "__main__":
    unittest.main()
