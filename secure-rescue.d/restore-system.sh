#!/bin/sh

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"
REQUIRED_TOOLS="rsync findmnt"

SNAP_1=""
SNAP_2=""
SNAP_3=""
SNAP_TOTAL=0
LATEST_TARGET=""
SEL_CHOICE=""
SNAP_DIR=""
BOOT_SRC_DIR=""
ROOT_SRC_DIR=""
CONFIRM=""
REMAINING_TOOLS=""
CUR_TOOL=""
CUR_PKG=""
PACMAN_OUT=""
ERR_MSG=""
EXIT_CODE=0

STATE="CHECK_ROOT"

log_info() { printf "\033[1;34m[ INFO ]\033[0m %s\n" "$1"; }
log_ok() { printf "\033[1;32m[  OK  ]\033[0m %s\n" "$1"; }
log_warn() { printf "\033[1;33m[ WARN ]\033[0m %s\n" "$1"; }
log_error() { printf "\033[1;31m[ERROR ]\033[0m %s\n" "$1" >&2; }

while true; do
    case "$STATE" in
    CHECK_ROOT)
        log_info "Checking root privileges..."
        test "$(id -u)" -eq 0
        case $? in
        0)
            STATE="CHECK_TOOLS_INIT"
            ;;
        *)
            ERR_MSG="Run as root (e.g. sudo $0)"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_TOOLS_INIT)
        REMAINING_TOOLS="$REQUIRED_TOOLS"
        STATE="CHECK_TOOL_NEXT"
        ;;

    CHECK_TOOL_NEXT)
        case "$REMAINING_TOOLS" in
        "")
            STATE="CHECK_BACKUP_MOUNT"
            ;;
        *" "*)
            CUR_TOOL="${REMAINING_TOOLS%% *}"
            REMAINING_TOOLS="${REMAINING_TOOLS#* }"
            STATE="CHECK_TOOL_VERIFY"
            ;;
        *)
            CUR_TOOL="$REMAINING_TOOLS"
            REMAINING_TOOLS=""
            STATE="CHECK_TOOL_VERIFY"
            ;;
        esac
        ;;

    CHECK_TOOL_VERIFY)
        command -v "$CUR_TOOL" >/dev/null 2>&1
        case $? in
        0)
            STATE="CHECK_TOOL_NEXT"
            ;;
        *)
            STATE="RESOLVE_TOOL_PKG"
            ;;
        esac
        ;;

    RESOLVE_TOOL_PKG)
        case "$CUR_TOOL" in
        rsync)
            CUR_PKG="rsync"
            ;;
        findmnt)
            CUR_PKG="util-linux"
            ;;
        *)
            CUR_PKG="$CUR_TOOL"
            ;;
        esac
        STATE="INSTALL_TOOL_PKG"
        ;;

    INSTALL_TOOL_PKG)
        log_warn "Missing tool: $CUR_TOOL. Installing package $CUR_PKG..."
        PACMAN_OUT="$(pacman -S --noconfirm --needed "$CUR_PKG" 2>&1)"
        case $? in
        0)
            STATE="VERIFY_INSTALLED_TOOL"
            ;;
        *)
            ERR_MSG="Failed to install package $CUR_PKG:\n$PACMAN_OUT"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_INSTALLED_TOOL)
        command -v "$CUR_TOOL" >/dev/null 2>&1
        case $? in
        0)
            log_ok "Tool $CUR_TOOL installed successfully."
            STATE="CHECK_TOOL_NEXT"
            ;;
        *)
            ERR_MSG="Command still missing after installing $CUR_PKG: $CUR_TOOL"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_BACKUP_MOUNT)
        log_info "Checking backup mountpoint /home/data..."
        findmnt -rn -M /home/data >/dev/null 2>&1
        case $? in
        0)
            STATE="LOAD_SNAPSHOTS"
            ;;
        *)
            ERR_MSG="Backup mountpoint /home/data is not mounted; aborting."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    LOAD_SNAPSHOTS)
        SNAP_1=""
        SNAP_2=""
        SNAP_3=""
        SNAP_TOTAL=0

        # Newest complete snapshots first (up to MAX_SNAPSHOTS = 3)
        for snap_path in $(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' | sort -r); do
            if test -e "$snap_path/.incomplete"; then
                log_warn "Skipping incomplete snapshot: $snap_path"
                continue
            fi
            SNAP_TOTAL="$((SNAP_TOTAL + 1))"
            case "$SNAP_TOTAL" in
            1)
                SNAP_1="$snap_path"
                ;;
            2)
                SNAP_2="$snap_path"
                ;;
            3)
                SNAP_3="$snap_path"
                ;;
            esac
            test "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS" && break
        done

        LATEST_TARGET=""
        if test -L "$LATEST_LINK"; then
            LATEST_TARGET="$(readlink -f "$LATEST_LINK")"
            if test -z "$LATEST_TARGET" || ! test -d "$LATEST_TARGET" || test -e "$LATEST_TARGET/.incomplete"; then
                LATEST_TARGET=""
            fi
        fi

        test "$SNAP_TOTAL" -gt 0
        case $? in
        0)
            STATE="PROMPT_SNAPSHOT"
            ;;
        *)
            ERR_MSG="No complete snapshots found under $BACKUP_ROOT."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    PROMPT_SNAPSHOT)
        printf "\nAvailable snapshots (newest first):\n"
        test -n "$SNAP_1" && printf "  1) %s\n" "$SNAP_1"
        test -n "$SNAP_2" && printf "  2) %s\n" "$SNAP_2"
        test -n "$SNAP_3" && printf "  3) %s\n" "$SNAP_3"
        test -n "$LATEST_TARGET" && printf "  [Enter] -> latest (%s)\n" "$LATEST_TARGET"

        printf "Select [1-3, Enter for latest]: "
        read -r SEL_CHOICE

        case "$SEL_CHOICE" in
        "")
            case "$LATEST_TARGET" in
            "")
                ERR_MSG="No valid 'latest' symlink found and no snapshot number selected."
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            *)
                SNAP_DIR="$LATEST_TARGET"
                STATE="VERIFY_SNAPSHOT_DIRS"
                ;;
            esac
            ;;
        1)
            case "$SNAP_1" in
            "")
                ERR_MSG="Entry 1 does not exist."
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            *)
                SNAP_DIR="$SNAP_1"
                STATE="VERIFY_SNAPSHOT_DIRS"
                ;;
            esac
            ;;
        2)
            case "$SNAP_2" in
            "")
                ERR_MSG="Entry 2 does not exist."
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            *)
                SNAP_DIR="$SNAP_2"
                STATE="VERIFY_SNAPSHOT_DIRS"
                ;;
            esac
            ;;
        3)
            case "$SNAP_3" in
            "")
                ERR_MSG="Entry 3 does not exist."
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            *)
                SNAP_DIR="$SNAP_3"
                STATE="VERIFY_SNAPSHOT_DIRS"
                ;;
            esac
            ;;
        *)
            ERR_MSG="Invalid selection: '$SEL_CHOICE' (expected 1, 2, 3, or Enter)."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_SNAPSHOT_DIRS)
        if test -e "$SNAP_DIR/.incomplete"; then
            ERR_MSG="Target snapshot is marked incomplete: $SNAP_DIR"
            EXIT_CODE=1
            STATE="ERROR"
        else
            ROOT_SRC_DIR="$SNAP_DIR/root"
            BOOT_SRC_DIR="$SNAP_DIR/boot"
            test -d "$ROOT_SRC_DIR" && test -d "$BOOT_SRC_DIR"
            case $? in
            0)
                log_ok "Selected snapshot: $SNAP_DIR"
                STATE="CONFIRM_RESTORE"
                ;;
            *)
                ERR_MSG="Missing root/ or boot/ subdirectory in: $SNAP_DIR"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
        fi
        ;;

    CONFIRM_RESTORE)
        log_warn "Restore will overwrite / and /boot from: $SNAP_DIR"
        printf "Type 'yes' to continue: "
        read -r CONFIRM
        case "$CONFIRM" in
        yes)
            STATE="RESTORE_ROOT_FS"
            ;;
        *)
            ERR_MSG="Restore cancelled by user."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    RESTORE_ROOT_FS)
        log_info "Restoring root filesystem (/) from $ROOT_SRC_DIR..."
        rm -f /etc/.resolv.conf.* 2>/dev/null || true
        # shellcheck disable=SC2086
        rsync $RSYNC_RESTORE_OPTS --one-file-system \
            --exclude="/dev/*" \
            --exclude="/proc/*" \
            --exclude="/sys/*" \
            --exclude="/run/*" \
            --exclude="/tmp/*" \
            --exclude="/var/tmp/*" \
            --exclude="/mnt/*" \
            --exclude="/media/*" \
            --exclude="/home/data/*" \
            --exclude="/etc/resolv.conf" \
            --exclude="/lost+found" \
            "$ROOT_SRC_DIR/" /
        case $? in
        0 | 24)
            if ! findmnt -rn -M /etc/resolv.conf >/dev/null 2>&1; then
                if test -L "$ROOT_SRC_DIR/etc/resolv.conf" || test -f "$ROOT_SRC_DIR/etc/resolv.conf"; then
                    rm -f /etc/resolv.conf 2>/dev/null || true
                    cp -a "$ROOT_SRC_DIR/etc/resolv.conf" /etc/resolv.conf
                fi
            fi
            log_ok "Root filesystem restored."
            STATE="RESTORE_BOOT_FS"
            ;;
        *)
            ERR_MSG="rsync failed while restoring /"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    RESTORE_BOOT_FS)
        log_info "Restoring boot filesystem (/boot) from $BOOT_SRC_DIR..."
        rsync -rt --stats -h "$BOOT_SRC_DIR/" /boot/
        case $? in
        0 | 24)
            log_ok "Boot filesystem restored."
            STATE="DONE"
            ;;
        *)
            ERR_MSG="rsync failed while restoring /boot"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    ERROR)
        log_error "$ERR_MSG"
        STATE="EXIT"
        ;;

    DONE)
        log_ok "Restore completed. Reboot if needed (systemctl reboot)."
        EXIT_CODE=0
        STATE="EXIT"
        ;;

    EXIT)
        exit "$EXIT_CODE"
        ;;

    esac
done