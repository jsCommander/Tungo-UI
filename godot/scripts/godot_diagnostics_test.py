"""Import and check the TunGo application shell with clean engine logs.

Default (also --all): import and the application's named user stories.
Use --scene tests/navigation_test.tscn to select a directly runnable fixture.
--user-arg=--list-tests lists names; --user-arg='--test=<full name>' selects one.
Every launch uses --test-profile; native stories write only new isolated stores.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime
from pathlib import Path
from time import monotonic
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[1]
SELECTED_SCENES: list[str] = []
SCENE_ARGUMENTS: list[str] = []
ANSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
DIAGNOSTIC = re.compile(
    r"^\s*(?:(?:SCRIPT|USER|SHADER)\s+)?(?:WARNING|ERROR):"
    r"|\[(?:WARN|WARNING|ERROR)\]"
    r"|^\s*(?:Parse|Parser|Compile) Error:"
    r"|^\s*Unicode parsing error\b"
    r"|(?:Leaked instance|Resource still in use):",
    re.IGNORECASE,
)


def diagnostics(output: str) -> list[str]:
    return [line for line in ANSI.sub("", output).splitlines() if DIAGNOSTIC.search(line)]


def launch(command: list[str], timeout: int) -> subprocess.CompletedProcess[str]:
    """Retain complete logs without an inherited backend pipe blocking collection.

    Let TestSuite report engine failures and run its cleanup. Killing Godot as
    soon as an error is printed would bypass native fixture shutdown.
    """
    parent = ROOT / "temp/ui-review"
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryFile(mode="w+", encoding="utf-8", errors="replace", dir=parent) as output, \
            subprocess.Popen(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT) as process:
        try:
            process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
            output.seek(0)
            raise subprocess.TimeoutExpired(command, timeout, output=output.read())
        output.seek(0)
        return subprocess.CompletedProcess(command, process.returncode, output.read())


class GodotDiagnosticsTest(unittest.TestCase):
    def test_normal_launches_have_clean_logs(self) -> None:
        executable = os.environ.get("GODOT_BIN") or shutil.which("godot") or shutil.which("godot4")
        self.assertIsNotNone(executable, "Install Godot or set GODOT_BIN to its executable path")
        output_dir = ROOT / "temp/ui-review/diagnostics" / (datetime.now().strftime("%Y%m%d-%H%M%S-") + uuid4().hex[:8])
        output_dir.mkdir(parents=True)
        (ROOT / "temp/.gdignore").touch()
        print(f"Godot diagnostics logs: {output_dir.relative_to(ROOT)}", flush=True)
        cases = []
        if SELECTED_SCENES:
            stories = SELECTED_SCENES
        else:
            # Finish import before concurrent read-only test processes load resources.
            command = [executable, "--headless", "--path", str(ROOT), "--editor", "--import", "--quit",
                       "--", "--test-profile"]
            started = monotonic()
            imported = launch(command, timeout=150)
            log = output_dir / "import.log"
            log.write_text(imported.stdout, encoding="utf-8")
            self.assertEqual(imported.returncode, 0, f"Import failed; see {log}")
            self.assertEqual(diagnostics(imported.stdout), [], f"Import produced diagnostics; see {log}")
            print(f"  import: {monotonic() - started:.2f}s", flush=True)
            stories = sorted(path.relative_to(ROOT).as_posix() for path in (ROOT / "tests").glob("*_test.tscn"))
            if sys.platform == "win32":
                stories.remove("tests/backend_recovery_test.tscn")
                print("  backend_recovery_test requires POSIX process control", flush=True)
        arguments = list(SCENE_ARGUMENTS)
        if "--list-tests" not in arguments:
            for name, package in (("backend", "./vpn-backend"), ("seed", "./vpn-backend/testdata/seed")):
                flag = f"--fixture-{name}="
                if any(arg.startswith(flag) for arg in arguments):
                    continue
                binary = output_dir / (name + (".exe" if sys.platform == "win32" else ""))
                subprocess.run(["go", "build", "-o", str(binary), package],
                               cwd=ROOT.parent, check=True, timeout=180)
                self.addCleanup(binary.unlink, missing_ok=True)
                arguments.append(flag + str(binary))
        for relative in stories:
            path = ROOT / relative.removeprefix("res://")
            self.assertTrue(path.is_file() and path.suffix == ".tscn", f"Missing scenario: {relative}")
            name = path.parent.name + "-" + path.stem
            summary = (rf"LIST {re.escape(path.stem)}: [1-9]\d* tests" if "--list-tests" in SCENE_ARGUMENTS else
                       rf"PASS {re.escape(path.stem)}: [1-9]\d* tests, 0 failed; [1-9]\d* assertions, 0 failures")
            cases.append((name, ["res://" + path.relative_to(ROOT).as_posix()], arguments, summary))
        def run_case(arguments: list[str], user_arguments: list[str]) -> tuple[subprocess.CompletedProcess[str], float]:
            started = monotonic()
            command = [executable, "--headless", "--path", str(ROOT), *arguments, "--", "--test-profile", *user_arguments]
            return launch(command, timeout=60), monotonic() - started

        # Fixtures use process-local state or fresh stores, never user profiles.
        with ThreadPoolExecutor(max_workers=4) as workers:
            pending = {workers.submit(run_case, arguments, user_arguments): (name, summary)
                       for name, arguments, user_arguments, summary in cases}
            for future in as_completed(pending):
                name, summary = pending[future]
                with self.subTest(launch=name):
                    try:
                        result, elapsed = future.result()
                    except subprocess.TimeoutExpired as error:
                        captured = error.stdout or b""
                        output = captured.decode("utf-8", errors="replace") if isinstance(captured, bytes) else captured
                        (output_dir / f"{name}.log").write_text(output + "\nPROCESS TIMEOUT\n", encoding="utf-8")
                        self.fail(f"{name} timed out; see {output_dir / (name + '.log')}")
                    log = output_dir / f"{name}.log"
                    log.write_text(result.stdout, encoding="utf-8")
                    print(f"  {name}: {elapsed:.2f}s", flush=True)
                    self.assertEqual(result.returncode, 0, f"{name} exited with {result.returncode}; see {log}")
                    self.assertEqual(diagnostics(result.stdout), [], f"{name} produced diagnostics; see {log}")
                    self.assertRegex(result.stdout, summary, f"{name} did not finish its checks; see {log}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--scene", action="append", default=[], help="Audit only this Godot scenario (repeatable)")
    selection.add_argument("--all", action="store_true", help="Check all user stories (the default)")
    parser.add_argument("--user-arg", action="append", default=[], help="Extra scene argument; requires --scene (use --user-arg=--flag)")
    options = parser.parse_args()
    if options.user_arg and not options.scene:
        parser.error("--user-arg requires an explicit --scene")
    SELECTED_SCENES = options.scene
    SCENE_ARGUMENTS = options.user_arg
    unittest.main(argv=[__file__])
