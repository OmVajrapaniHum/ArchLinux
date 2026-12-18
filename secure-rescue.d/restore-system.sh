#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

# --- Configuration ---

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
SNAP_NAME_GLOB='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]'
# Preserve ACLs/xattrs/hardlinks without updating directory mtimes on restore.
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"
REQUIRED_TOOLS="rsync findmnt"

# --- Runtime state ---

SCRIPT_DIR=""
SNAP_1=""
SNAP_2=""
SNAP_3=""
SNAP_TOTAL=0
LATEST_TARGET=""
SNAP_DIR=""
ROOT_SRC_DIR=""
BOOT_SRC_DIR=""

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

    Log info "Checking $BACKUP_ROOT..."
    if ! test -d "$BACKUP_ROOT"; then
        Log fail "Missing backup dir: $BACKUP_ROOT"
        return 1
    fi
}

SelectSnapshot() {
    _target=""

    # Collect up to MAX_SNAPSHOTS newest valid snapshots, skipping interrupted runs.
    while IFS= read -r _snap_path; do
        test -z "$_snap_path" && continue
        if test -e "$_snap_path/.incomplete"; then
            Log warn "Skipping incomplete: $_snap_path"
            continue
        fi

        SNAP_TOTAL="$((SNAP_TOTAL + 1))"
        case "$SNAP_TOTAL" in
        1) SNAP_1="$_snap_path" ;;
        2) SNAP_2="$_snap_path" ;;
        3) SNAP_3="$_snap_path" ;;
        esac

        test "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS" && break
    done <<EOF
$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "$SNAP_NAME_GLOB" \
    2>/dev/null | sort -r)
EOF

    # Resolve latest symlink only if it points to a complete existing snapshot.
    test -L "$LATEST_LINK" && _target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    if test -n "$_target" && test -d "$_target" && ! test -e "$_target/.incomplete"; then
        LATEST_TARGET="$_target"
    fi

    if test "$SNAP_TOTAL" -le 0; then
        Log fail "No complete snapshots in $BACKUP_ROOT."
        return 1
    fi

    printf "\nAvailable snapshots (newest first):\n"
    test -n "$SNAP_1" && printf "  1) %s\n" "$SNAP_1"
    test -n "$SNAP_2" && printf "  2) %s\n" "$SNAP_2"
    test -n "$SNAP_3" && printf "  3) %s\n" "$SNAP_3"
    test -n "$LATEST_TARGET" && printf "  [Enter] -> latest (%s)\n" "$LATEST_TARGET"

    printf "Select [1-3, Enter for latest]: "
    read -r _sel_choice

    case "$_sel_choice" in
    "") SNAP_DIR="$LATEST_TARGET" ;;
    1) SNAP_DIR="$SNAP_1" ;;
    2) SNAP_DIR="$SNAP_2" ;;
    3) SNAP_DIR="$SNAP_3" ;;
    *)
        Log fail "Invalid choice: '$_sel_choice' (use 1-3 or Enter)."
        return 1
        ;;
    esac

    if test -z "$SNAP_DIR"; then
        Log fail "No valid snapshot or 'latest' target."
        return 1
    fi

    if test -e "$SNAP_DIR/.incomplete"; then
        Log fail "Snapshot incomplete: $SNAP_DIR"
        return 1
    fi

    ROOT_SRC_DIR="$SNAP_DIR/root"
    BOOT_SRC_DIR="$SNAP_DIR/boot"

    if ! test -d "$ROOT_SRC_DIR" || ! test -d "$BOOT_SRC_DIR"; then
        Log fail "Missing root/ or boot/ in: $SNAP_DIR"
        return 1
    fi

    Log pass "Snapshot: $SNAP_DIR"
}

ConfirmRestore() {
    Log warn "Will overwrite / and /boot from: $SNAP_DIR"
    printf "Type 'yes' to continue: "
    read -r _confirm

    if ! test "$_confirm" = "yes"; then
        Log fail "Cancelled."
        return 1
    fi
}

RestoreRoot() {
    Log info "Restoring / from $ROOT_SRC_DIR..."
    # Remove stale temporary resolv.conf files left by network/DNS tools.
    rm -f /etc/.resolv.conf.* 2>/dev/null || true

    # Exclude runtime/virtual mounts, backup storage, and resolv.conf to keep DNS/mounts intact.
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
        # Exit code 24 (vanished source files) is benign on live/runtime trees.
        if test -L /etc/resolv.conf; then
            Log warn "/etc/resolv.conf is symlink; skipped."
        elif test -L "$ROOT_SRC_DIR/etc/resolv.conf" || test -f "$ROOT_SRC_DIR/etc/resolv.conf"; then
            # Restore non-symlink resolv.conf manually since it was excluded from rsync.
            rm -f /etc/resolv.conf 2>/dev/null || true
            cp -a "$ROOT_SRC_DIR/etc/resolv.conf" /etc/resolv.conf
        else
            Log warn "No resolv.conf in snapshot; skipped."
        fi
        Log pass "Restored /."
        ;;
    *)
        Log fail "rsync failed on /."
        return 1
        ;;
    esac
}

RestoreBoot() {
    Log info "Restoring /boot from $BOOT_SRC_DIR..."
    # Omit archive/xattr options for vfat (/boot) compatibility.
    rsync -rt --stats -h "$BOOT_SRC_DIR/" /boot/
    case $? in
    0 | 24) Log pass "Restored /boot." ;;
    *)
        Log fail "rsync failed on /boot."
        return 1
        ;;
    esac

    Log pass "Done. Reboot if needed (systemctl reboot)."
}

Main() {
    LoadCommon || return $?
    CheckPreconditions || return $?
    SelectSnapshot || return $?
    ConfirmRestore || return $?
    RestoreRoot || return $?
    RestoreBoot || return $?
}

# --- Execution ---

Main "$@"
exit $?