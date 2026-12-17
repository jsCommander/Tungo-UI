#!/bin/sh
# One directory backup around Qt IFW's normal extraction/undo operations.
set -eu
fail() { echo "TunGo setup error: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "Administrator rights are required."
target=/opt/TunGo
previous=/opt/TunGo.previous
lock=/opt/TunGo.setup.lock
pid=${2:-}
case "$pid" in ""|*[!0-9]*) fail "Invalid installer process ID." ;; esac
[ "$pid" -gt 1 ] || fail "Invalid installer process ID."
for path in /opt "$target" "$previous"; do
    [ ! -L "$path" ] || fail "Unsafe installation path is a symbolic link: $path"
    if [ -e "$path" ]; then
        [ -d "$path" ] && [ "$(stat -c %u "$path")" = 0 ] \
            && [ "$((0$(stat -c %a "$path") & 0022))" = 0 ] \
            || fail "Unsafe owner or permissions for installation directory: $path"
    fi
done
# A regular flock plus the live installer's PID prevents a second wizard from
# mistaking an installation in progress for an interrupted one.
[ ! -L "$lock" ] || fail "Installation lock is a symbolic link: $lock"
if [ -e "$lock" ]; then
    [ -f "$lock" ] && [ "$(stat -c %u "$lock")" = 0 ] \
        && [ "$((0$(stat -c %a "$lock") & 0022))" = 0 ] || fail "Unsafe owner or permissions for installation lock: $lock"
fi
umask 077
exec 9<>"$lock"
flock -n 9 || fail "Could not acquire the installation lock: $lock"
owner=$(cat "$lock")
if [ -n "$owner" ] && [ "$owner" != "$pid" ] && kill -0 "$owner" 2>/dev/null; then
    fail "Another installer is already running (PID $owner)."
fi
restore() {
    rm -rf -- "$target"
    if [ -d "$previous" ]; then mv -- "$previous" "$target"; fi
}
case "${1:-}" in
    backup)
        printf '%s\n' "$pid" > "$lock"
        # A killed installer may leave its old directory intact here.
        if [ -d "$previous" ]; then
            echo "[Backup] Restoring the previous directory after an interrupted installation."
            restore
        fi
        if [ -d "$target" ]; then
            mv -- "$target" "$previous"
            echo "[Backup] Previous installation saved in $previous."
        else
            echo "[Backup] No previous installation to save."
        fi
        ;;
    restore)
        restore
        echo "[Rollback] Previous installation restored if present. User profiles were not modified."
        ;;
    finish)
        rm -rf -- "$previous"
        echo "[Complete] Installation committed and backup removed."
        ;;
    *) fail "Unknown replacement operation." ;;
esac
if [ "$1" != backup ]; then : > "$lock"; fi
