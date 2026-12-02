#!/bin/sh
set -eu

MIRROR_BASE="https://geo.mirror.pkgbuild.com/iso/latest"
ISO_NAME="archlinux-x86_64.iso"
SUMS_NAME="sha256sums.txt"
TARGET_DIR="/boot/archiso"
LOCAL_ISO="$TARGET_DIR/$ISO_NAME"
ENTRY_FILE="/boot/loader/entries/archiso.conf"

# Central FSM state and resource tracking across transitions and cleanup
STATE="CHECK_ROOT"
EXIT_CODE=0
ERR_MSG=""
WORK_DIR=""
MOUNT_TMP=""
BOOT_UUID=""
PATH_PREFIX=""
EXPECTED_HASH=""
HAS_LOCAL_ISO=0
ISO_LABEL=""

# Releases loop mounts and temporary files on both success (DONE) and failure (ERROR)
cleanup() {
    if test -n "$MOUNT_TMP"; then
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    fi
    if test -n "$WORK_DIR"; then
        rm -rf "$WORK_DIR"
    fi
}

# Transitions into ERROR; exit status is deferred until CLEANUP finishes
fail_state() {
    printf "[%s]\n" "$STATE"
    ERR_MSG="$1"
    EXIT_CODE=1
    STATE="ERROR"
}

state_check_root() {
    printf "[%s]\n" "$STATE"
    # Loop mounting and writing to /boot and /boot/loader/entries require root privileges
    if test "$(id -u)" -ne 0; then
        fail_state "Run as root (e.g. sudo $0)"
        return
    fi
    STATE="CHECK_TOOLS"
}

state_check_tools() {
    printf "[%s]\n" "$STATE"
    for cmd in curl sha256sum blkid findmnt mount umount awk mktemp; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            fail_state "Required command missing: $cmd"
            return
        fi
    done
    STATE="READ_BOOT_UUID"
}

state_read_boot_uuid() {
    printf "[%s]\n" "$STATE"
    BOOT_UUID="$(findmnt -no UUID /boot)"
    if test -z "$BOOT_UUID"; then
        fail_state "Could not determine UUID for /boot"
        return
    fi
    STATE="DETECT_ESP_PREFIX"
}

state_detect_esp_prefix() {
    printf "[%s]\n" "$STATE"
    # Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat
    BOOT_FSTYPE="$(findmnt -no FSTYPE /boot)"
    if test "$BOOT_FSTYPE" = "vfat"; then
        PATH_PREFIX=""
    else
        PATH_PREFIX="/boot"
    fi
    STATE="MAKE_TEMP_DIR"
}

state_make_temp_dir() {
    printf "[%s]\n" "$STATE"
    WORK_DIR="$(mktemp -d /tmp/archiso_fsm_XXXXXX)"
    MOUNT_TMP="/mnt/archiso_mount_$$"
    STATE="MAKE_TARGET_DIRS"
}

state_make_target_dirs() {
    printf "[%s]\n" "$STATE"
    mkdir -p "$TARGET_DIR" "$MOUNT_TMP"
    STATE="FETCH_SUMS"
}

state_fetch_sums() {
    printf "[%s] Fetching %s...\n" "$STATE" "$SUMS_NAME"
    if ! curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"; then
        fail_state "Failed to fetch $SUMS_NAME"
        return
    fi
    STATE="PARSE_HASH"
}

state_parse_hash() {
    printf "[%s]\n" "$STATE"
    # Exact column match on filename avoids substring matches on similarly named artifacts
    EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
    if test -z "$EXPECTED_HASH"; then
        fail_state "No checksum entry found for $ISO_NAME in $SUMS_NAME"
        return
    fi
    STATE="CHECK_LOCAL_EXISTS"
}

state_check_local_exists() {
    printf "[%s]\n" "$STATE"
    if test -f "$LOCAL_ISO"; then
        HAS_LOCAL_ISO=1
        STATE="COMPARE_HASH"
    else
        HAS_LOCAL_ISO=0
        printf "[CHECK_LOCAL_EXISTS] No local ISO present; download required.\n"
        STATE="DOWNLOAD_ISO"
    fi
}

state_compare_hash() {
    printf "[%s]\n" "$STATE"
    # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
    LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
    if test "$LOCAL_HASH" = "$EXPECTED_HASH"; then
        printf "[COMPARE_HASH] Local ISO is up to date; skipping download.\n"
        STATE="READ_LABEL"
        return
    fi
    printf "[COMPARE_HASH] Local ISO hash differs; download required.\n"
    STATE="DOWNLOAD_ISO"
}

