#!/bin/sh
set -eu
umask 077

file=$(mktemp -- "$2/TunGo-install.XXXXXXXX.log")
if ! cat -- "$1" > "$file"; then
    rm -f -- "$file"
    exit 1
fi
printf '%s\n' "${file##*/}"
