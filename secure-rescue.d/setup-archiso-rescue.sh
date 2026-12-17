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

# Clean up loop mounts and temporary files regardless of exit path.
# shellcheck disable=SC2329
cleanup() {
    [ -n "$MOUNT_TMP" ] && {
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    }
    [ -n "$WORK_DIR" ] && rm -rf "$WORK_DIR"
}

trap cleanup EXIT INT TERM

Required root || exit 1
Required tools "$REQUIRED_TOOLS" || exit 1

# --- Boot partition metadata and staging directories ---

Log info "Checking /boot UUID and fs..."
BOOT_UUID="$(findmnt -no UUID /boot || true)"
[ -n "$BOOT_UUID" ] || {
    Log error "Missing UUID for /boot."
    exit 1
}

BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
# Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat.
case "$BOOT_FSTYPE" in
vfat) PATH_PREFIX="" ;;
*) PATH_PREFIX="/boot" ;;
esac
Log ok "Boot ready (uuid=$BOOT_UUID, fstype=${BOOT_FSTYPE:-unknown}, prefix=${PATH_PREFIX:-/})."

Log info "Preparing temp dirs..."
WORK_DIR="$(mktemp -d /tmp/archiso_XXXXXX)" || {
    Log error "Cannot create temp dir."
    exit 1
}

MOUNT_TMP="$WORK_DIR/mnt"
mkdir -p "$TARGET_DIR" "$MOUNT_TMP" || {
    Log error "Cannot create target/mount dirs."
    exit 1
}

# --- Checksum lookup and ISO download ---

Log info "Fetching $SUMS_NAME..."
curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME" || {
    Log error "Fetch failed: $SUMS_NAME"
    exit 1
}
Log ok "Fetched $SUMS_NAME."

EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
[ -n "$EXPECTED_HASH" ] || {
    Log error "No checksum for $ISO_NAME in$SUMS_NAME."
    exit 1
}

_need_download="yes"
LOCAL_HASH=""
[ ! -f "$LOCAL_ISO" ] && Log warn "No local ISO; download needed."
[ -f "$LOCAL_ISO" ] && Log info "Checking local ISO hash..."
# Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors.
[ -f "$LOCAL_ISO" ] && LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
[ -f "$LOCAL_ISO" ] && [ "$LOCAL_HASH" = "$EXPECTED_HASH" ] && {
    Log ok "ISO up to date; skipping download."
    _need_download="no"
}
[ -f "$LOCAL_ISO" ] && [ "$LOCAL_HASH" != "$EXPECTED_HASH" ] && {
    Log warn "ISO hash mismatch; download needed."
}

[ "$_need_download" = "yes" ] && {
    CURL_PROGRESS_OPTS="-sS"
    # Show progress bar only on interactive terminals to keep logs clean.
    test -t 1 && CURL_PROGRESS_OPTS="--progress-bar"

    Log info "Downloading $ISO_NAME..."
    curl -fL --retry 3 $CURL_PROGRESS_OPTS -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME" || {
        Log error "Download failed: $ISO_NAME"
        exit 1
    }
    Log ok "Downloaded $ISO_NAME."

    Log info "Verifying SHA-256..."
    printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c - \
        >/dev/null 2>&1 || {
        Log error "SHA-256 mismatch: $ISO_NAME"
        exit 1
    }
    Log ok "SHA-256 verified."

    Log info "Installing ISO to $LOCAL_ISO..."
    cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO" || {
        Log error "Copy failed: $LOCAL_ISO"
        exit 1
    }
    Log ok "Installed $LOCAL_ISO."
}

# --- Kernel/initramfs extraction and bootloader entry ---

Log info "Reading ISO label..."
# Required for the archisolabel kernel parameter in the bootloader entry.
ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
[ -n "$ISO_LABEL" ] || {
    Log error "Missing LABEL on $LOCAL_ISO."
    exit 1
}
Log ok "ISO label: $ISO_LABEL"

Log info "Mounting ISO on $MOUNT_TMP..."
mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP" || {
    Log error "Loop mount failed: $LOCAL_ISO"
    exit 1
}

# Stage kernel and initramfs outside the ISO so systemd-boot can load them directly.
for _img_name in vmlinuz-linux initramfs-linux.img; do
    Log info "Copying $_img_name..."
    cp -f "$MOUNT_TMP/arch/boot/x86_64/$_img_name" "$TARGET_DIR/$_img_name" || {
        Log error "Copy failed: $_img_name"
        exit 1
    }
done
Log ok "Kernel & initramfs updated."

Log info "Unmounting ISO..."
umount "$MOUNT_TMP" 2>/dev/null || true

Log info "Writing $ENTRY_FILE..."