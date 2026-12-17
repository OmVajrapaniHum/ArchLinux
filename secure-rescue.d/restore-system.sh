#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
SNAP_NAME_GLOB='[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]'
# Preserve ACLs/xattrs/hardlinks without updating directory mtimes on restore.
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"
REQUIRED_TOOLS="rsync findmnt"

Required root || exit 1
Required tools "$REQUIRED_TOOLS" || exit 1

# --- Backup discovery and snapshot selection ---

Log info "Checking $BACKUP_ROOT..."
test -d "$BACKUP_ROOT" || {
    Log error "Missing backup dir: $BACKUP_ROOT"
    exit 1
}

SNAP_1=""
SNAP_2=""
SNAP_3=""
SNAP_TOTAL=0

# Collect up to MAX_SNAPSHOTS newest valid snapshots, skipping interrupted runs.
while IFS= read -r _snap_path; do
    [ -z "$_snap_path" ] && continue
    [ -e "$_snap_path/.incomplete" ] && {
        Log warn "Skipping incomplete: $_snap_path"
        continue
    }

    SNAP_TOTAL="$((SNAP_TOTAL + 1))"
    case "$SNAP_TOTAL" in
    1) SNAP_1="$_snap_path" ;;
    2) SNAP_2="$_snap_path" ;;
    3) SNAP_3="$_snap_path" ;;
    esac

    [ "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS" ] && break
done <<EOF
$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "$SNAP_NAME_GLOB" \
    2>/dev/null | sort -r)
EOF

LATEST_TARGET=""
_target=""
# Resolve latest symlink only if it points to a complete existing snapshot.
[ -L "$LATEST_LINK" ] && _target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
[ -n "$_target" ] && [ -d "$_target" ] && [ ! -e "$_target/.incomplete" ] && {
    LATEST_TARGET="$_target"
}

[ "$SNAP_TOTAL" -le 0 ] && {
    Log error "No complete snapshots in $BACKUP_ROOT."
    exit 1
}

printf "\nAvailable snapshots (newest first):\n"
[ -n "$SNAP_1" ] && printf "  1) %s\n" "$SNAP_1"
[ -n "$SNAP_2" ] && printf "  2) %s\n" "$SNAP_2"
[ -n "$SNAP_3" ] && printf "  3) %s\n" "$SNAP_3"
[ -n "$LATEST_TARGET" ] && printf "  [Enter] -> latest (%s)\n" "$LATEST_TARGET"

printf "Select [1-3, Enter for latest]: "
read -r _sel_choice

case "$_sel_choice" in
"") SNAP_DIR="$LATEST_TARGET" ;;
1) SNAP_DIR="$SNAP_1" ;;
2) SNAP_DIR="$SNAP_2" ;;
3) SNAP_DIR="$SNAP_3" ;;
*)
    Log error "Invalid choice: '$_sel_choice' (use 1-3 or Enter)."
    exit 1
    ;;
esac

[ -n "$SNAP_DIR" ] || {
    Log error "No valid snapshot or 'latest' target."
    exit 1
}

[ ! -e "$SNAP_DIR/.incomplete" ] || {
    Log error "Snapshot incomplete: $SNAP_DIR"
    exit 1
}

ROOT_SRC_DIR="$SNAP_DIR/root"
BOOT_SRC_DIR="$SNAP_DIR/boot"

[ -d "$ROOT_SRC_DIR" ] && [ -d "$BOOT_SRC_DIR" ] || {
    Log error "Missing root/ or boot/ in: $SNAP_DIR"
    exit 1
}
Log ok "Snapshot: $SNAP_DIR"

# --- Confirmation and filesystem restoration ---

Log warn "Will overwrite / and /boot from: $SNAP_DIR"
printf "Type 'yes' to continue: "
read -r _confirm

[ "$_confirm" = "yes" ] || {
    Log error "Cancelled."
    exit 1
}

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
    [ -L /etc/resolv.conf ] && Log warn "/etc/resolv.conf is symlink; skipped."
    # Restore non-symlink resolv.conf manually since it was excluded from rsync.
    [ ! -L /etc/resolv.conf ] && {
        [ -L "$ROOT_SRC_DIR/etc/resolv.conf" ] || [ -f "$ROOT_SRC_DIR/etc/resolv.conf" ]
    } && {
        rm -f /etc/resolv.conf 2>/dev/null || true
        cp -a "$ROOT_SRC_DIR/etc/resolv.conf" /etc/resolv.conf
    }
    [ ! -L /etc/resolv.conf ] && [ ! -L "$ROOT_SRC_DIR/etc/resolv.conf" ] && \
        [ ! -f "$ROOT_SRC_DIR/etc/resolv.conf" ] && \
        Log warn "No resolv.conf in snapshot; skipped."
    Log ok "Restored /."
    ;;
*)
    Log error "rsync failed on /."
    exit 1
    ;;
esac

Log info "Restoring /boot from $BOOT_SRC_DIR..."
# Omit archive/xattr options for vfat (/boot) compatibility.
rsync -rt --stats -h "$BOOT_SRC_DIR/" /boot/
case $? in
0 | 24) Log ok "Restored /boot." ;;
*)
    Log error "rsync failed on /boot."
    exit 1
    ;;
esac

Log ok "Done. Reboot if needed (systemctl reboot)."
exit 0