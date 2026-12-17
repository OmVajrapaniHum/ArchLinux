#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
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
    if [ -n "$MOUNT_TMP" ]; then
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    fi
    [ -n "$WORK_DIR" ] && rm -rf "$WORK_DIR"
}

trap cleanup EXIT INT TERM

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

Log info "Detecting /boot UUID and filesystem..."
BOOT_UUID="$(findmnt -no UUID /boot || true)"
if [ -z "$BOOT_UUID" ]; then
    Log error "Could not determine UUID for /boot"
    exit 1
fi

BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
# Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat
case "$BOOT_FSTYPE" in
vfat) PATH_PREFIX="" ;;
*) PATH_PREFIX="/boot" ;;
esac
Log ok "Boot device ready (uuid=$BOOT_UUID, fstype=${BOOT_FSTYPE:-unknown}, prefix=${PATH_PREFIX:-/})."

Log info "Preparing temporary work and mount directories..."
WORK_DIR="$(mktemp -d /tmp/archiso_XXXXXX)" || {
    Log error "Failed to create temporary work directory"
    exit 1
}

MOUNT_TMP="$WORK_DIR/mnt"
mkdir -p "$TARGET_DIR" "$MOUNT_TMP" || {
    Log error "Failed to create target or mount directories"
    exit 1
}

Log info "Fetching $SUMS_NAME..."
curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME" || {
    Log error "Failed to fetch $SUMS_NAME"
    exit 1
}
Log ok "Fetched $SUMS_NAME."

EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
if [ -z "$EXPECTED_HASH" ]; then
    Log error "No checksum entry found for $ISO_NAME in $SUMS_NAME"
    exit 1
fi

_need_download="yes"
if [ -f "$LOCAL_ISO" ]; then
    Log info "Verifying existing local ISO checksum..."
    # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
    LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
    if [ "$LOCAL_HASH" = "$EXPECTED_HASH" ]; then
        Log ok "Local ISO is up to date; skipping download."
        _need_download="no"
    else
        Log warn "Local ISO hash differs; download required."
    fi
else
    Log warn "No local ISO present; download required."
fi

if [ "$_need_download" = "yes" ]; then
    CURL_PROGRESS_OPTS="-sS"
    test -t 1 && CURL_PROGRESS_OPTS="--progress-bar"

    Log info "Downloading $ISO_NAME..."
    curl -fL --retry 3 $CURL_PROGRESS_OPTS -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME" || {
        Log error "Failed to download $ISO_NAME"
        exit 1
    }
    Log ok "Downloaded $ISO_NAME."

    Log info "Verifying SHA-256 checksum for $ISO_NAME..."
    printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c - >/dev/null 2>&1 || {
        Log error "SHA-256 verification failed for $ISO_NAME"
        exit 1
    }
    Log ok "SHA-256 checksum verified."

    Log info "Installing ISO to $LOCAL_ISO..."
    cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO" || {
        Log error "Failed to copy verified ISO to $LOCAL_ISO"
        exit 1
    }
    Log ok "Installed $LOCAL_ISO."
fi

Log info "Reading ISO volume label..."
ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
if [ -z "$ISO_LABEL" ]; then
    Log error "Could not determine LABEL for $LOCAL_ISO"
    exit 1
fi
Log ok "Detected ISO label: $ISO_LABEL"

Log info "Mounting $LOCAL_ISO on $MOUNT_TMP..."
mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP" || {
    Log error "Failed to loop-mount $LOCAL_ISO"
    exit 1
}

Log info "Copying vmlinuz-linux to $TARGET_DIR..."
cp -f "$MOUNT_TMP/arch/boot/x86_64/vmlinuz-linux" "$TARGET_DIR/vmlinuz-linux" || {
    Log error "Failed to copy vmlinuz-linux from ISO"
    exit 1
}

Log info "Copying initramfs-linux.img to $TARGET_DIR..."
cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img" || {
    Log error "Failed to copy initramfs-linux.img from ISO"
    exit 1
}
Log ok "Kernel and initramfs updated in $TARGET_DIR."

Log info "Unmounting ISO..."
umount "$MOUNT_TMP" 2>/dev/null || true

Log info "Writing systemd-boot entry $ENTRY_FILE..."
mkdir -p "$(dirname -- "$ENTRY_FILE")"
cat <<EOF >"$ENTRY_FILE" || {
title   Arch Linux Rescue (archiso)
linux   ${PATH_PREFIX}/archiso/vmlinuz-linux
initrd  ${PATH_PREFIX}/archiso/initramfs-linux.img
options archisolabel=${ISO_LABEL} img_dev=/dev/disk/by-uuid/${BOOT_UUID} img_loop=${PATH_PREFIX}/archiso/${ISO_NAME} copytoram
EOF
    Log error "Failed to write $ENTRY_FILE"
    exit 1
}

Log ok "Updated $ENTRY_FILE (label=$ISO_LABEL, uuid=$BOOT_UUID, prefix=${PATH_PREFIX:-/})"
exit 0