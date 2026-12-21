"""Build and sign the Developer ID packet tunnel and its containing app."""

import os
from pathlib import Path
import plistlib
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[2]
PLATFORM = ROOT / "platforms/macos"
HOST = "TunGoNetworkExtension"
PROVIDER = "TunGoPacketTunnel"
CAPABILITY = "com.apple.developer.networking.networkextension"
PACKET_TUNNEL = "packet-tunnel-provider-systemextension"
APP_GROUPS = "com.apple.security.application-groups"
INSTALL_EXTENSION = "com.apple.developer.system-extension.install"
APP_ID = "com.apple.application-identifier"
TEAM_ID = "com.apple.developer.team-identifier"
USAGE = "TunGo uses a network extension to establish VPN connections."


def build_binaries(go: str, lipo: str, work: Path) -> tuple[Path, Path]:
    hosts, providers = [], []
    for goarch, swiftarch in (("arm64", "arm64"), ("amd64", "x86_64")):
        target = ["-target", f"{swiftarch}-apple-macosx13.0", "-O"]
        build = work / goarch
        build.mkdir()
        archive = build / "TunGoCore.a"
        environment = dict(os.environ, GOOS="darwin", GOARCH=goarch, CGO_ENABLED="1",
                           MACOSX_DEPLOYMENT_TARGET="13.0",
                           CGO_CFLAGS="-O2 -g -mmacosx-version-min=13.0",
                           CGO_LDFLAGS="-mmacosx-version-min=13.0")
        subprocess.run([go, "build", "-buildmode=c-archive", "-trimpath", "-ldflags=-s -w",
                        "-o", str(archive), "./platforms/macos/packet-tunnel"],
                       env=environment, cwd=ROOT, check=True)
        host, provider = build / HOST, build / PROVIDER
        subprocess.run(["xcrun", "swiftc", *target, "-o", str(host),
                        str(PLATFORM / "network-extension-host/main.swift")], check=True)
        subprocess.run(["xcrun", "swiftc", *target, "-module-name", PROVIDER,
                        "-import-objc-header", str(archive.with_suffix(".h")), "-o", str(provider),
                        str(PLATFORM / "packet-tunnel/main.swift"),
                        str(PLATFORM / "packet-tunnel/PacketTunnelProvider.swift"), str(archive)], check=True)
        hosts.append(host)
        providers.append(provider)

    host, provider = work / HOST, work / PROVIDER
    for paths, executable in ((hosts, host), (providers, provider)):
        subprocess.run([lipo, "-create", *map(str, paths), "-output", str(executable)], check=True)
        subprocess.run([lipo, str(executable), "-verify_arch", "arm64", "x86_64"], check=True)
    return host, provider


def profile_entitlements(profile: Path, identifier: str) -> dict:
    data = subprocess.check_output(["/usr/bin/security", "cms", "-D", "-i", str(profile)])
    entitlements = plistlib.loads(data)["Entitlements"]
    app_id = entitlements.get(APP_ID, "")
    if not app_id or app_id.partition(".")[2] != identifier:
        raise RuntimeError(f"Network Extension profile must be issued for {identifier}")
    if PACKET_TUNNEL not in entitlements.get(CAPABILITY, []):
        raise RuntimeError(f"Network Extension profile for {identifier} does not grant {PACKET_TUNNEL}")
    return entitlements


def embed_and_sign(go: str, lipo: str, app: Path, work: Path, plist: dict,
                   identity: str, app_profile: Path, tunnel_profile: Path) -> None:
    app_id = plist["CFBundleIdentifier"]
    tunnel_id = app_id + ".packet-tunnel"
    host_profile = profile_entitlements(app_profile, app_id)
    extension_profile = profile_entitlements(tunnel_profile, tunnel_id)
    team = host_profile.get(TEAM_ID)
    if not team or team != extension_profile.get(TEAM_ID) or not host_profile.get(INSTALL_EXTENSION):
        raise RuntimeError("The Network Extension profiles must share a team and allow system extension installation")
    group = f"{team}.{app_id}"
    for profile in (host_profile, extension_profile):
        groups = profile.get(APP_GROUPS)
        # Team-prefixed macOS groups may also be authorized by the signing identity.
        if groups and group not in groups and f"{team}.*" not in groups:
            raise RuntimeError(f"Use the macOS app group {group} in both Network Extension profiles")
    host, provider = build_binaries(go, lipo, work)
    bundle = app / "Contents/Library/SystemExtensions" / (tunnel_id + ".systemextension")
    (bundle / "Contents/MacOS").mkdir(parents=True)
    shutil.copy2(provider, bundle / "Contents/MacOS" / tunnel_id)
    shutil.copy2(tunnel_profile, bundle / "Contents/embedded.provisionprofile")
    (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": tunnel_id,
        "CFBundleName": "TunGo VPN",
        "CFBundleDisplayName": "TunGo VPN",
        "CFBundlePackageType": "SYSX",
        "CFBundleExecutable": tunnel_id,
        "CFBundleShortVersionString": plist["CFBundleShortVersionString"],
        "CFBundleVersion": plist["CFBundleVersion"],
        "LSMinimumSystemVersion": "13.0",
        "NSSystemExtensionUsageDescription": USAGE,
        "NetworkExtension": {
            "NEMachServiceName": group + ".packet-tunnel",
            "NEProviderClasses": {"com.apple.networkextension.packet-tunnel": f"{PROVIDER}.PacketTunnelProvider"},
        },
    }))
    shutil.copy2(host, app / "Contents/MacOS" / HOST)
    shutil.copy2(app_profile, app / "Contents/embedded.provisionprofile")
    plist.update({
        "TunGoGameExecutable": plist["CFBundleExecutable"],
        "CFBundleExecutable": HOST,
        "TunGoPacketTunnelIdentifier": tunnel_id,
        "NSSystemExtensionUsageDescription": USAGE,
    })
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(plist))

    def sign(path: Path, profile: dict, app_host: bool) -> None:
        entitlements = {
            APP_ID: profile[APP_ID], TEAM_ID: team,
            CAPABILITY: [PACKET_TUNNEL], APP_GROUPS: [group],
        }
        if app_host:
            entitlements[INSTALL_EXTENSION] = True
        entitlements_path = work / (path.name + ".entitlements")
        entitlements_path.write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["/usr/bin/codesign", "--force", "--options", "runtime", "--timestamp",
                        "--sign", identity, "--entitlements", str(entitlements_path), str(path)], check=True)

    sign(bundle, extension_profile, app_host=False)
    sign(app, host_profile, app_host=True)
