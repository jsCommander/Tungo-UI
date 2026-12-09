#!/bin/sh
# Executed by Qt IFW's elevated helper, never by the normal application.
set -eu
# Forward package-manager stderr live too, without IFW's buggy MergedChannels.
exec 2>&1
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

fail() {
    echo "Ошибка установки TunGo: $*" >&2
    exit 1
}

case "${1:-}" in
    prepare|verify) [ "$(id -u)" = 0 ] || fail "Для установки нужны права администратора." ;;
    check-running) ;;
    *) fail "Неизвестная операция установки." ;;
esac

if [ "$1" = verify ]; then
    echo "[Проверка установки] Проверяем файлы и права доступа."
    for file in /opt/TunGo/TunGo /opt/TunGo/tungo-backend /usr/local/lib/tungo/tungo-tunnel; do
        [ -f "$file" ] && [ ! -L "$file" ] && [ "$(stat -c '%u:%a' "$file")" = 0:755 ] \
            || fail "Не удалось проверить установленный файл: $file"
    done
    for file in /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
        /usr/local/share/applications/io.github.jscommander.tungo.desktop \
        /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
        [ -f "$file" ] && [ ! -L "$file" ] || fail "Не найден установленный файл: $file"
    done
    echo "[Проверка установки] Файлы установлены. Настраиваем удаление TunGo."
    exit 0
fi

[ "$1" != prepare ] || echo "[Проверка системы] Проверяем, что TunGo закрыт."
for process in /proc/[0-9]*/comm; do
    IFS= read -r name < "$process" 2>/dev/null || continue
    case "$name" in
        TunGo|tungo-backend|tungo-tunnel)
            fail "Закройте TunGo через «Выход» перед установкой или удалением."
            ;;
    esac
done
[ "$1" = prepare ] || exit 0

# Do not follow pre-existing symlinks when writing privileged system files.
for path in /opt/TunGo /usr/local/lib/tungo /usr/local/lib/tungo/tungo-tunnel \
    /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
    /usr/local/share/applications/io.github.jscommander.tungo.desktop \
    /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
    [ ! -L "$path" ] || fail "Небезопасный путь установки: $path — символическая ссылка."
done

[ -f /etc/os-release ] || fail "Не удалось определить версию Linux."
. /etc/os-release
case "$ID" in
    ubuntu|debian|linuxmint|pop) family=debian ;;
    fedora) family=fedora ;;
    arch|manjaro) family=arch ;;
    *) fail "Поддерживаются Ubuntu/Debian, Fedora и Arch/Manjaro. Ваша система: $ID" ;;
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
if [ "$#" -gt 0 ]; then
    echo "[Системные программы] Загружаем и устанавливаем: $*"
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
    echo "[Системные программы] Всё необходимое уже установлено."
fi
for command in ip iptables pkexec; do
    command -v "$command" >/dev/null 2>&1 || fail "Не найдена нужная системная программа: $command"
done
echo "[Права доступа] Готовим защищённые каталоги для установки."

# IFW's Mkdir can produce mode 0777 on Arch. Create privileged destinations
# explicitly instead; a writable tunnel directory would allow replacement races.
for directory in /usr/local/lib/tungo /usr/share/polkit-1/actions /usr/local/share/applications; do
    [ ! -L "$directory" ] || fail "Небезопасный каталог: $directory — символическая ссылка."
    if [ ! -e "$directory" ]; then
        install -d -o 0 -g 0 -m 755 "$directory"
    fi
    [ -d "$directory" ] && [ "$(stat -c %u "$directory")" = 0 ] || fail "Системный каталог должен принадлежать администратору: $directory"
    if [ "$directory" = /usr/local/lib/tungo ]; then chmod 755 "$directory"; fi
    permissions=$(stat -c %a "$directory")
    [ "$((0$permissions & 0022))" = 0 ] || fail "Небезопасные права доступа: другие пользователи могут менять $directory"
done
for target in /usr/local/lib/tungo/tungo-tunnel /usr/share/polkit-1/actions/io.github.jscommander.tungo.policy \
    /usr/local/share/applications/io.github.jscommander.tungo.desktop \
    /usr/local/share/applications/io.github.jscommander.tungo.maintenance.desktop; do
    [ ! -L "$target" ] || fail "Небезопасный путь установки: $target — символическая ссылка."
done
