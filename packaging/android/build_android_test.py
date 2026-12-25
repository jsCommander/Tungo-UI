"""Android package contracts; no engine, Gradle or real user data are accessed."""

from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from build_android import verify_arm64_libraries


class AndroidBuildContractTest(unittest.TestCase):
    def test_accepts_complete_arm64_apk_and_aar(self) -> None:
        for directory, extension in (("lib", "apk"), ("jni", "aar")):
            with self.subTest(extension=extension), tempfile.TemporaryDirectory() as work:
                archive = Path(work) / f"package.{extension}"
                with ZipFile(archive, "w") as package:
                    package.writestr(f"{directory}/arm64-v8a/libtungo_service.so", b"fixture")
                    package.writestr("assets/fixture.txt", b"fixture")
                verify_arm64_libraries(archive, directory, {"libtungo_service.so"})

    def test_rejects_an_extra_architecture_in_apk_or_aar(self) -> None:
        for directory in ("lib", "jni"):
            with self.subTest(directory=directory), tempfile.TemporaryDirectory() as work:
                archive = Path(work) / "package.zip"
                with ZipFile(archive, "w") as package:
                    for abi in ("arm64-v8a", "x86_64"):
                        package.writestr(f"{directory}/{abi}/libtungo_service.so", b"fixture")
                with self.assertRaisesRegex(RuntimeError, "Expected only ARM64.*x86_64"):
                    verify_arm64_libraries(archive, directory, {"libtungo_service.so"})

    def test_rejects_missing_required_arm64_libraries(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            archive = Path(work) / "package.apk"
            with ZipFile(archive, "w") as package:
                package.writestr("lib/arm64-v8a/libgodot_android.so", b"fixture")
            with self.assertRaisesRegex(RuntimeError, "Missing required ARM64.*libtungo_service.so"):
                verify_arm64_libraries(archive, "lib", {"libgodot_android.so", "libtungo_service.so"})

    def test_rejects_a_package_without_native_libraries(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            archive = Path(work) / "package.apk"
            with ZipFile(archive, "w") as package:
                package.writestr("classes.dex", b"fixture")
            with self.assertRaisesRegex(RuntimeError, "Expected only ARM64"):
                verify_arm64_libraries(archive, "lib", {"libtungo_service.so"})


if __name__ == "__main__":
    unittest.main()
