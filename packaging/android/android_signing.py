"""Environment-only release signing, adapted from Panda's Android builder."""
from __future__ import annotations

import base64
import binascii
from contextlib import contextmanager
import json
from pathlib import Path
import re
import subprocess
import tempfile
from typing import Iterator


@contextmanager
def signing_environment(env: dict[str, str]) -> Iterator[dict[str, str]]:
    value = env.get("ANDROID_RELEASE_KEY", "")
    if not value:
        raise RuntimeError("Set ANDROID_RELEASE_KEY to the encoded release signing bundle.")
    try:
        payload = json.loads(base64.b64decode(value, validate=True))
        if not isinstance(payload, dict):
            raise ValueError("Expected a signing bundle")
        for field in ("keystore", "alias", "password"):
            if not isinstance(payload.get(field), str) or not payload[field] or "\x00" in payload[field]:
                raise ValueError("Incomplete signing bundle")
        keystore = base64.b64decode(payload["keystore"], validate=True)
        if not keystore:
            raise ValueError("Empty keystore")
    except (ValueError, TypeError, binascii.Error):
        raise RuntimeError("ANDROID_RELEASE_KEY must be a Base64 JSON bundle containing keystore (Base64), alias and password.") from None
    with tempfile.TemporaryDirectory(prefix="tungo-release-signing-") as temporary:
        path = Path(temporary) / "release.jks"
        with path.open("xb") as stream:
            path.chmod(0o600)
            stream.write(keystore)
        configured = dict(env)
        configured.pop("ANDROID_RELEASE_KEY", None)
        configured.pop("ANDROID_DEBUG_KEY", None)
        for mode in ("DEBUG", "RELEASE"):
            for field in ("PATH", "USER", "PASSWORD"):
                configured.pop(f"GODOT_ANDROID_KEYSTORE_{mode}_{field}", None)
        configured["GODOT_ANDROID_KEYSTORE_RELEASE_PATH"] = str(path)
        configured["GODOT_ANDROID_KEYSTORE_RELEASE_USER"] = payload["alias"]
        configured["GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD"] = payload["password"]
        yield configured


def signing_certificate(env: dict[str, str]) -> str:
    prefix = "GODOT_ANDROID_KEYSTORE_RELEASE"
    command = [str(Path(env["JAVA_HOME"]) / "bin/keytool"), "-J-Duser.language=en", "-J-Duser.country=US",
               "-list", "-v", "-keystore", env[prefix + "_PATH"], "-alias", env[prefix + "_USER"],
               "-storepass:env", prefix + "_PASSWORD"]
    result = subprocess.run(command, env=env, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError("Cannot read the configured Android release signing certificate.")
    if "Entry type: PrivateKeyEntry" not in result.stdout:
        raise RuntimeError("The release signing alias must identify a PrivateKeyEntry.")
    if re.search(r"^Owner:.*\bCN=Android Debug(?:,|$)", result.stdout, re.M):
        raise RuntimeError("The standard Android Debug certificate cannot be used for publication.")
    fingerprint = re.search(r"SHA256:\s*([A-Fa-f0-9:]+)", result.stdout)
    if not fingerprint:
        raise RuntimeError("keytool did not return the release certificate SHA-256 fingerprint.")
    return fingerprint[1].replace(":", "").upper()
