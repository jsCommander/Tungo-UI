#!/bin/sh
# Prepare the system and save the installed files before replacing the package.
# Discard the saved files on success or restore them on failure.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

install_dir=/opt/TunGo
backup_dir=/opt/TunGo.previous
install_lock=/run/tungo-setup.lock
installer_dir=$install_dir/installer
helper_dir=/usr/local/lib/tungo
policy_dir=/usr/share/polkit-1/actions
desktop_dir=/usr/local/share/applications
app_id=io.github.jscommander.tungo
systemd_dir=/etc/systemd/system
socket_unit=tungo-vpn.socket
tunnel_unit=tungo-vpn@.service

fail() { echo "TunGo setup error: $*" >&2; exit 1; }

require_admin() {
    [ "$(id -u)" = 0 ] || fail "Administrator rights are required."
}

running_tungo() {
    for file in /proc/[0-9]*/comm; do
        IFS= read -r name 2>/dev/null < "$file" || continue
        case "$name" in
            TunGo|TunGo.tmpUpdate|tungo-backend|tungo-backend.t*|tungo-tunnel|tungo-tunnel.t*|tungo-worker|tungo-worker.t*)
                if grep -q '^State:.*Z' "${file%/comm}/status" 2>/dev/null; then continue; fi
                pid=${file#/proc/}
                printf '%s %s\n' "${pid%/comm}" "$name"
                ;;
        esac
    done
}

check_running() {
    processes=$(running_tungo)
    if [ -n "$processes" ]; then
        printf '[Running processes]\n%s\n' "$processes"
        fail "TunGo is still running. Quit TunGo from its menu and try again."
    fi
}

check_install_paths() {
    for directory in /opt "$install_dir" "$helper_dir" "$policy_dir" "$desktop_dir"; do
        [ ! -L "$directory" ] || fail "Unsafe directory is a symbolic link: $directory"
        if [ -e "$directory" ]; then
            [ -d "$directory" ] && [ "$(stat -c %u "$directory")" = 0 ] \
                && [ "$((0$(stat -c %a "$directory") & 0022))" = 0 ] \
                || fail "Unsafe owner or permissions for installation directory: $directory"
        fi
    done
    for path in "$install_dir/InstallationLog.txt" $(application_system_files) "$systemd_dir/$socket_unit" "$systemd_dir/$tunnel_unit"; do
        [ ! -L "$path" ] || fail "Unsafe installation path is a symbolic link: $path"
        [ ! -e "$path" ] || [ -f "$path" ] || fail "Expected an installation file: $path"
    done
    check_service_units
}

application_system_files() {
    printf '%s\n' "$helper_dir/tungo-tunnel" "$policy_dir/$app_id.policy" \
        "$desktop_dir/$app_id.desktop" "$desktop_dir/$app_id.maintenance.desktop"
}

installation_lock() {
    installer_pid=$1
    case "$installer_pid" in ""|*[!0-9]*) fail "Invalid installer process ID." ;; esac
    [ "$installer_pid" -gt 1 ] || fail "Invalid installer process ID."
    [ ! -L "$install_lock" ] || fail "Installation lock is a symbolic link: $install_lock"
    if [ -e "$install_lock" ]; then
        [ -f "$install_lock" ] && [ "$(stat -c '%u:%a' "$install_lock")" = 0:600 ] \
            || fail "Unsafe installation lock: $install_lock"
    fi
    umask 077
    exec 9<>"$install_lock"
    flock -n 9 || fail "Another installer is already running."
    owner=$(cat "$install_lock")
}

check_backup_directory() {
    [ -d "$backup_dir" ] && [ ! -L "$backup_dir" ] && [ "$(stat -c '%u:%a' "$backup_dir")" = 0:700 ] \
        && [ -f "$backup_dir/tungo-setup" ] && [ ! -L "$backup_dir/tungo-setup" ] \
        || fail "Unexpected installation backup: $backup_dir"
}

