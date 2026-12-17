#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0) . "$common_script" ;;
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

log_info "Checking root privileges..."
test "$(id -u)" -eq 0
case $? in
0) ;;
*)
    log_error "Run as root (e.g. sudo $0)"
    exit 1
    ;;
esac

log_info "Checking required tools..."
tools_required "$REQUIRED_TOOLS"
case $? in
0) ;;
*)
    log_error "Missing required tools: $REQUIRED_TOOLS"
    exit 1
    ;;
esac

log_info "Checking target mountpoint /home/data..."
findmnt -rn -M /home/data >/dev/null 2>&1
case $? in
0) ;;
*)
    log_error "Target mountpoint /home/data is not mounted; aborting."
    exit 1
    ;;
esac

log_info "Creating target directories for snapshot $STAMP..."
mkdir -p "$BACKUP_ROOT" "$DEST_DIR/root" "$DEST_DIR/boot"
case $? in
0) : >"$INCOMPLETE_MARKER" ;;
*)
    log_error "Failed to create backup directory $DEST_DIR"
    exit 1
    ;;
esac

REF_SNAP=""
test -L "$LATEST_LINK"
case $? in
0)
    _latest_target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    case "$_latest_target" in
    "") ;;
    *)
        test -e "$_latest_target/.incomplete"
        case $? in
        0) log_warn "Latest snapshot $_latest_target is incomplete; ignoring." ;;
        *) REF_SNAP="$_latest_target" ;;
        esac
        ;;
    esac
    ;;
esac

case "$REF_SNAP" in
"")
    REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r | while IFS= read -r _d; do
        case "$_d" in
        "$DEST_DIR") continue ;;
        esac
        test -e "$_d/.incomplete"
        case $? in
        0) ;;
        *)
            printf "%s\n" "$_d"
            break
            ;;
        esac
    done)"
    ;;
esac

ROOT_LINK=""
BOOT_LINK=""
case "$REF_SNAP" in
"") ;;
*)
    test -d "$REF_SNAP/root"
    case $? in
    0) ROOT_LINK="--link-dest=$REF_SNAP/root" ;;
    esac

    test -d "$REF_SNAP/boot"
    case $? in
    0) BOOT_LINK="--link-dest=$REF_SNAP/boot" ;;
    esac
    ;;
esac

log_info "Backing up root filesystem (/) via rsync..."
case "$ROOT_LINK" in
"")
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
0 | 24) log_ok "Root filesystem backed up." ;;
*)
    log_error "rsync failed while backing up /"
    exit 1
    ;;
esac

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
0 | 24) log_ok "Boot filesystem backed up." ;;
*)
    log_error "rsync failed while backing up /boot"
    exit 1
    ;;
esac

log_info "Finalizing snapshot $STAMP..."
rm -f "$INCOMPLETE_MARKER"
case $? in
0) ;;
*)
    log_error "Failed to remove incomplete marker in $DEST_DIR"
    exit 1
    ;;
esac

log_info "Checking snapshot rotation (max: $MAX_SNAPSHOTS)..."
while true; do
    _old_snap="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort | head -n 1)"
    _snap_count="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | wc -l)"

    test "$_snap_count" -gt "$MAX_SNAPSHOTS"
    case $? in
    0) ;;
    *) break ;;
    esac

    case "$_old_snap" in
    "") break ;;
    esac

    log_warn "Removing old snapshot: $_old_snap"
    rm -rf "$_old_snap"
    case $? in
    0) ;;
    *)
        log_error "Failed to remove old snapshot $_old_snap"
        exit 1
        ;;
    esac
done

log_info "Updating symlink 'latest'..."
ln -sfn "$DEST_DIR" "$LATEST_LINK"
case $? in
0) ;;
*)
    log_error "Failed to update symlink $LATEST_LINK"
    exit 1
    ;;
esac

log_ok "Backup completed: $DEST_DIR"
exit 0