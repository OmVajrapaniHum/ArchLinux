#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2086,SC2319

# --- Configuration ---

MIRROR_BASE="https://geo.mirror.pkgbuild.com/iso/latest"
ISO_NAME="archlinux-x86_64.iso"
SUMS_NAME="sha256sums.txt"
TARGET_DIR="/boot/archiso"
LOCAL_ISO="$TARGET_DIR/$ISO_NAME"
ENTRY_FILE="/boot/loader/entries/archiso.conf"
REQUIRED_TOOLS="curl sha256sum blkid findmnt mount umount awk mktemp"

# --- Runtime state ---

SCRIPT_DIR=""
WORK_DIR=""
MOUNT_TMP=""
BOOT_UUID=""
BOOT_FSTYPE=""
PATH_PREFIX=""
EXPECTED_HASH=""
LOCAL_HASH=""
CURL_PROGRESS_OPTS=""
ISO_LABEL=""

# --- Functions ---

# Clean up loop mounts and temporary files regardless of exit path.
# shellcheck disable=SC2329
Cleanup() {
    if test -n "$MOUNT_TMP"; then
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    fi
    test -n "$WORK_DIR" && rm -rf "$WORK_DIR"
}

LoadCommon() {
    SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
    for _common_script in "$SCRIPT_DIR"/common/*.sh; do
        test -f "$_common_script" && . "$_common_script"
    done
}

CheckPreconditions() {
    Required root || return $?
    Required tools "$REQUIRED_TOOLS" || return $?
}

PrepareBootAndDirs() {
    Log info "Checking /boot UUID and fs..."
    BOOT_UUID="$(findmnt -no UUID /boot || true)"
    if ! test -n "$BOOT_UUID"; then
        Log fail "Missing UUID for /boot."
        return 1
    fi

    BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
    # Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat.
    case "$BOOT_FSTYPE" in
    vfat) PATH_PREFIX="" ;;
    *) PATH_PREFIX="/boot" ;;
    esac
    Log pass "Boot ready (uuid=$BOOT_UUID, fstype=${BOOT_FSTYPE:-unknown}, prefix=${PATH_PREFIX:-/})."

    Log info "Preparing temp dirs..."
    WORK_DIR="$(mktemp -d /tmp/archiso_XXXXXX)" || {
        Log fail "Cannot create temp dir."
        return 1
    }

    MOUNT_TMP="$WORK_DIR/mnt"
    if ! mkdir -p "$TARGET_DIR" "$MOUNT_TMP"; then
        Log fail "Cannot create target/mount dirs."
        return 1
    fi
}

FetchAndVerifyIso() {
    _need_download="yes"

    Log info "Fetching $SUMS_NAME..."
    if ! curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"; then
        Log fail "Fetch failed: $SUMS_NAME"
        return 1
    fi
    Log pass "Fetched $SUMS_NAME."

    EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
    if ! test -n "$EXPECTED_HASH"; then
        Log fail "No checksum for $ISO_NAME in $SUMS_NAME."
        return 1
    fi

    if test -f "$LOCAL_ISO"; then
        Log info "Checking local ISO hash..."
        # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors.
        LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
        if test "$LOCAL_HASH" = "$EXPECTED_HASH"; then
            Log pass "ISO up to date; skipping download."
            _need_download="no"
        else
            Log warn "ISO hash mismatch; download needed."
        fi
    else
        Log warn "No local ISO; download needed."
    fi

    if test "$_need_download" = "yes"; then
        CURL_PROGRESS_OPTS="-sS"
        # Show progress bar only on interactive terminals to keep logs clean.
        test -t 1 && CURL_PROGRESS_OPTS="--progress-bar"

        Log info "Downloading $ISO_NAME..."
        if ! curl -fL --retry 3 $CURL_PROGRESS_OPTS -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"; then
            Log fail "Download failed: $ISO_NAME"
            return 1
        fi
        Log pass "Downloaded $ISO_NAME."

        Log info "Verifying SHA-256..."
        if ! printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c - >/dev/null 2>&1; then
            Log fail "SHA-256 mismatch: $ISO_NAME"
            return 1
        fi
        Log pass "SHA-256 verified."

        Log info "Installing ISO to $LOCAL_ISO..."
        if ! cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"; then
            Log fail "Copy failed: $LOCAL_ISO"
            return 1
        fi
        Log pass "Installed $LOCAL_ISO."
    fi
}

StageKernelAndEntry() {
    Log info "Reading ISO label..."
    # Required for the archisolabel kernel parameter in the bootloader entry.
    ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
    if ! test -n "$ISO_LABEL"; then
        Log fail "Missing LABEL on $LOCAL_ISO."
        return 1
    fi
    Log pass "ISO label: $ISO_LABEL"

    Log info "Mounting ISO on $MOUNT_TMP..."
    if ! mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP"; then
        Log fail "Loop mount failed: $LOCAL_ISO"
        return 1
    fi

    # Stage kernel and initramfs outside the ISO so systemd-boot can load them directly.
    for _img_name in vmlinuz-linux initramfs-linux.img; do
        Log info "Copying $_img_name..."
        if ! cp -f "$MOUNT_TMP/arch/boot/x86_64/$_img_name" "$TARGET_DIR/$_img_name"; then
            Log fail "Copy failed: $_img_name"
            return 1
        fi
    done
    Log pass "Kernel & initramfs updated."

    Log info "Unmounting ISO..."
    umount "$MOUNT_TMP" 2>/dev/null || true

    Log info "Writing $ENTRY_FILE..."
}

Main() {
    trap Cleanup EXIT INT TERM
    LoadCommon || return $?
    CheckPreconditions || return $?
    PrepareBootAndDirs || return $?
    FetchAndVerifyIso || return $?
    StageKernelAndEntry || return $?
}

# --- Execution ---

Main "$@"
exit $?