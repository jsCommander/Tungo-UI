"""Release-signing contracts with disposable keys; no engine or publication."""

import base64
import json
from pathlib import Path
import unittest

from android_signing import signing_environment


class AndroidReleaseSigningTest(unittest.TestCase):
    def test_key_is_private_temporary_and_removed_even_after_failure(self) -> None:
        value = base64.b64encode(json.dumps({"keystore": base64.b64encode(b"fixture-keystore").decode(),
                                           "alias": "fixture", "password": "fixture-password"}).encode()).decode()
        env = {"ANDROID_RELEASE_KEY": value, "ANDROID_DEBUG_KEY": "unused",
               "GODOT_ANDROID_KEYSTORE_DEBUG_PATH": "/stale", "JAVA_HOME": "/fixture"}
        with self.assertRaisesRegex(RuntimeError, "fixture failure"):
            with signing_environment(env) as configured:
                path = Path(configured["GODOT_ANDROID_KEYSTORE_RELEASE_PATH"])
                self.assertEqual(path.read_bytes(), b"fixture-keystore")
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
                self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)
                for name in ("ANDROID_RELEASE_KEY", "ANDROID_DEBUG_KEY", "GODOT_ANDROID_KEYSTORE_DEBUG_PATH"):
                    self.assertNotIn(name, configured)
                raise RuntimeError("fixture failure")
        self.assertFalse(path.exists())

    def test_missing_or_malformed_release_key_never_falls_back_to_test_signing(self) -> None:
        for value in ("", "not-base64", base64.b64encode(b"{}").decode()):
            with self.subTest(value=value), self.assertRaises(RuntimeError):
                with signing_environment({"ANDROID_RELEASE_KEY": value}):
                    self.fail("Invalid signing input was accepted")


if __name__ == "__main__":
    unittest.main()
