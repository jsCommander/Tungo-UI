#!/bin/sh
# Ask the desktop application's existing tray Exit action, never kill the VPN.
set -eu
fail() { echo "TunGo setup error: $*" >&2; exit 1; }
running() {
    for file in /proc/[0-9]*/comm; do
        IFS= read -r name 2>/dev/null < "$file" || continue
        case "$name" in
            TunGo|TunGo.tmpUpdate|tungo-backend|tungo-backend.t*|tungo-tunnel|tungo-tunnel.t*|tungo-worker|tungo-worker.t*)
                if grep -q '^State:.*Z' "${file%/comm}/status" 2>/dev/null; then continue; fi
                pid=${file#/proc/}; printf '%s %s\n' "${pid%/comm}" "$name" ;;
        esac
    done
}
case "${1:-}" in
    check-running)
        processes=$(running)
        if [ -n "$processes" ]; then
            printf '[Running processes]\n%s\n' "$processes"
            fail "TunGo is still running. Quit TunGo from its menu and try again."
        fi
        ;;
    stop)
        processes=$(running)
        [ -n "$processes" ] || exit 0
        printf '[Running processes]\n%s\n' "$processes"
        for pid in $(printf '%s\n' "$processes" | awk '$2 == "TunGo" || $2 == "TunGo.tmpUpdate" {print $1}'); do
            [ "$(stat -c %u "/proc/$pid" 2>/dev/null)" = "$(id -u)" ] || fail "TunGo is running as another user (PID $pid)."
        done
        command -v busctl >/dev/null || fail "D-Bus is unavailable. Quit TunGo from its menu."
        names=$(busctl --user --no-pager --no-legend list) || fail "Could not reach the desktop session bus. Quit TunGo from its menu."
        requested=false
        for pid in $(printf '%s\n' "$processes" | awk '$2 == "TunGo" || $2 == "TunGo.tmpUpdate" {print $1}'); do
            for name in $(printf '%s\n' "$names" | awk -v pid="$pid" '$2 == pid && $1 ~ /^:/ {print $1}'); do
                identity=$(busctl --user --timeout=3 get-property "$name" /StatusNotifierItem org.kde.StatusNotifierItem Id 2>/dev/null) || continue
                [ "$identity" = 's "tungo"' ] || continue
                busctl --user --timeout=3 call "$name" /Menu com.canonical.dbusmenu Event isvu 4 clicked i 0 0 >/dev/null \
                    || fail "Could not request that TunGo quit."
                requested=true
            done
        done
        "$requested" || fail "Could not reach the TunGo tray menu. Open TunGo and choose Quit."
        echo "[Shutdown] Requested shutdown. Waiting for the tunnel to disconnect and clean up."
        attempts=0
        while [ -n "$(running)" ]; do
            attempts=$((attempts + 1))
            [ "$attempts" -lt 250 ] || fail "TunGo did not shut down before the timeout. Check the message in the app."
            sleep 0.2
        done
        ;;
    *) fail "Unknown shutdown operation." ;;
esac
