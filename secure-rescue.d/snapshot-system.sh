#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
STAMP="$(date +%Y%m%d_%H%M%S)"
DEST_DIR="$BACKUP_ROOT/$STAMP"
INCOMPLETE_MARKER="$DEST_DIR/.incomplete"
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_BASE_OPTS="-aAXH --stats -h --delete-excluded"
REQUIRED_TOOLS="rsync findmnt"

Log info "Checking root privileges..."
if [ "$(id -u)" -ne 0 ]; then
    Log error "Run as root (e.g. sudo $0)"
    exit 1
fi

Log info "Checking required tools..."
tools_required "$REQUIRED_TOOLS" || {
    Log error "Missing required tools: $REQUIRED_TOOLS"
    exit 1
}

Log info "Checking target mountpoint /home/data..."
findmnt -rn -M /home/data >/dev/null 2>&1 || {
    Log error "Target mountpoint /home/data is not mounted; aborting."
    exit 1
}

Log info "Creating target directories for snapshot $STAMP..."
mkdir -p "$BACKUP_ROOT" "$DEST_DIR/root" "$DEST_DIR/boot" || {
    Log error "Failed to create backup directory $DEST_DIR"
    exit 1
}
: >"$INCOMPLETE_MARKER"

REF_SNAP=""
if [ -L "$LATEST_LINK" ]; then
    _latest_target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    if [ -n "$_latest_target" ]; then
        if [ -e "$_latest_target/.incomplete" ]; then
            Log warn "Latest snapshot $_latest_target is incomplete; ignoring."
        else
            REF_SNAP="$_latest_target"
        fi
    fi
fi

if [ -z "$REF_SNAP" ]; then
    REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r | while IFS= read -r _d; do
        [ "$_d" = "$DEST_DIR" ] && continue
        [ -e "$_d/.incomplete" ] && continue
        printf "%s\n" "$_d"
        break
    done)"
fi

ROOT_LINK=""
BOOT_LINK=""
if [ -n "$REF_SNAP" ]; then
    [ -d "$REF_SNAP/root" ] && ROOT_LINK="--link-dest=$REF_SNAP/root"
    [ -d "$REF_SNAP/boot" ] && BOOT_LINK="--link-dest=$REF_SNAP/boot"
fi

Log info "Backing up root filesystem (/) via rsync..."
rsync $RSYNC_BASE_OPTS --one-file-system ${ROOT_LINK:+"$ROOT_LINK"} \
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

case $? in
0 | 24) Log ok "Root filesystem backed up." ;;
*)
    Log error "rsync failed while backing up /"
    exit 1
    ;;
esac

Log info "Backing up boot filesystem (/boot) via rsync..."
rsync -rt --stats -h --delete ${BOOT_LINK:+"$BOOT_LINK"} \
    --exclude="/archiso/*" \
    /boot/ "$DEST_DIR/boot/"

case $? in
0 | 24) Log ok "Boot filesystem backed up." ;;
*)
    Log error "rsync failed while backing up /boot"
    exit 1
    ;;
esac

Log info "Finalizing snapshot $STAMP..."
rm -f "$INCOMPLETE_MARKER" || {
    Log error "Failed to remove incomplete marker in $DEST_DIR"
    exit 1
}

Log info "Checking snapshot rotation (max: $MAX_SNAPSHOTS)..."
while true; do
    _old_snap="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort | head -n 1)"
    _snap_count="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | wc -l)"

    [ "$_snap_count" -gt "$MAX_SNAPSHOTS" ] || break
    [ -z "$_old_snap" ] && break

    Log warn "Removing old snapshot: $_old_snap"
    rm -rf "$_old_snap" || {
        Log error "Failed to remove old snapshot $_old_snap"
        exit 1
    }
done

Log info "Updating symlink 'latest'..."
ln -sfn "$DEST_DIR" "$LATEST_LINK" || {
    Log error "Failed to update symlink $LATEST_LINK"
    exit 1
}

Log ok "Backup completed: $DEST_DIR"
exit 0