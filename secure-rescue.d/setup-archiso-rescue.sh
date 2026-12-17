#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0) . "$common_script" ;;
    esac
done

MIRROR_BASE="https://geo.mirror.pkgbuild.com/iso/latest"
ISO_NAME="archlinux-x86_64.iso"
SUMS_NAME="sha256sums.txt"
TARGET_DIR="/boot/archiso"
LOCAL_ISO="$TARGET_DIR/$ISO_NAME"
ENTRY_FILE="/boot/loader/entries/archiso.conf"
REQUIRED_TOOLS="curl sha256sum blkid findmnt mount umount awk mktemp"

WORK_DIR=""
MOUNT_TMP=""

# shellcheck disable=SC2329
cleanup() {
    case "$MOUNT_TMP" in
    "") ;;
    *)
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
        ;;
    esac

    case "$WORK_DIR" in
    "") ;;
    *) rm -rf "$WORK_DIR" ;;
    esac
}

trap cleanup EXIT INT TERM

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

log_info "Detecting /boot UUID and filesystem..."
BOOT_UUID="$(findmnt -no UUID /boot || true)"
case "$BOOT_UUID" in
"")
    log_error "Could not determine UUID for /boot"
    exit 1
    ;;
esac

BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
# Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat
case "$BOOT_FSTYPE" in
vfat) PATH_PREFIX="" ;;
*) PATH_PREFIX="/boot" ;;
esac
log_ok "Boot device ready (uuid=$BOOT_UUID, fstype=${BOOT_FSTYPE:-unknown}, prefix=${PATH_PREFIX:-/})."

log_info "Preparing temporary work and mount directories..."
WORK_DIR="$(mktemp -d /tmp/archiso_XXXXXX)"
case $? in
0) ;;
*)
    log_error "Failed to create temporary work directory"
    exit 1
    ;;
esac

MOUNT_TMP="$WORK_DIR/mnt"
mkdir -p "$TARGET_DIR" "$MOUNT_TMP"
case $? in
0) ;;
*)
    log_error "Failed to create target or mount directories"
    exit 1
    ;;
esac

log_info "Fetching $SUMS_NAME..."
curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"
case $? in
0) log_ok "Fetched $SUMS_NAME." ;;
*)
    log_error "Failed to fetch $SUMS_NAME"
    exit 1
    ;;
esac

EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
case "$EXPECTED_HASH" in
"")
    log_error "No checksum entry found for $ISO_NAME in $SUMS_NAME"
    exit 1
    ;;
esac

_need_download="yes"
test -f "$LOCAL_ISO"
case $? in
0)
    log_info "Verifying existing local ISO checksum..."
    # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
    LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
    case "$LOCAL_HASH" in
    "$EXPECTED_HASH")
        log_ok "Local ISO is up to date; skipping download."
        _need_download="no"
        ;;
    *) log_warn "Local ISO hash differs; download required." ;;
    esac
    ;;
*) log_warn "No local ISO present; download required." ;;
esac

case "$_need_download" in
yes)
    CURL_PROGRESS_OPTS="-sS"
    test -t 1
    case $? in
    0) CURL_PROGRESS_OPTS="--progress-bar" ;;
    esac

    log_info "Downloading $ISO_NAME..."
    curl -fL --retry 3 $CURL_PROGRESS_OPTS -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"
    case $? in
    0) log_ok "Downloaded $ISO_NAME." ;;
    *)
        log_error "Failed to download $ISO_NAME"
        exit 1
        ;;
    esac

    log_info "Verifying SHA-256 checksum for $ISO_NAME..."
    printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c - >/dev/null 2>&1
    case $? in
    0) log_ok "SHA-256 checksum verified." ;;
    *)
        log_error "SHA-256 verification failed for $ISO_NAME"
        exit 1
        ;;
    esac

    log_info "Installing ISO to $LOCAL_ISO..."
    cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"
    case $? in
    0) log_ok "Installed $LOCAL_ISO." ;;
    *)
        log_error "Failed to copy verified ISO to $LOCAL_ISO"
        exit 1
        ;;
    esac
    ;;
esac

log_info "Reading ISO volume label..."
ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
case "$ISO_LABEL" in
"")
    log_error "Could not determine LABEL for $LOCAL_ISO"
    exit 1
    ;;
esac
log_ok "Detected ISO label: $ISO_LABEL"

log_info "Mounting $LOCAL_ISO on $MOUNT_TMP..."
mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP"
case $? in
0) ;;
*)
    log_error "Failed to loop-mount $LOCAL_ISO"
    exit 1
    ;;
esac

log_info "Copying vmlinuz-linux to $TARGET_DIR..."
cp -f "$MOUNT_TMP/arch/boot/x86_64/vmlinuz-linux" "$TARGET_DIR/vmlinuz-linux"
case $? in
0) ;;
*)
    log_error "Failed to copy vmlinuz-linux from ISO"
    exit 1
    ;;
esac

log_info "Copying initramfs-linux.img to $TARGET_DIR..."
cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img"
case $? in
0) log_ok "Kernel and initramfs updated in $TARGET_DIR." ;;
*)
    log_error "Failed to copy initramfs-linux.img from ISO"
    exit 1
    ;;
esac

log_info "Unmounting ISO..."
umount "$MOUNT_TMP" 2>/dev/null || true

log_info "Writing systemd-boot entry $ENTRY_FILE..."
mkdir -p "$(dirname -- "$ENTRY_FILE")"
cat <<EOF >"$ENTRY_FILE"
title   Arch Linux Rescue (archiso)
linux   ${PATH_PREFIX}/archiso/vmlinuz-linux
initrd  ${PATH_PREFIX}/archiso/initramfs-linux.img
options archisolabel=${ISO_LABEL} img_dev=/dev/disk/by-uuid/${BOOT_UUID} img_loop=${PATH_PREFIX}/archiso/${ISO_NAME} copytoram
EOF
case $? in
0) ;;
*)
    log_error "Failed to write $ENTRY_FILE"
    exit 1
    ;;
esac

log_ok "Updated $ENTRY_FILE (label=$ISO_LABEL, uuid=$BOOT_UUID, prefix=${PATH_PREFIX:-/})"
exit 0