state_download_iso() {
    printf "[%s] Downloading %s...\n" "$STATE" "$ISO_NAME"
    if ! curl -fsSL --retry 3 -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"; then
        fail_state "Failed to download $ISO_NAME"
        return
    fi
    STATE="VERIFY_HASH"
}

state_verify_hash() {
    printf "[%s] Verifying SHA-256...\n" "$STATE"
    if ! printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c -; then
        fail_state "SHA-256 verification failed for $ISO_NAME"
        return
    fi
    STATE="INSTALL_ISO"
}

state_install_iso() {
    printf "[%s]\n" "$STATE"
    # Only replace the target ISO after checksum verification succeeds
    cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"
    STATE="READ_LABEL"
}

state_read_label() {
    printf "[%s]\n" "$STATE"
    # archisolabel must match the ISO filesystem label so initramfs locates the image
    ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO")"
    if test -z "$ISO_LABEL"; then
        fail_state "Could not determine LABEL for $LOCAL_ISO"
        return
    fi
    STATE="MOUNT_ISO"
}

state_mount_iso() {
    printf "[%s]\n" "$STATE"
    if ! mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP"; then
        fail_state "Failed to loop-mount $LOCAL_ISO"
        return
    fi
    STATE="COPY_KERNEL"
}

state_copy_kernel() {
    printf "[%s]\n" "$STATE"
    if ! cp -f "$MOUNT_TMP/arch/boot/x86_64/vmlinuz-linux" "$TARGET_DIR/vmlinuz-linux"; then
        fail_state "Failed to copy vmlinuz-linux from ISO"
        return
    fi
    STATE="COPY_INITRAMFS"
}

state_copy_initramfs() {
    printf "[%s]\n" "$STATE"
    if ! cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img"; then
        fail_state "Failed to copy initramfs-linux.img from ISO"
        return
    fi
    STATE="UNMOUNT_ISO"
}

state_unmount_iso() {
    printf "[%s]\n" "$STATE"
    # Release the loop device early; cleanup() still acts as fallback on error paths
    umount "$MOUNT_TMP" 2>/dev/null || true
    STATE="WRITE_ENTRY"
}

state_write_entry() {
    printf "[%s]\n" "$STATE"
    cat <<EOF > "$ENTRY_FILE"
title   Arch Linux Rescue (archiso)
linux   ${PATH_PREFIX}/archiso/vmlinuz-linux
initrd  ${PATH_PREFIX}/archiso/initramfs-linux.img
options archisolabel=${ISO_LABEL} img_dev=/dev/disk/by-uuid/${BOOT_UUID} img_loop=${PATH_PREFIX}/archiso/${ISO_NAME} copytoram
EOF
    STATE="DONE"
}

state_error() {
    printf "[%s] %s\n" "$STATE" "$ERR_MSG" >&2
    STATE="CLEANUP"
}

state_done() {
    printf "[%s] Updated %s (label=%s, uuid=%s, prefix=%s)\n" \
        "$STATE" "$ENTRY_FILE" "$ISO_LABEL" "$BOOT_UUID" "${PATH_PREFIX:-/}"
    STATE="CLEANUP"
}

# Main dispatch loop driving deterministic state transitions until CLEANUP exits
while true; do
    case "$STATE" in
        CHECK_ROOT)         state_check_root ;;
        CHECK_TOOLS)        state_check_tools ;;
        READ_BOOT_UUID)     state_read_boot_uuid ;;
        DETECT_ESP_PREFIX)  state_detect_esp_prefix ;;
        MAKE_TEMP_DIR)      state_make_temp_dir ;;
        MAKE_TARGET_DIRS)   state_make_target_dirs ;;
        FETCH_SUMS)         state_fetch_sums ;;
        PARSE_HASH)         state_parse_hash ;;
        CHECK_LOCAL_EXISTS) state_check_local_exists ;;
        COMPARE_HASH)       state_compare_hash ;;
        DOWNLOAD_ISO)       state_download_iso ;;
        VERIFY_HASH)        state_verify_hash ;;
        INSTALL_ISO)        state_install_iso ;;
        READ_LABEL)         state_read_label ;;
        MOUNT_ISO)          state_mount_iso ;;
        COPY_KERNEL)        state_copy_kernel ;;
        COPY_INITRAMFS)     state_copy_initramfs ;;
        UNMOUNT_ISO)        state_unmount_iso ;;
        WRITE_ENTRY)        state_write_entry ;;
        ERROR)              state_error ;;
        DONE)               state_done ;;
        CLEANUP)
            cleanup
            exit "$EXIT_CODE"
            ;;
        *)
            ERR_MSG="Unknown state: $STATE"
            EXIT_CODE=1
            state_error
            ;;
    esac
done