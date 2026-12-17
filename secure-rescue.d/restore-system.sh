#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0)
        . "$common_script"
        ;;
    esac
done

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"

REQUIRED_TOOLS="rsync findmnt"
REMAINING_TOOLS=""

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
ERR_MSG=""
EXIT_CODE=0

STATE="CHECK_ROOT"

while true; do
    case "$STATE" in
    CHECK_ROOT)
        log_info "Checking root privileges..."
        test "$(id -u)" -eq 0
        case $? in
        0)
            STATE="CHECK_TOOLS"
            ;;
        *)
            ERR_MSG="Run as root (e.g. sudo $0)"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_TOOLS)
        log_info "Checking required tools..."
        tools_required "$REQUIRED_TOOLS"
        case $? in
        0)
            STATE="CHECK_BACKUP_MOUNT"
            ;;
        *)
            ERR_MSG="Missing required tools: $REMAINING_TOOLS"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_BACKUP_MOUNT)
        log_info "Checking backup directory $BACKUP_ROOT..."
        test -d "$BACKUP_ROOT"
        case $? in
        0)
            STATE="LOAD_SNAPSHOTS"
            ;;
        *)
            ERR_MSG="Backup directory $BACKUP_ROOT does not exist; aborting."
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

        while IFS= read -r snap_path; do
            case "$snap_path" in
            "")
                continue
                ;;
            esac

            test -e "$snap_path/.incomplete"
            case $? in
            0)
                log_warn "Skipping incomplete snapshot: $snap_path"
                continue
                ;;
            esac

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

            test "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS"
            case $? in
            0)
                break
                ;;
            esac
        done <<EOF
$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r)
EOF

        LATEST_TARGET=""
        test -L "$LATEST_LINK"
        case $? in
        0)
            LATEST_TARGET="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
            case "$LATEST_TARGET" in
            "")
                LATEST_TARGET=""
                ;;
            *)
                test -d "$LATEST_TARGET" && test ! -e "$LATEST_TARGET/.incomplete"
                case $? in
                0)
                    ;;
                *)
                    LATEST_TARGET=""
                    ;;
                esac
                ;;
            esac
            ;;
        esac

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
        case "$SNAP_1" in
        "") ;;
        *) printf "  1) %s\n" "$SNAP_1" ;;
        esac
        case "$SNAP_2" in
        "") ;;
        *) printf "  2) %s\n" "$SNAP_2" ;;
        esac
        case "$SNAP_3" in
        "") ;;
        *) printf "  3) %s\n" "$SNAP_3" ;;
        esac
        case "$LATEST_TARGET" in
        "") ;;
        *) printf "  [Enter] -> latest (%s)\n" "$LATEST_TARGET" ;;
        esac

        printf "Select [1-3, Enter for latest]: "
        read -r SEL_CHOICE

        case "$SEL_CHOICE" in
        "")
            SNAP_DIR="$LATEST_TARGET"
            ;;
        1)
            SNAP_DIR="$SNAP_1"
            ;;
        2)
            SNAP_DIR="$SNAP_2"
            ;;
        3)
            SNAP_DIR="$SNAP_3"
            ;;
        *)
            ERR_MSG="Invalid selection: '$SEL_CHOICE' (expected 1, 2, 3, or Enter)."
            EXIT_CODE=1
            STATE="ERROR"
            continue
            ;;
        esac

        case "$SNAP_DIR" in
        "")
            ERR_MSG="Selected snapshot or valid 'latest' target is not available."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        *)
            STATE="VERIFY_SNAPSHOT_DIRS"
            ;;
        esac
        ;;

    VERIFY_SNAPSHOT_DIRS)
        test ! -e "$SNAP_DIR/.incomplete"
        case $? in
        0)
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
            ;;
        *)
            ERR_MSG="Target snapshot is marked incomplete: $SNAP_DIR"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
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
            test -L /etc/resolv.conf
            case $? in
            0)
                log_warn "/etc/resolv.conf is a symlink; skipping."
                ;;
            *)
                test -L "$ROOT_SRC_DIR/etc/resolv.conf" || test -f "$ROOT_SRC_DIR/etc/resolv.conf"
                case $? in
                0)
                    rm -f /etc/resolv.conf 2>/dev/null || true
                    cp -a "$ROOT_SRC_DIR/etc/resolv.conf" /etc/resolv.conf
                    ;;
                *)
                    log_warn "No resolv.conf found in snapshot; skipping."
                    ;;
                esac
                ;;
            esac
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