begin_installation() (
    installation_lock "${1:-}"
    if [ -n "$owner" ] && [ "$owner" != "$installer_pid" ] && kill -0 "$owner" 2>/dev/null; then
        fail "Another installer is already running (PID $owner)."
    fi
    printf '%s\n' "$installer_pid" > "$install_lock"
    check_install_paths
    check_running
    if [ -e "$backup_dir" ] || [ -L "$backup_dir" ]; then
        echo "[Recovery] Recovering an interrupted installation before continuing."
        restore_installation interrupted
    fi

    if [ -d "$install_dir" ] && [ "$(stat -c %d "$install_dir")" != "$(stat -c %d /opt)" ]; then
        fail "Cannot move the installation to its backup on the same filesystem."
    fi
    mkdir -m 700 -- "$backup_dir"
    : > "$backup_dir/tungo-setup"
    mkdir -- "$backup_dir/system"
    for path in $(application_system_files) "$systemd_dir/$socket_unit" "$systemd_dir/$tunnel_unit"; do
        if [ -f "$path" ]; then
            cp -a -- "$path" "$backup_dir/system/"
        fi
    done
    if [ -d /run/systemd/system ] && [ -f "$systemd_dir/$socket_unit" ]; then
        if systemctl is-enabled --quiet "$socket_unit"; then : > "$backup_dir/socket-enabled"; fi
        if systemctl is-active --quiet "$socket_unit"; then : > "$backup_dir/socket-active"; fi
    fi
    if [ -d "$install_dir" ]; then : > "$backup_dir/had-app"; fi
    # A backup without this marker was interrupted before any installed files changed.
    : > "$backup_dir/ready"

    stop_vpn_service
    check_running
    if [ -f "$backup_dir/had-app" ]; then
        mv -T -- "$install_dir" "$backup_dir/app"
        echo "[Backup] Saved the previous TunGo version."
    fi
    # Remove legacy files, including the previous per-connection polkit policy.
    rm -f -- $(application_system_files)
    mkdir -m 755 -- "$install_dir"
)

restore_installation() {
    [ -e "$backup_dir" ] || [ -L "$backup_dir" ] || return 0
    check_backup_directory
    if [ ! -f "$backup_dir/ready" ]; then
        rm -rf -- "$backup_dir"
        return 0
    fi
    check_install_paths
    check_running
    stop_vpn_service
    restored=false
    if [ -d "$backup_dir/app" ]; then
        rm -rf -- "$install_dir"
        mv -T -- "$backup_dir/app" "$install_dir"
        : > "$backup_dir/app-restored"
        restored=true
    elif [ -f "$backup_dir/app-restored" ]; then
        restored=true
    elif [ ! -f "$backup_dir/had-app" ]; then
        rm -rf -- "$install_dir"
    fi
    for path in $(application_system_files) "$systemd_dir/$socket_unit" "$systemd_dir/$tunnel_unit"; do
        if [ -f "$backup_dir/system/${path##*/}" ]; then
            cp -a -- "$backup_dir/system/${path##*/}" "$path"
        else
            rm -f -- "$path"
        fi
    done
    if [ -d /run/systemd/system ]; then
        systemctl daemon-reload
        if [ -f "$backup_dir/socket-enabled" ]; then systemctl enable "$socket_unit"; fi
        if [ -f "$backup_dir/socket-active" ]; then systemctl start "$socket_unit"; fi
    fi
    rm -f -- "$backup_dir/ready"
    rm -rf -- "$backup_dir"
    if "$restored"; then
        echo "[Recovery] The previous TunGo version was restored."
        if [ "${1:-}" = current ]; then echo "[Recovery] Reverted this update."; fi
    elif [ "${1:-}" = current ] && [ ! -e "$install_dir" ]; then
        echo "[Recovery] Removed this installation."
    fi
}

finish_installation() (
    step=$1
    installation_lock "${2:-}"
    # A failed preflight may not have acquired the installation.
    [ "$owner" = "$installer_pid" ] || return 0
    case "$step" in
        commit-installation)
            verify_files
            [ -x "$install_dir/TunGoMaintenance" ] || fail "The maintenance tool was not installed."
            check_backup_directory
            # A retry must never restore a backup whose deletion has begun.
            rm -f -- "$backup_dir/ready"
            if rm -rf -- "$backup_dir"; then
                echo "[Complete] Installation finished. Removed the temporary installation backup."
            else
                echo "[Complete] Installation finished. Could not remove the temporary backup: $backup_dir"
            fi
            ;;
        restore-installation) restore_installation current ;;
    esac
    : > "$install_lock"
)

prepare_system() (
    check_install_paths
    echo "[System check] Checking that TunGo is closed."
    check_running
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
    if ! command -v setpriv >/dev/null 2>&1 || ! command -v flock >/dev/null 2>&1; then
        set -- "$@" util-linux
    fi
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
    for command in ip iptables pkexec setpriv flock; do
        command -v "$command" >/dev/null 2>&1 || fail "Required program not found: $command"
    done
    check_install_paths
    prepare_destinations
)

