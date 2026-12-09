#!/bin/sh
# Ask the desktop application's existing tray Exit action, never kill the VPN.
set -eu
fail() { echo "Ошибка установки TunGo: $*" >&2; exit 1; }
running() {
    for file in /proc/[0-9]*/comm; do
        IFS= read -r name < "$file" 2>/dev/null || continue
        case "$name" in
            TunGo|TunGo.tmpUpdate|tungo-backend|tungo-backend.t*|tungo-tunnel|tungo-tunnel.t*|tungo-worker|tungo-worker.t*)
                if grep -q '^State:.*Z' "${file%/comm}/status" 2>/dev/null; then continue; fi
                pid=${file#/proc/}; printf '%s %s\n' "${pid%/comm}" "$name" ;;
        esac
    done
}
case "${1:-}" in
    check-running) [ -z "$(running)" ] || fail "Закройте TunGo через «Выход»." ;;
    stop)
        processes=$(running)
        [ -n "$processes" ] || exit 0
        for pid in $(printf '%s\n' "$processes" | awk '$2 == "TunGo" || $2 == "TunGo.tmpUpdate" {print $1}'); do
            [ "$(stat -c %u "/proc/$pid" 2>/dev/null)" = "$(id -u)" ] || fail "TunGo запущен другим пользователем."
        done
        command -v busctl >/dev/null || fail "Недоступен D-Bus. Закройте TunGo через «Выход»."
        names=$(busctl --user --no-pager --no-legend list) || fail "Нет связи с рабочим столом. Закройте TunGo через «Выход»."
        requested=false
        for pid in $(printf '%s\n' "$processes" | awk '$2 == "TunGo" || $2 == "TunGo.tmpUpdate" {print $1}'); do
            for name in $(printf '%s\n' "$names" | awk -v pid="$pid" '$2 == pid && $1 ~ /^:/ {print $1}'); do
                identity=$(busctl --user --timeout=3 get-property "$name" /StatusNotifierItem org.kde.StatusNotifierItem Id 2>/dev/null) || continue
                [ "$identity" = 's "tungo"' ] || continue
                busctl --user --timeout=3 call "$name" /Menu com.canonical.dbusmenu Event isvu 4 clicked i 0 0 >/dev/null \
                    || fail "Не удалось запросить выход из TunGo."
                requested=true
            done
        done
        "$requested" || fail "Нет связи с приложением. Откройте TunGo и выберите «Выход»."
        echo "[Закрытие TunGo] Запрошен выход. Ожидаем отключение VPN и очистку сети."
        attempts=0
        while [ -n "$(running)" ]; do
            attempts=$((attempts + 1))
            [ "$attempts" -lt 250 ] || fail "TunGo не завершился. Установка не начата; проверьте сообщение в приложении."
            sleep 0.2
        done
        ;;
    *) fail "Неизвестная команда завершения." ;;
esac
