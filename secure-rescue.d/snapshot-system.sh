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
STAMP="$(date +%Y%m%d_%H%M%S)"
DEST_DIR="$BACKUP_ROOT/$STAMP"
INCOMPLETE_MARKER="$DEST_DIR/.incomplete"
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_BASE_OPTS="-aAXH --stats -h --delete-excluded"
REQUIRED_TOOLS="rsync findmnt"

EXIT_CODE=0
ERR_MSG=""
REF_SNAP=""
ROOT_LINK=""
BOOT_LINK=""
REMAINING_TOOLS=""
SNAP_COUNT=0
REMOVE_COUNT=0
OLD_SNAP=""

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
            STATE="CHECK_TARGET_MOUNT"
            ;;
        *)
            ERR_MSG="Missing required tools: $REMAINING_TOOLS"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_TARGET_MOUNT)
        log_info "Checking target mountpoint /home/data..."
        findmnt -rn -M /home/data >/dev/null 2>&1
        case $? in
        0)
            STATE="PREPARE_DIRS"
            ;;
        *)
            ERR_MSG="Target mountpoint /home/data is not mounted; aborting."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    PREPARE_DIRS)
        log_info "Creating target directories for snapshot $STAMP..."
        mkdir -p "$BACKUP_ROOT" "$DEST_DIR/root" "$DEST_DIR/boot"
        case $? in
        0)
            : >"$INCOMPLETE_MARKER"
            STATE="RESOLVE_LINKS"
            ;;
        *)
            ERR_MSG="Failed to create backup directory $DEST_DIR"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    RESOLVE_LINKS)
        REF_SNAP=""
        test -L "$LATEST_LINK"
        case $? in
        0)
            REF_SNAP="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
            ;;
        esac

        case "$REF_SNAP" in
        "")
            REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r | while IFS= read -r d; do
                case "$d" in
                "$DEST_DIR")
                    continue
                    ;;
                esac
                test -e "$d/.incomplete"
                case $? in
                0)
                    ;;
                *)
                    printf "%s\n" "$d"
                    break
                    ;;
                esac
            done)"
            ;;
        *)
            test -e "$REF_SNAP/.incomplete"
            case $? in
            0)
                log_warn "Latest snapshot $REF_SNAP is incomplete; ignoring."
                REF_SNAP=""
                ;;
            esac
            ;;
        esac

        case "$REF_SNAP" in
        "")
            ROOT_LINK=""
            BOOT_LINK=""
            ;;
        *)
            test -d "$REF_SNAP/root"
            case $? in
            0)
                ROOT_LINK="--link-dest=$REF_SNAP/root"
                ;;
            *)
                ROOT_LINK=""
                ;;
            esac

            test -d "$REF_SNAP/boot"
            case $? in
            0)
                BOOT_LINK="--link-dest=$REF_SNAP/boot"
                ;;
            *)
                BOOT_LINK=""
                ;;
            esac
            ;;
        esac

        STATE="BACKUP_ROOT_FS"
        ;;

    BACKUP_ROOT_FS)
        log_info "Backing up root filesystem (/) via rsync..."
        case "$ROOT_LINK" in
        "")
            # shellcheck disable=SC2086
            rsync $RSYNC_BASE_OPTS --one-file-system \
                --exclude="/dev/*" \
                --exclude="/proc/*" \
                --exclude="/sys/*" \
                --exclude="/run/*" \
                --exclude="/tmp/*" \
                --exclude="/var/tmp/*" \
                --exclude="/mnt/*" \
                --exclude="/media/*" \
                --exclude="/lost+found" \
                / "$DEST_DIR/root/"
            ;;
        *)
            # shellcheck disable=SC2086
            rsync $RSYNC_BASE_OPTS --one-file-system "$ROOT_LINK" \
                --exclude="/dev/*" \
                --exclude="/proc/*" \
                --exclude="/sys/*" \
                --exclude="/run/*" \
                --exclude="/tmp/*" \
                --exclude="/var/tmp/*" \
                --exclude="/mnt/*" \
                --exclude="/media/*" \
                --exclude="/lost+found" \
                / "$DEST_DIR/root/"
            ;;
        esac
        case $? in
        0 | 24)
            log_ok "Root filesystem backed up."
            STATE="BACKUP_BOOT_FS"
            ;;
        *)
            ERR_MSG="rsync failed while backing up /"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    BACKUP_BOOT_FS)
        log_info "Backing up boot filesystem (/boot) via rsync..."
        case "$BOOT_LINK" in
        "")
            rsync -rt --stats -h --delete \
                --exclude="/archiso/*" \
                /boot/ "$DEST_DIR/boot/"
            ;;
        *)
            rsync -rt --stats -h --delete "$BOOT_LINK" \
                --exclude="/archiso/*" \
                /boot/ "$DEST_DIR/boot/"
            ;;
        esac
        case $? in
        0 | 24)
            log_ok "Boot filesystem backed up."
            STATE="FINALIZE_SNAPSHOT"
            ;;
        *)
            ERR_MSG="rsync failed while backing up /boot"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    FINALIZE_SNAPSHOT)
        log_info "Finalizing snapshot $STAMP..."
        rm -f "$INCOMPLETE_MARKER"
        case $? in
        0)
            STATE="ROTATE_SNAPSHOTS"
            ;;
        *)
            ERR_MSG="Failed to remove incomplete marker in $DEST_DIR"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    ROTATE_SNAPSHOTS)
        log_info "Checking snapshot rotation (max: $MAX_SNAPSHOTS)..."
        SNAP_COUNT="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | wc -l)"
        test "$SNAP_COUNT" -gt "$MAX_SNAPSHOTS"
        case $? in
        0)
            REMOVE_COUNT="$((SNAP_COUNT - MAX_SNAPSHOTS))"
            STATE="DELETE_OLDEST_SNAPSHOT"
            ;;
        *)
            STATE="UPDATE_LATEST"
            ;;
        esac
        ;;

    DELETE_OLDEST_SNAPSHOT)
        test "$REMOVE_COUNT" -gt 0
        case $? in
        0)
            OLD_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort | head -n 1)"
            case "$OLD_SNAP" in
            "")
                STATE="UPDATE_LATEST"
                ;;
            *)
                log_warn "Removing old snapshot: $OLD_SNAP"
                rm -rf "$OLD_SNAP"
                case $? in
                0)
                    REMOVE_COUNT="$((REMOVE_COUNT - 1))"
                    ;;
                *)
                    ERR_MSG="Failed to remove old snapshot $OLD_SNAP"
                    EXIT_CODE=1
                    STATE="ERROR"
                    ;;
                esac
                ;;
            esac
            ;;
        *)
            STATE="UPDATE_LATEST"
            ;;
        esac
        ;;

    UPDATE_LATEST)
        log_info "Updating symlink 'latest'..."
        ln -sfn "$DEST_DIR" "$LATEST_LINK"
        case $? in
        0)
            STATE="DONE"
            ;;
        *)
            ERR_MSG="Failed to update symlink $LATEST_LINK"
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
        log_ok "Backup completed: $DEST_DIR"
        EXIT_CODE=0
        STATE="EXIT"
        ;;

    EXIT)
        exit "$EXIT_CODE"
        ;;

    esac
done
