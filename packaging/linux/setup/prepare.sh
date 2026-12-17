#!/bin/sh
# Executed by Qt IFW's elevated helper, never by the normal application.
set -eu
# Forward package-manager stderr live too, without IFW's buggy MergedChannels.
exec 2>&1
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

fail() {
    echo "TunGo setup error: $*" >&2
    exit 1
}

case "${1:-}" in
    prepare|verify) [ "$(id -u)" = 0 ] || fail "Administrator rights are required." ;;
    check-running) ;;
    *) fail "Unknown setup operation." ;;
esac

if [ "$1" = verify ]; then
    echo "[Verification] Checking installed files and permissions."
    for file in /opt/TunGo/TunGo /opt/TunGo/tungo-backend \
        /opt/TunGo/libtungo_tray.linux.x86_64.so /usr/local/lib/tungo/tungo-tunnel; do
        [ -f "$file" ] && [ ! -L "$file" ] && [ "$(stat -c '%u:%a' "$file")" = 0:755 ] \
            || fail "Missing or incorrect owner/permissions for installed file: $file"
    done
    for file in /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
        /usr/local/share/applications/io.github.jscommander.tungo.desktop \
        /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
        [ -f "$file" ] && [ ! -L "$file" ] || fail "Missing or unsafe installed file: $file"
    done
    echo "[Verification] Installed files verified."
    exit 0
fi

[ "$1" != prepare ] || echo "[System check] Checking that TunGo is closed."
/bin/sh "$(dirname "$0")/stop.sh" check-running
[ "$1" = prepare ] || exit 0

# Do not follow pre-existing symlinks when writing privileged system files.
for path in /opt/TunGo /usr/local/lib/tungo /usr/local/lib/tungo/tungo-tunnel \
    /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
    /usr/local/share/applications/io.github.jscommander.tungo.desktop \
    /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
    [ ! -L "$path" ] || fail "Unsafe installation path is a symbolic link: $path"
done

[ -f /etc/os-release ] || fail "Could not identify Linux: /etc/os-release is missing."
. /etc/os-release
printf '[System check] Linux distribution: %s (%s).\n' "${ID:-unknown}" "${VERSION_ID:-unknown}"
case "$ID" in
    ubuntu|debian|linuxmint|pop) family=debian ;;
    fedora) family=fedora ;;
    arch|manjaro) family=arch ;;
    *) fail "Unsupported Linux distribution: ${ID:-unknown}. Supported: Ubuntu/Debian, Fedora and Arch/Manjaro." ;;
esac

set --
if ! command -v ip >/dev/null 2>&1; then
    if [ "$family" = fedora ]; then set -- "$@" iproute; else set -- "$@" iproute2; fi
fi
if ! command -v iptables >/dev/null 2>&1; then
    if [ "$family" = fedora ]; then set -- "$@" iptables-nft; else set -- "$@" iptables; fi
fi
if ! command -v pkexec >/dev/null 2>&1; then
    if [ "$family" = debian ]; then set -- "$@" pkexec; else set -- "$@" polkit; fi
fi
if ! command -v flock >/dev/null 2>&1; then set -- "$@" util-linux; fi
if [ "$#" -gt 0 ]; then
    echo "[Dependencies] Installing packages: $*"
    case "$family" in
        debian)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update
            apt-get install -y --no-install-recommends "$@"
            ;;
        fedora) dnf install -y "$@" ;;
        arch) pacman -S --needed --noconfirm "$@" ;;
    esac
else
    echo "[Dependencies] All required programs are installed."
fi
for command in ip iptables pkexec flock; do
    command -v "$command" >/dev/null 2>&1 || fail "Required program not found: $command"
done
echo "[Permissions] Checking and preparing protected system directories."

# IFW's Mkdir can produce mode 0777 on Arch. Create privileged destinations
# explicitly instead; a writable tunnel directory would allow replacement races.
for directory in /usr/local/lib/tungo /usr/share/polkit-1/actions /usr/local/share/applications; do
    [ ! -L "$directory" ] || fail "Unsafe directory is a symbolic link: $directory"
    if [ ! -e "$directory" ]; then
        install -d -o 0 -g 0 -m 755 "$directory"
    fi
    [ -d "$directory" ] && [ "$(stat -c %u "$directory")" = 0 ] || fail "System directory must be owned by root: $directory"
    if [ "$directory" = /usr/local/lib/tungo ]; then chmod 755 "$directory"; fi
    permissions=$(stat -c %a "$directory")
    [ "$((0$permissions & 0022))" = 0 ] || fail "System directory is writable by other users: $directory"
done
for target in /usr/local/lib/tungo/tungo-tunnel /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
    /usr/local/share/applications/io.github.jscommander.tungo.desktop \
    /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
    [ ! -L "$target" ] || fail "Unsafe installation path is a symbolic link: $target"
done
