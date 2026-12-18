#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

# --- Configuration ---

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
SNAP_NAME_GLOB='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]'
# Preserve ACLs/xattrs/hardlinks and purge excluded files from existing destinations.
RSYNC_BASE_OPTS="-aAXH --stats -h --delete-excluded"
REQUIRED_TOOLS="rsync findmnt"

# --- Runtime state ---

SCRIPT_DIR=""
STAMP=""
DEST_DIR=""
INCOMPLETE_MARKER=""
REF_SNAP=""
ROOT_LINK=""
BOOT_LINK=""

# --- Functions ---

LoadCommon() {
    SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
    for _common_script in "$SCRIPT_DIR"/common/*.sh; do
        test -f "$_common_script" && . "$_common_script"
    done
}

CheckPreconditions() {
    Required root || return $?
    Required tools "$REQUIRED_TOOLS" || return $?

    # Ensure the backup target is mounted before writing snapshots.
    Log info "Checking /home/data mount..."
    if ! findmnt -rn -M /home/data >/dev/null 2>&1; then
        Log fail "/home/data not mounted."
        return 1
    fi
}

PrepareSnapshot() {
    STAMP="$(date +%Y%m%d_%H%M%S)"
    DEST_DIR="$BACKUP_ROOT/$STAMP"
    INCOMPLETE_MARKER="$DEST_DIR/.incomplete"

    Log info "Creating dirs for $STAMP..."
    if ! mkdir -p "$BACKUP_ROOT" "$DEST_DIR/root" "$DEST_DIR/boot"; then
        Log fail "Cannot create $DEST_DIR."
        return 1
    fi
    # Mark snapshot as in-progress until both / and /boot finish syncing.
    : >"$INCOMPLETE_MARKER"
}

SelectReference() {
    _latest_target=""
    REF_SNAP=""
    ROOT_LINK=""
    BOOT_LINK=""

    test -L "$LATEST_LINK" && _latest_target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    if test -n "$_latest_target"; then
        if test -e "$_latest_target/.incomplete"; then
            Log warn "Latest incomplete; ignored: $_latest_target"
        else
            REF_SNAP="$_latest_target"
        fi
    fi

    # Fall back to the newest complete snapshot if 'latest' is missing or incomplete.
    if test -z "$REF_SNAP"; then
        REF_SNAP="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "$SNAP_NAME_GLOB" \
            2>/dev/null | sort -r | while IFS= read -r _d; do
            test "$_d" = "$DEST_DIR" && continue
            test -e "$_d/.incomplete" && continue
            printf "%s\n" "$_d"
            break
        done)"
    fi

    # Hard-link unchanged files against the reference snapshot to save disk space.
    test -n "$REF_SNAP" && test -d "$REF_SNAP/root" && ROOT_LINK="--link-dest=$REF_SNAP/root"
    test -n "$REF_SNAP" && test -d "$REF_SNAP/boot" && BOOT_LINK="--link-dest=$REF_SNAP/boot"
}

SyncFilesystems() {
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
    0 | 24) Log pass "Backed up /." ;;
    *)
        Log fail "rsync failed on /."
        return 1
        ;;
    esac

    Log info "Backing up /boot..."
    # Omit archive/xattr flags for vfat compatibility and skip large staged rescue ISO files.
    rsync -rt --stats -h --delete ${BOOT_LINK:+"$BOOT_LINK"} \
        --exclude="/archiso/*" \
        /boot/ "$DEST_DIR/boot/"

    case $? in
    0 | 24) Log pass "Backed up /boot." ;;
    *)
        Log fail "rsync failed on /boot."
        return 1
        ;;
    esac
}

FinalizeSnapshot() {
    # Remove marker only after both trees succeeded so partial backups stay ignored.
    Log info "Finalizing $STAMP..."
    if ! rm -f "$INCOMPLETE_MARKER"; then
        Log fail "Cannot remove marker in $DEST_DIR."
        return 1
    fi

    # Prune oldest snapshots to keep total count within MAX_SNAPSHOTS.
    Log info "Rotating snapshots (keep $MAX_SNAPSHOTS)..."
    while true; do
        _old_snap="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
            -name "$SNAP_NAME_GLOB" 2>/dev/null | sort | head -n 1)"
        _snap_count="$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
            -name "$SNAP_NAME_GLOB" 2>/dev/null | wc -l)"

        test "$_snap_count" -gt "$MAX_SNAPSHOTS" || break
        test -z "$_old_snap" && break

        Log warn "Removing old snapshot: $_old_snap"
        if ! rm -rf "$_old_snap"; then
            Log fail "Failed to remove $_old_snap."
            return 1
        fi
    done

    Log info "Updating 'latest' link..."
    if ! ln -sfn "$DEST_DIR" "$LATEST_LINK"; then
        Log fail "Failed to update $LATEST_LINK."
        return 1
    fi

    Log pass "Backup done: $DEST_DIR"
}

Main() {
    LoadCommon || return $?
    CheckPreconditions || return $?
    PrepareSnapshot || return $?
    SelectReference || return $?
    SyncFilesystems || return $?
    FinalizeSnapshot || return $?
}

# --- Execution ---

Main "$@"
exit $?