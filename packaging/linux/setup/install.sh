#!/bin/sh
set -eu
uid=$1
case "$uid" in ""|0|*[!0-9]*) exit 1 ;; esac
gid=$(id -g "$uid")
test -d /run/systemd/system
umask 022
setup() { /bin/sh ./setup.sh "$@"; }
setup prepare-system
trap 'setup restore-installation "$$"' EXIT
setup begin-installation "$$"
echo "[Files] Installing TunGo, VPN helper and desktop entries."
app=/opt/TunGo
id=io.github.jscommander.tungo
install -d -m 755 "$app/installer"
install -m 755 TunGo tungo-backend libtungo_tray.linux.x86_64.so "$app/"
install -m 644 linux_tray.gdextension LICENSE THIRD-PARTY-NOTICES.txt tungo.png "$app/"
install -m 755 tungo-tunnel /usr/local/lib/tungo/
install -m 644 setup.sh tungo-vpn*.in "$app/installer/"
install -m 755 uninstall.sh "$app/TunGoMaintenance"
for suffix in '' .maintenance; do
    install -m 644 "$id$suffix.desktop" /usr/local/share/applications/
done
setup install-vpn-service "$uid"
setup verify-files
echo "[Verification] Checking VPN service access as the installing user."
setpriv --reuid "$uid" --regid "$gid" --init-groups --reset-env \
    /usr/local/lib/tungo/tungo-tunnel --check-service
setup commit-installation "$$"
trap - EXIT
