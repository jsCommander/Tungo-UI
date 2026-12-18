#!/usr/bin/env python3
"""Build the ARM64 Android VPN service AAR and optional Godot APK."""
from __future__ import annotations
import argparse
from contextlib import nullcontext
import os
import hashlib
import re
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from build_notices import collect
from build_desktop import backend_link_flags, godot_templates, require_tool
from android_signing import signing_certificate, signing_environment
from prepare_godot_assets import prepare_godot_assets

ROOT=Path(__file__).resolve().parents[2]
UI=ROOT/"godot"
ANDROID=ROOT/"platforms/android"

def load_android_environment() -> tuple[dict[str, str], Path]:
    host = platform.system()
    default_sdk = Path.home() / ("Library/Android/sdk" if host == "Darwin" else "Android/Sdk")
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or default_sdk)
    java = Path(os.environ.get("JAVA_HOME") or default_java_home(host))
    env=dict(os.environ,JAVA_HOME=str(java),ANDROID_HOME=str(sdk),ANDROID_SDK_ROOT=str(sdk),
             PATH=str(java/"bin")+os.pathsep+os.environ.get("PATH",""))
    return env,sdk/"build-tools/36.1.0/aapt"


def default_java_home(host: str) -> Path:
    if host == "Darwin":
        result = subprocess.run(["/usr/libexec/java_home", "-v", "17"], text=True, capture_output=True)
        if result.returncode == 0:
            return Path(result.stdout.strip())
        if brew := shutil.which("brew"):
            result = subprocess.run([brew, "--prefix", "openjdk@17"], text=True, capture_output=True)
            if result.returncode == 0:
                return Path(result.stdout.strip()) / "libexec/openjdk.jdk/Contents/Home"
    javac = shutil.which("javac")
    return Path(javac).resolve().parent.parent if javac else Path("/usr/lib/jvm/default-java")


def ndk_compiler(sdk: Path, host: str) -> Path:
    ndk_host = {"Darwin": "darwin-x86_64", "Linux": "linux-x86_64"}.get(host)
    if ndk_host is None:
        raise RuntimeError("Android builds require a macOS or Linux host")
    return sdk / "ndk/29.0.14206865/toolchains/llvm/prebuilt" / ndk_host / "bin/aarch64-linux-android26-clang"

def release_apk_path(root: Path=UI) -> Path:
    version=re.search(r'^config/version="([^"]+)"',(root/"project.godot").read_text(),re.M)[1]
    return root.parent/"releases"/f"android-{version}-arm64"/f"TunGo-{version}-android-arm64.apk"

def main(args: argparse.Namespace) -> None:
    if args.output and Path(args.output).resolve().exists():
        raise RuntimeError(f"Choose a fresh APK output directory: {Path(args.output).resolve()}")
    host = platform.system()
    args.godot = require_tool(args.godot, "Godot")
    args.go = require_tool(args.go, "Go")
    sdk=Path(args.sdk).resolve()
    compiler = require_tool(str(ndk_compiler(sdk, host)), "Android NDK 29 compiler")
    java = Path(args.java).expanduser().resolve()
    require_tool(str(java / "bin/javac"), "JDK")
    default_templates = godot_templates(args.godot)
    version = default_templates.name
    templates = Path(args.templates).expanduser().resolve() if args.templates else default_templates
    source_template = templates / "android_source.zip"
    if not source_template.is_file():
        raise RuntimeError(f"Missing Godot Android source template: {source_template}")
    prepare_godot_assets(ROOT)
    target = ANDROID / "build/native-arm64/arm64-v8a"
    target.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, GOOS="android", GOARCH="arm64", CGO_ENABLED="1", CC=compiler,
               CGO_LDFLAGS="-Wl,-z,max-page-size=16384")
    flags = backend_link_flags(args.update_channel == "github")
    subprocess.run([args.go, "build", "-trimpath", "-buildmode=c-shared", f"-ldflags={flags}",
                    "-o", str(target / "libtungo_service.so"), "./platforms/android"],
                   cwd=ROOT, env=env, check=True)
    (target / "libtungo_service.h").unlink(missing_ok=True)
    template=UI/"temp/android/build"
    if not (template/"gradlew").exists():
        template.mkdir(parents=True,exist_ok=True)
        with zipfile.ZipFile(source_template) as archive:
            archive.extractall(template)
    (template.parent/".build_version").write_text(version+"\n")
    (template/".gdignore").touch()
    (template/"gradlew").chmod(0o755)
    config=template/"config.gradle"
    config.write_text(config.read_text().replace("androidGradlePlugin: '8.6.1'","androidGradlePlugin: '8.10.1'"))
    aar=template/"libs/release/godot-lib.template_release.aar"
    assets=ANDROID/"build/assets"
    assets.mkdir(parents=True,exist_ok=True)
    (assets/"THIRD-PARTY-NOTICES.txt").write_text(collect(args.go))
    shutil.copy2(ROOT/"LICENSE",assets/"TUNGO-LICENSE.txt")
    env=dict(os.environ,JAVA_HOME=str(java),ANDROID_HOME=str(sdk),ANDROID_SDK_ROOT=str(sdk),
             TUNGO_ANDROID_UPDATE_CHANNEL=args.update_channel)
    args.java, args.sdk = str(java), str(sdk)
    subprocess.run(["sh",str(template/"gradlew"),"-p",str(ANDROID),"assembleRelease","--no-daemon",f"-PgodotAar={aar}"],env=env,check=True)
    output=UI/"addons/tungo"
    output.mkdir(exist_ok=True,parents=True)
    platform_aar=ANDROID/"build/outputs/aar/tungo-platform-release.aar"
    verify_arm64_libraries(platform_aar,"jni",{"libtungo_service.so"})
    shutil.copy2(platform_aar,output/"tungo.aar")
    print(output/"tungo.aar")
    if args.output:
        export_apk(args, env)

