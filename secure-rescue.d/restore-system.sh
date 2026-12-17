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
LATEST_LINK="$BACKUP_ROOT/latest"
RSYNC_RESTORE_OPTS="-aAXH --stats -h --delete --omit-dir-times"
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

log_info "Checking backup directory $BACKUP_ROOT..."
test -d "$BACKUP_ROOT"
case $? in
0) ;;
*)
    log_error "Backup directory $BACKUP_ROOT does not exist; aborting."
    exit 1
    ;;
esac

SNAP_1=""
SNAP_2=""
SNAP_3=""
SNAP_TOTAL=0

while IFS= read -r _snap_path; do
    case "$_snap_path" in
    "") continue ;;
    esac

    test -e "$_snap_path/.incomplete"
    case $? in
    0)
        log_warn "Skipping incomplete snapshot: $_snap_path"
        continue
        ;;
    esac

    SNAP_TOTAL="$((SNAP_TOTAL + 1))"
    case "$SNAP_TOTAL" in
    1) SNAP_1="$_snap_path" ;;
    2) SNAP_2="$_snap_path" ;;
    3) SNAP_3="$_snap_path" ;;
    esac

    test "$SNAP_TOTAL" -ge "$MAX_SNAPSHOTS"
    case $? in
    0) break ;;
    esac
done <<EOF
$(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]' 2>/dev/null | sort -r)
EOF

LATEST_TARGET=""
test -L "$LATEST_LINK"
case $? in
0)
    _target="$(readlink -f "$LATEST_LINK" 2>/dev/null || true)"
    case "$_target" in
    "") ;;
    *)
        test -d "$_target" && test ! -e "$_target/.incomplete"
        case $? in
        0) LATEST_TARGET="$_target" ;;
        esac
        ;;
    esac
    ;;
esac

test "$SNAP_TOTAL" -gt 0
case $? in
0) ;;
*)
    log_error "No complete snapshots found under $BACKUP_ROOT."
    exit 1
    ;;
esac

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
read -r _sel_choice

case "$_sel_choice" in
"") SNAP_DIR="$LATEST_TARGET" ;;
1) SNAP_DIR="$SNAP_1" ;;
2) SNAP_DIR="$SNAP_2" ;;
3) SNAP_DIR="$SNAP_3" ;;
*)
    log_error "Invalid selection: '$_sel_choice' (expected 1, 2, 3, or Enter)."
    exit 1
    ;;
esac

case "$SNAP_DIR" in
"")
    log_error "Selected snapshot or valid 'latest' target is not available."
    exit 1
    ;;
esac

test ! -e "$SNAP_DIR/.incomplete"
case $? in
0) ;;
*)
    log_error "Target snapshot is marked incomplete: $SNAP_DIR"
    exit 1
    ;;
esac

ROOT_SRC_DIR="$SNAP_DIR/root"
BOOT_SRC_DIR="$SNAP_DIR/boot"

test -d "$ROOT_SRC_DIR" && test -d "$BOOT_SRC_DIR"
case $? in
0) log_ok "Selected snapshot: $SNAP_DIR" ;;
*)
    log_error "Missing root/ or boot/ subdirectory in: $SNAP_DIR"
    exit 1
    ;;
esac

log_warn "Restore will overwrite / and /boot from: $SNAP_DIR"
printf "Type 'yes' to continue: "
read -r _confirm

case "$_confirm" in
yes) ;;
*)
    log_error "Restore cancelled by user."
    exit 1
    ;;
esac

log_info "Restoring root filesystem (/) from $ROOT_SRC_DIR..."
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
    ;;
*)
    log_error "rsync failed while restoring /"
    exit 1
    ;;
esac

log_info "Restoring boot filesystem (/boot) from $BOOT_SRC_DIR..."
rsync -rt --stats -h "$BOOT_SRC_DIR/" /boot/
case $? in
0 | 24) log_ok "Boot filesystem restored." ;;
*)
    log_error "rsync failed while restoring /boot"
    exit 1
    ;;
esac

log_ok "Restore completed. Reboot if needed (systemctl reboot)."
exit 0