prepare_destinations() {
    echo "[Permissions] Checking and preparing protected system directories."
    check_install_paths
    for directory in /opt "$helper_dir" "$desktop_dir"; do
        [ ! -L "$directory" ] || fail "Unsafe directory is a symbolic link: $directory"
        if [ ! -e "$directory" ]; then
            install -d -o 0 -g 0 -m 755 "$directory"
        fi
        [ -d "$directory" ] && [ "$(stat -c %u "$directory")" = 0 ] || fail "System directory must be owned by root: $directory"
    done
}

verify_files() {
    echo "[Verification] Checking installed files and permissions."
    for file in "$install_dir/TunGo" "$install_dir/tungo-backend" \
        "$install_dir/libtungo_tray.linux.x86_64.so" "$helper_dir/tungo-tunnel"; do
        [ -f "$file" ] && [ ! -L "$file" ] && [ "$(stat -c '%u:%a' "$file")" = 0:755 ] \
            || fail "Missing or incorrect owner/permissions for installed file: $file"
    done
    for file in "$desktop_dir/$app_id.desktop" \
        "$desktop_dir/$app_id.maintenance.desktop"; do
        [ -f "$file" ] && [ ! -L "$file" ] || fail "Missing or unsafe installed file: $file"
    done
    echo "[Verification] Installed files verified."
}

# systemd only listens on the socket until an authorized user starts a connection.
check_service_units() {
    for unit in "$socket_unit" "$tunnel_unit"; do
        path="$systemd_dir/$unit"
        if [ -e "$path" ] || [ -L "$path" ]; then
            [ -f "$path" ] && [ ! -L "$path" ] && grep -qx '# Managed by TunGo Setup.' "$path" \
                || fail "Unexpected systemd unit: $path"
        fi
    done
}

install_vpn_service() (
    [ -d /run/systemd/system ] || fail "systemd is required."
    check_service_units
    uid=${1:-}
    if [ -f "$systemd_dir/$socket_unit" ]; then
        previous_uid=$(sed -n 's/^SocketUser=\([1-9][0-9]*\)$/\1/p' "$systemd_dir/$socket_unit")
        uid=${previous_uid:-$uid}
    fi
    case "$uid" in ""|*[!0-9]*) fail "Invalid VPN service owner." ;; esac
    [ "$uid" -gt 0 ] || fail "An unprivileged installer account is required."
    umask 022
    echo "[VPN service] Enabling socket-activated TunGo VPN service."
    for unit in "$socket_unit" "$tunnel_unit"; do
        sed "s/@UID@/$uid/g" "$installer_dir/$unit.in" > "$installer_dir/$unit"
        # An interrupted copy must leave either the old or the complete new unit.
        temporary_unit=$(mktemp "$systemd_dir/.tungo-unit.XXXXXXXX")
        trap 'rm -f -- "$temporary_unit"' EXIT
        install -o root -g root -m 644 "$installer_dir/$unit" "$temporary_unit"
        mv -fT -- "$temporary_unit" "$systemd_dir/$unit"
        trap - EXIT
    done
    systemctl daemon-reload
    systemctl enable --now "$socket_unit"
    systemctl is-active --quiet "$socket_unit"
)

stop_vpn_service() {
    [ -d /run/systemd/system ] || return 0
    check_service_units
    if [ -f "$systemd_dir/$socket_unit" ]; then
        systemctl disable --now "$socket_unit"
    fi
    if [ -f "$systemd_dir/$tunnel_unit" ]; then
        systemctl stop 'tungo-vpn@*.service'
    fi
}

# Return diagnostics through the installer's captured output.
exec 2>&1
step=${1:-}
if [ "$#" -gt 0 ]; then shift; fi
case "$step" in
    check-running) check_running ;;
    check-install-paths) check_install_paths ;;
    prepare-system) require_admin; prepare_system ;;
    begin-installation) require_admin; begin_installation "$@" ;;
    commit-installation|restore-installation) require_admin; finish_installation "$step" "$@" ;;
    verify-files) require_admin; verify_files ;;
    install-vpn-service) require_admin; install_vpn_service "$@" ;;
    uninstall)
        require_admin
        installation_lock "$$"
        [ -z "$owner" ] && [ ! -e "$backup_dir" ] || fail "An installation is pending."
        check_install_paths
        check_running
        verify_files
        stop_vpn_service
        rm -f -- $(application_system_files) "$systemd_dir/$socket_unit" "$systemd_dir/$tunnel_unit"
        systemctl daemon-reload
        rm -rf -- "$install_dir"
        ;;
    *) fail "Unknown setup step: $step" ;;
esac