def verify_arm64_libraries(archive: Path, directory: str, libraries: set[str]) -> None:
    with zipfile.ZipFile(archive) as package:
        native={name for name in package.namelist() if name.startswith(directory+"/") and name.endswith(".so")}
    abis={name.split("/")[1] for name in native}
    if abis!={"arm64-v8a"}:
        raise RuntimeError(f"Expected only ARM64 native libraries in {archive}; found ABIs: {sorted(abis)}")
    missing={f"{directory}/arm64-v8a/{name}" for name in libraries}-native
    if missing:
        raise RuntimeError(f"Missing required ARM64 libraries in {archive}: {sorted(missing)}")

def verify_mascot_assets(archive: Path) -> None:
    directory="assets/assets/ui/mascot/"
    paths={"pupil.png"}
    paths.update(f"rough/{name}.png" for name in (
        "sleep","chill","grumpy","chill_left_mask","chill_right_mask","grumpy_left_mask","grumpy_right_mask"))
    paths.update(f"emotions/{name}.png" for name in ("sleep_z","grumble_a","grumble_b"))
    expected={directory+path+".import" for path in paths}
    with zipfile.ZipFile(archive) as package:
        names=set(package.namelist())
        actual={name for name in names if name.startswith(directory) and name.endswith((".png",".png.import"))}
        if actual!=expected:
            raise RuntimeError(f"Unexpected mascot APK assets; missing: {sorted(expected-actual)}; unused: {sorted(actual-expected)}")
        textures=set()
        for path in expected:
            match=re.search(r'^path="res://([^"]+\.ctex)"$',package.read(path).decode("utf-8"),re.M)
            if not match:
                raise RuntimeError(f"Missing mascot texture remap: {path}")
            textures.add("assets/"+match[1])
        stems={path.name+"-" for path in (UI/"assets/ui/mascot").rglob("*.png")}
        packed={name for name in names if name.startswith("assets/.godot/imported/") and
                any(Path(name).name.startswith(stem) for stem in stems)}
        # Tray icons share image basenames with the mascot. Their own remaps
        # identify them as separate resources, not unused mascot textures.
        extra=packed-textures
        for path in names-expected:
            if path.endswith(".import"):
                references=re.findall(r'res://([^"\n]+\.ctex)',package.read(path).decode("utf-8"))
                extra.difference_update("assets/"+reference for reference in references)
        if textures-packed or extra:
            raise RuntimeError("Mascot APK contains missing or unused imported textures; nothing may be published.")

