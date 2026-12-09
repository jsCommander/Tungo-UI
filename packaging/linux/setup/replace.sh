#!/bin/sh
# One directory backup around Qt IFW's normal extraction/undo operations.
set -eu
[ "$(id -u)" = 0 ] || { echo "Нужны права администратора."; exit 1; }
target=/opt/TunGo
previous=/opt/TunGo.previous
lock=/opt/TunGo.setup.lock
pid=${2:-}
case "$pid" in ""|*[!0-9]*) echo "Некорректный PID установщика."; exit 1 ;; esac
[ "$pid" -gt 1 ] || exit 1
for path in /opt "$target" "$previous"; do
    [ ! -L "$path" ] || { echo "Небезопасный путь: $path"; exit 1; }
    if [ -e "$path" ]; then
        [ -d "$path" ] && [ "$(stat -c %u "$path")" = 0 ] \
            && [ "$((0$(stat -c %a "$path") & 0022))" = 0 ] \
            || { echo "Небезопасный каталог: $path"; exit 1; }
    fi
done
# A regular flock plus the live installer's PID prevents a second wizard from
# mistaking an installation in progress for an interrupted one.
[ ! -L "$lock" ] || exit 1
if [ -e "$lock" ]; then
    [ -f "$lock" ] && [ "$(stat -c %u "$lock")" = 0 ] \
        && [ "$((0$(stat -c %a "$lock") & 0022))" = 0 ] || exit 1
fi
umask 077
exec 9<>"$lock"
flock -n 9 || { echo "Другой установщик уже работает."; exit 1; }
owner=$(cat "$lock")
if [ -n "$owner" ] && [ "$owner" != "$pid" ] && kill -0 "$owner" 2>/dev/null; then
    echo "Другой установщик уже работает."; exit 1
fi
restore() {
    rm -rf -- "$target"
    if [ -d "$previous" ]; then mv -- "$previous" "$target"; fi
}
case "${1:-}" in
    backup)
        printf '%s\n' "$pid" > "$lock"
        # A killed installer may leave its old directory intact here.
        if [ -d "$previous" ]; then restore; fi
        if [ -d "$target" ]; then mv -- "$target" "$previous"; fi
        echo "[Резервная копия] Предыдущий каталог сохранён до завершения установки."
        ;;
    restore)
        restore
        echo "[Восстановление] Предыдущая установка возвращена. Профили сохранены."
        ;;
    finish) rm -rf -- "$previous" ;;
    *) echo "Неизвестная команда замены."; exit 1 ;;
esac
if [ "$1" != backup ]; then : > "$lock"; fi
