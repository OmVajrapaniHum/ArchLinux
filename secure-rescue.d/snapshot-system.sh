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
SNAP_NAME_GLOB='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]'
# Preserve ACLs/xattrs/hardlinks and purge excluded files from existing destinations.
RSYNC_BASE_OPTS="-aAXH --stats -h --delete-excluded"
REQUIRED_TOOLS="rsync findmnt"

Required root || exit 1
Required tools "$REQUIRED_TOOLS" || exit 1

# --- Pre-flight and snapshot directory setup ---

# Ensure the backup target is mounted before writing snapshots.
Log info "Checking /home/data mount..."
findmnt -rn -M /home/data >/dev/null 2>&1 || {
    Log error "/home/data not mounted."
    exit 1
}

Log info "Creating dirs for $STAMP..."
mkdir -p "$BACKUP_ROOT" "$DEST_DIR/root" "$DEST_DIR/boot" || {
    Log error "Cannot create $DEST_DIR."
    exit 1
}
# Mark snapshot as in-progress until both / and /boot finish syncing.
: >"$INCOMPLETE_MARKER"

# --- Reference snapshot selection for hard-linking ---

REF_SNAP=""
_latest_target=""
[ -L "$LATEST_LINK" ] && _latest_target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
[ -n "$_latest_target" ] && [ -e "$_latest_target/.incomplete" ] && {
    Log warn "Latest incomplete; ignored: $_latest_target"
}
[ -n "$_latest_target" ] && [ ! -e "$_latest_target/.incomplete" ] && {
    REF_SNAP="$_latest_target"
}

# Fall back to the newest complete snapshot if 'latest' is missing or incomplete.
[ -z "$REF_SNAP" ] && {
    REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "$SNAP_NAME_GLOB" \
        2>/dev/null | sort -r | while IFS= read -r _d; do
        [ "$_d" = "$DEST_DIR" ] && continue
        [ -e "$_d/.incomplete" ] && continue
        printf "%s\n" "$_d"
        break
    done)"
}

ROOT_LINK=""
BOOT_LINK=""
# Hard-link unchanged files against the reference snapshot to save disk space.
[ -n "$REF_SNAP" ] && [ -d "$REF_SNAP/root" ] && ROOT_LINK="--link-dest=$REF_SNAP/root"
[ -n "$REF_SNAP" ] && [ -d "$REF_SNAP/boot" ] && BOOT_LINK="--link-dest=$REF_SNAP/boot"

# --- Filesystem synchronization ---

Log info "Backing up /..."
# --one-file-system keeps /home and /home/data out of the root snapshot.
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
0 | 24) Log ok "Backed up /." ;;
*)
    Log error "rsync failed on /."
    exit 1
    ;;
esac

Log info "Backing up /boot..."
# Omit archive/xattr flags for vfat compatibility and skip large staged rescue ISO files.
rsync -rt --stats -h --delete ${BOOT_LINK:+"$BOOT_LINK"} \
    --exclude="/archiso/*" \
    /boot/ "$DEST_DIR/boot/"

case $? in
0 | 24) Log ok "Backed up /boot." ;;
*)
    Log error "rsync failed on /boot."
    exit 1
    ;;
esac

# --- Finalization, rotation, and symlink update ---

# Remove marker only after both trees succeeded so partial backups stay ignored.
Log info "Finalizing $STAMP..."
rm -f "$INCOMPLETE_MARKER" || {
    Log error "Cannot remove marker in $DEST_DIR."
    exit 1
}

# Prune oldest snapshots to keep total count within MAX_SNAPSHOTS.
Log info "Rotating snapshots (keep $MAX_SNAPSHOTS)..."
while true; do
    _old_snap="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
        -name "$SNAP_NAME_GLOB" 2>/dev/null | sort | head -n 1)"
    _snap_count="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
        -name "$SNAP_NAME_GLOB" 2>/dev/null | wc -l)"

    [ "$_snap_count" -gt "$MAX_SNAPSHOTS" ] || break
    [ -z "$_old_snap" ] && break

    Log warn "Removing old snapshot: $_old_snap"
    rm -rf "$_old_snap" || {
        Log error "Failed to remove $_old_snap."
        exit 1
    }
done

Log info "Updating 'latest' link..."
ln -sfn "$DEST_DIR" "$LATEST_LINK" || {
    Log error "Failed to update $LATEST_LINK."
    exit 1
}

Log ok "Backup done: $DEST_DIR"
exit 0