def export_apk(args: argparse.Namespace, env: dict[str, str]) -> None:
    version=re.search(r'^config/version="([^"]+)"',(UI/"project.godot").read_text(),re.M)[1]
    output=Path(args.output).resolve()
    if output.exists(): raise RuntimeError(f"Choose a fresh APK output directory: {output}")
    engine=Path(shutil.which(args.godot) or args.godot).resolve()
    portable=UI/"temp/android-export-engine"
    portable.mkdir(parents=True,exist_ok=True)
    binary=portable/"godot"
    if platform.system() == "Darwin":
        # Preserve the signature of the export engine and avoid copying its
        # full backing storage when the source and destination share APFS.
        staged = portable / "godot.staged"
        subprocess.run(["/bin/cp", "-c", str(engine), str(staged)], check=True)
        # A standalone binary no longer has the Info.plist of Godot.app.
        subprocess.run(["codesign", "--force", "--sign", "-", str(staged)], check=True)
        subprocess.run(["codesign", "--verify", str(staged)], check=True)
        staged.replace(binary)
    else:
        shutil.copy2(engine,binary)
    (portable/"_sc_").touch()
    settings=portable/"editor_data/editor_settings-4.7.tres"
    settings.parent.mkdir(parents=True,exist_ok=True)
    import json
    settings.write_text('[gd_resource type="EditorSettings" format=3]\n\n[resource]\n'+
                        'export/android/android_sdk_path = '+json.dumps(str(Path(args.sdk).resolve()))+'\n'+
                        'export/android/java_sdk_path = '+json.dumps(str(Path(args.java).resolve()))+'\n')
    if not args.release:
        signing=UI/"temp/signing/tungo-test.keystore"
        signing.parent.mkdir(parents=True,exist_ok=True)
        if not signing.exists():
            subprocess.run([str(Path(args.java)/"bin/keytool"),"-genkeypair","-keystore",str(signing),"-storepass","android","-keypass","android","-alias","tungo-test","-keyalg","RSA","-keysize","2048","-validity","3650","-dname","CN=TunGo local device testing"],check=True)
    output.mkdir(parents=True)
    apk=output/f"TunGo-{version}-android-arm64.apk"
    with signing_environment(env) if args.release else nullcontext(env) as configured:
        expected_certificate=signing_certificate(configured) if args.release else None
        exported=subprocess.run([str(binary),"--headless","--path",str(UI),"--export-release","Android",str(apk),"--","--test-profile"],env=configured,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        print(exported.stdout)
        if exported.returncode or re.search(r"^\s*(?:(?:SCRIPT|USER|SHADER)\s+)?(?:WARNING|ERROR):|\[(?:WARN|WARNING|ERROR)\]|(?:Parse|Parser|Compile) Error:|Leaked instance:|Resource still in use:",exported.stdout,re.M):
            raise RuntimeError("Godot export failed or produced diagnostics; nothing may be published.")
    verify_arm64_libraries(apk,"lib",{"libgodot_android.so","libtungo_service.so","libc++_shared.so"})
    verify_mascot_assets(apk)
    signature=subprocess.check_output([str(Path(args.sdk)/"build-tools/36.1.0/apksigner"),"verify","--verbose","--print-certs",str(apk)],env=env,text=True)
    print(signature)
    if expected_certificate:
        actual=re.search(r"Signer #1 certificate SHA-256 digest: (\w+)",signature)
        if not actual or actual[1].upper()!=expected_certificate:
            raise RuntimeError("Exported APK does not match ANDROID_RELEASE_KEY; nothing may be published.")
    metadata=subprocess.check_output([str(Path(args.sdk)/"build-tools/36.1.0/aapt"),"dump","badging",str(apk)],env=env,text=True)
    import configparser
    presets=configparser.ConfigParser(interpolation=None)
    presets.read(UI/"export_presets.cfg")
    options=presets["preset.2.options"]
    if f"name='io.github.jscommander.tungo' versionCode='{options['version/code']}' versionName='{version}'" not in metadata or "application-debuggable" in metadata:
        raise RuntimeError("APK identity/version/debuggable check failed; nothing may be published.")
    subprocess.run([str(Path(args.sdk)/"build-tools/36.1.0/zipalign"),"-c","-P","16","4",str(apk)],check=True)
    (output/"SHA256SUMS").write_text(hashlib.sha256(apk.read_bytes()).hexdigest()+"  "+apk.name+"\n")
    signing_note="This APK is signed with ANDROID_RELEASE_KEY. Previous local-test APKs may require reinstallation.\n" if args.release else "This APK uses a local test signing key, not a publishing key.\n"
    (output/"INSTALL.txt").write_text("TunGo "+version+" / Android 8+ / ARM64 only (arm64-v8a)\n\nInstall the APK, allowing installation from your file manager.\n"+signing_note+"Import a TunGo WSS configuration, press Connect and approve the Android VPN dialog.\nClosing the Activity leaves an active foreground VPN service running.\nForce stop can terminate the VPN. Device-level network testing is still required.\n")
    print(apk)

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--go",required=True)
    p.add_argument("--release",action="store_true",help="Sign with ANDROID_RELEASE_KEY instead of the local test key")
    p.add_argument("--godot",default=shutil.which("godot") or "godot")
    p.add_argument("--output",help="Fresh directory for a signed local-test APK; omit to build only native libraries/AAR")
    environment,_=load_android_environment()
    p.add_argument("--sdk",default=environment["ANDROID_HOME"])
    p.add_argument("--java",default=environment["JAVA_HOME"])
    p.add_argument("--templates",help="Directory with matching Godot export templates")
    p.add_argument("--update-channel", choices=("github", "fdroid", "play"), default="fdroid")
    main(p.parse_args())
