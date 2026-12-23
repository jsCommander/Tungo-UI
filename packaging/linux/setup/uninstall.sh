#!/bin/sh
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
if [ "$(id -u)" != 0 ]; then
    printf 'Uninstall TunGo? Profiles will be kept. [y/N] '
    read -r answer
    [ "$answer" = y ] || exit 0
    exec pkexec /opt/TunGo/TunGoMaintenance
fi
cd /opt/TunGo
/bin/sh installer/setup.sh uninstall
