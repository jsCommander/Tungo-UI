"""Android package contracts; no engine, Gradle or real user data are accessed."""

from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from build_android import verify_arm64_libraries, verify_mascot_assets


class AndroidBuildContractTest(unittest.TestCase):
    def test_release_contains_only_active_mascot_art_and_its_imported_textures(self) -> None:
        paths=["pupil.png"]
        paths.extend(f"rough/{name}.png" for name in (
            "sleep","chill","grumpy","chill_left_mask","chill_right_mask","grumpy_left_mask","grumpy_right_mask"))
        paths.extend(f"emotions/{name}.png" for name in ("sleep_z","grumble_a","grumble_b"))
        for extra in ("", "assets/assets/ui/mascot/neutral.png.import",
                      "assets/.godot/imported/happy.png-unused.ctex", "missing_active_texture"):
            with self.subTest(extra=extra), tempfile.TemporaryDirectory() as work:
                archive=Path(work)/"fixture.apk"
                with ZipFile(archive,"w") as package:
                    for index,path in enumerate(paths):
                        texture=f".godot/imported/{Path(path).name}-fixture-{index}.ctex"
                        package.writestr("assets/assets/ui/mascot/"+path+".import",f'path="res://{texture}"\n')
                        if extra!="missing_active_texture" or index!=0:
                            package.writestr("assets/"+texture,b"fixture")
                    tray=".godot/imported/sleep.png-tray.ctex"
                    package.writestr("assets/assets/ui/tray/sleep.png.import",f'path="res://{tray}"\n')
                    package.writestr("assets/"+tray,b"tray")
                    if extra and extra!="missing_active_texture":
                        package.writestr(extra,b"unused")
                if extra:
                    with self.assertRaises(RuntimeError):
                        verify_mascot_assets(archive)
                else:
                    verify_mascot_assets(archive)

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
