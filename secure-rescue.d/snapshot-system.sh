#!/bin/sh

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
STAMP="$(date +%Y%m%d_%H%M%S)"
DEST_DIR="$BACKUP_ROOT/$STAMP"
INCOMPLETE_MARKER="$DEST_DIR/.incomplete"
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_BASE_OPTS="-aAXH --stats -h --delete-excluded"
REQUIRED_TOOLS="rsync findmnt"

STATE="CHECK_ROOT"
EXIT_CODE=0
ERR_MSG=""
REF_SNAP=""
ROOT_LINK=""
BOOT_LINK=""
REMAINING_TOOLS=""
CUR_TOOL=""
CUR_PKG=""
SNAP_COUNT=0
REMOVE_COUNT=0
OLD_SNAP=""
PACMAN_OUT=""

log_info()  { printf "\033[1;34m[ INFO ]\033[0m %s\n" "$1"; }
log_ok()    { printf "\033[1;32m[  OK  ]\033[0m %s\n" "$1"; }
log_warn()  { printf "\033[1;33m[ WARN ]\033[0m %s\n" "$1"; }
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
            STATE="CHECK_TARGET_MOUNT"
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
            : > "$INCOMPLETE_MARKER"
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
        if test -L "$LATEST_LINK"; then
            REF_SNAP="$(readlink -f "$LATEST_LINK")"
        fi

        case "$REF_SNAP" in
        "")
            REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' | sort -r | while read -r d; do test -e "$d/.incomplete" || { printf "%s\n" "$d"; break; }; done)"
            ;;
        *)
            if test -e "$REF_SNAP/.incomplete"; then
                REF_SNAP=""
            fi
            ;;
        esac

        if test -n "$REF_SNAP" && test -d "$REF_SNAP/root"; then
            ROOT_LINK="--link-dest=$REF_SNAP/root"
        else
            ROOT_LINK=""
        fi

        if test -n "$REF_SNAP" && test -d "$REF_SNAP/boot"; then
            BOOT_LINK="--link-dest=$REF_SNAP/boot"
        else
            BOOT_LINK=""
        fi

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
        0|24)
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
                --exclude="/archiso/***" \
                /boot/ "$DEST_DIR/boot/"
            ;;
        *)
            rsync -rt --stats -h --delete "$BOOT_LINK" \
                --exclude="/archiso/***" \
                /boot/ "$DEST_DIR/boot/"
            ;;
        esac
        case $? in
        0|24)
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
        SNAP_COUNT="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' | wc -l)"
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
            OLD_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' | sort | head -n 1)"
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
