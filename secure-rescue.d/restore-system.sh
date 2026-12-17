#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

BACKUP_ROOT="/home/data/backups"
MAX_SNAPSHOTS=3
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"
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

Log info "Checking backup directory $BACKUP_ROOT..."
test -d "$BACKUP_ROOT" || {
    Log error "Backup directory $BACKUP_ROOT does not exist; aborting."
    exit 1
}

SNAP_1=""
SNAP_2=""
SNAP_3=""
SNAP_TOTAL=0

while IFS= read -r _snap_path; do
    [ -z "$_snap_path" ] && continue

    if [ -e "$_snap_path/.incomplete" ]; then
        Log warn "Skipping incomplete snapshot: $_snap_path"
        continue
    fi

    SNAP_TOTAL="$((SNAP_TOTAL + 1))"
    case "$SNAP_TOTAL" in
    1) SNAP_1="$_snap_path" ;;
    2) SNAP_2="$_snap_path" ;;
    3) SNAP_3="$_snap_path" ;;
    esac

    [ "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS" ] && break
done <<EOF
$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r)
EOF

LATEST_TARGET=""
if [ -L "$LATEST_LINK" ]; then
    _target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    if [ -n "$_target" ] && [ -d "$_target" ] && [ ! -e "$_target/.incomplete" ]; then
        LATEST_TARGET="$_target"
    fi
fi

if [ "$SNAP_TOTAL" -le 0 ]; then
    Log error "No complete snapshots found under $BACKUP_ROOT."
    exit 1
fi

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
    Log error "Invalid selection: '$_sel_choice' (expected 1, 2, 3, or Enter)."
    exit 1
    ;;
esac

if [ -z "$SNAP_DIR" ]; then
    Log error "Selected snapshot or valid 'latest' target is not available."
    exit 1
fi

if [ -e "$SNAP_DIR/.incomplete" ]; then
    Log error "Target snapshot is marked incomplete: $SNAP_DIR"
    exit 1
fi

ROOT_SRC_DIR="$SNAP_DIR/root"
BOOT_SRC_DIR="$SNAP_DIR/boot"

if [ ! -d "$ROOT_SRC_DIR" ] || [ ! -d "$BOOT_SRC_DIR" ]; then
    Log error "Missing root/ or boot/ subdirectory in: $SNAP_DIR"
    exit 1
fi
Log ok "Selected snapshot: $SNAP_DIR"

Log warn "Restore will overwrite / and /boot from: $SNAP_DIR"
printf "Type 'yes' to continue: "
read -r _confirm

if [ "$_confirm" != "yes" ]; then
    Log error "Restore cancelled by user."
    exit 1
fi

Log info "Restoring root filesystem (/) from $ROOT_SRC_DIR..."
rm -f /etc/.resolv.conf.* 2>/dev/null || true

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
    if [ -L /etc/resolv.conf ]; then
        Log warn "/etc/resolv.conf is a symlink; skipping."
    elif [ -L "$ROOT_SRC_DIR/etc/resolv.conf" ] || [ -f "$ROOT_SRC_DIR/etc/resolv.conf" ]; then
        rm -f /etc/resolv.conf 2>/dev/null || true
        cp -a "$ROOT_SRC_DIR/etc/resolv.conf" /etc/resolv.conf
    else
        Log warn "No resolv.conf found in snapshot; skipping."
    fi
    Log ok "Root filesystem restored."
    ;;
*)
    Log error "rsync failed while restoring /"
    exit 1
    ;;
esac

Log info "Restoring boot filesystem (/boot) from $BOOT_SRC_DIR..."
rsync -rt --stats -h "$BOOT_SRC_DIR/" /boot/
case $? in
0 | 24) Log ok "Boot filesystem restored." ;;
*)
    Log error "rsync failed while restoring /boot"
    exit 1
    ;;
esac

Log ok "Restore completed. Reboot if needed (systemctl reboot)."
exit 0