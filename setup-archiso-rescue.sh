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
BOOT_FSTYPE=""
PATH_PREFIX=""
EXPECTED_HASH=""
LOCAL_HASH=""
ISO_LABEL=""

# Releases loop mounts and temporary files before exiting via CLEANUP
cleanup() {
    if test -n "$MOUNT_TMP"; then
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    fi
    if test -n "$WORK_DIR"; then
        rm -rf "$WORK_DIR"
    fi
}

# All state transitions and error paths live directly in the loop below
while true; do
    case "$STATE" in
        CHECK_ROOT)
            printf "[%s]\n" "$STATE"
            # Loop mounting and writing to /boot and /boot/loader/entries require root privileges
            if test "$(id -u)" -ne 0; then
                ERR_MSG="Run as root (e.g. sudo $0)"
                EXIT_CODE=1
                STATE="ERROR"
            else
                STATE="CHECK_TOOLS"
            fi
            ;;

        CHECK_TOOLS)
            printf "[%s]\n" "$STATE"
            ERR_MSG=""
            for cmd in curl sha256sum blkid findmnt mount umount awk mktemp; do
                if ! command -v "$cmd" >/dev/null 2>&1; then
                    ERR_MSG="Required command missing: $cmd"
                    break
                fi
            done
            if test -n "$ERR_MSG"; then
                EXIT_CODE=1
                STATE="ERROR"
            else
                STATE="READ_BOOT_UUID"
            fi
            ;;

        READ_BOOT_UUID)
            printf "[%s]\n" "$STATE"
            BOOT_UUID="$(findmnt -no UUID /boot || true)"
            if test -z "$BOOT_UUID"; then
                ERR_MSG="Could not determine UUID for /boot"
                EXIT_CODE=1
                STATE="ERROR"
            else
                STATE="DETECT_ESP_PREFIX"
            fi
            ;;

        DETECT_ESP_PREFIX)
            printf "[%s]\n" "$STATE"
            BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
            # Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat
            if test "$BOOT_FSTYPE" = "vfat"; then
                PATH_PREFIX=""
            else
                PATH_PREFIX="/boot"
            fi
            STATE="MAKE_TEMP_DIR"
            ;;

        MAKE_TEMP_DIR)
            printf "[%s]\n" "$STATE"
            WORK_DIR="$(mktemp -d /tmp/archiso_fsm_XXXXXX)"
            MOUNT_TMP="/mnt/archiso_mount_$$"
            STATE="MAKE_TARGET_DIRS"
            ;;

        MAKE_TARGET_DIRS)
            printf "[%s]\n" "$STATE"
            if mkdir -p "$TARGET_DIR" "$MOUNT_TMP"; then
                STATE="FETCH_SUMS"
            else
                ERR_MSG="Failed to create target or mount directories"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        FETCH_SUMS)
            printf "[%s] Fetching %s...\n" "$STATE" "$SUMS_NAME"
            if curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"; then
                STATE="PARSE_HASH"
            else
                ERR_MSG="Failed to fetch $SUMS_NAME"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        PARSE_HASH)
            printf "[%s]\n" "$STATE"
            # Exact column match on filename avoids substring matches on similarly named artifacts
            EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
            if test -z "$EXPECTED_HASH"; then
                ERR_MSG="No checksum entry found for $ISO_NAME in $SUMS_NAME"
                EXIT_CODE=1
                STATE="ERROR"
            else
                STATE="CHECK_LOCAL_EXISTS"
            fi
            ;;

        CHECK_LOCAL_EXISTS)
            printf "[%s]\n" "$STATE"
            if test -f "$LOCAL_ISO"; then
                STATE="COMPARE_HASH"
            else
                printf "[CHECK_LOCAL_EXISTS] No local ISO present; download required.\n"
                STATE="DOWNLOAD_ISO"
            fi
            ;;

        COMPARE_HASH)
            printf "[%s]\n" "$STATE"
            # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
            LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
            if test "$LOCAL_HASH" = "$EXPECTED_HASH"; then
                printf "[COMPARE_HASH] Local ISO is up to date; skipping download.\n"
                STATE="READ_LABEL"
            else
                printf "[COMPARE_HASH] Local ISO hash differs; download required.\n"
                STATE="DOWNLOAD_ISO"
            fi
            ;;

        DOWNLOAD_ISO)
            printf "[%s] Downloading %s...\n" "$STATE" "$ISO_NAME"
            if curl -fsSL --retry 3 -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"; then
                STATE="VERIFY_HASH"
            else
                ERR_MSG="Failed to download $ISO_NAME"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        VERIFY_HASH)
            printf "[%s] Verifying SHA-256...\n" "$STATE"
            if printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c -; then
                STATE="INSTALL_ISO"
            else
                ERR_MSG="SHA-256 verification failed for $ISO_NAME"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        INSTALL_ISO)
            printf "[%s]\n" "$STATE"
            # Only replace the target ISO after checksum verification succeeds
            if cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"; then
                STATE="READ_LABEL"
            else
                ERR_MSG="Failed to copy verified ISO to $LOCAL_ISO"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        READ_LABEL)
            printf "[%s]\n" "$STATE"
            # archisolabel must match the ISO filesystem label so initramfs locates the image
            ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
            if test -z "$ISO_LABEL"; then
                ERR_MSG="Could not determine LABEL for $LOCAL_ISO"
                EXIT_CODE=1
                STATE="ERROR"
            else
                STATE="MOUNT_ISO"
            fi
            ;;

        MOUNT_ISO)
            printf "[%s]\n" "$STATE"
            if mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP"; then
                STATE="COPY_KERNEL"
            else
                ERR_MSG="Failed to loop-mount $LOCAL_ISO"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        COPY_KERNEL)
            printf "[%s]\n" "$STATE"
            if cp -f "$MOUNT_TMP/arch/boot/x86_64/vmlinuz-linux" "$TARGET_DIR/vmlinuz-linux"; then
                STATE="COPY_INITRAMFS"
            else
                ERR_MSG="Failed to copy vmlinuz-linux from ISO"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        COPY_INITRAMFS)
            printf "[%s]\n" "$STATE"
            if cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img"; then
                STATE="UNMOUNT_ISO"
            else
                ERR_MSG="Failed to copy initramfs-linux.img from ISO"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        UNMOUNT_ISO)
            printf "[%s]\n" "$STATE"
            # Release the loop device early; cleanup still runs on error paths
            umount "$MOUNT_TMP" 2>/dev/null || true
            STATE="WRITE_ENTRY"
            ;;

        WRITE_ENTRY)
            printf "[%s]\n" "$STATE"
            if cat <<EOF > "$ENTRY_FILE"
title   Arch Linux Rescue (archiso)
linux   ${PATH_PREFIX}/archiso/vmlinuz-linux
initrd  ${PATH_PREFIX}/archiso/initramfs-linux.img
options archisolabel=${ISO_LABEL} img_dev=/dev/disk/by-uuid/${BOOT_UUID} img_loop=${PATH_PREFIX}/archiso/${ISO_NAME} copytoram
EOF
            then
                STATE="DONE"
            else
                ERR_MSG="Failed to write $ENTRY_FILE"
                EXIT_CODE=1
                STATE="ERROR"
            fi
            ;;

        ERROR)
            printf "[%s] %s\n" "$STATE" "$ERR_MSG" >&2
            STATE="CLEANUP"
            ;;

        DONE)
            printf "[%s] Updated %s (label=%s, uuid=%s, prefix=%s)\n" \
                "$STATE" "$ENTRY_FILE" "$ISO_LABEL" "$BOOT_UUID" "${PATH_PREFIX:-/}"
            STATE="CLEANUP"
            ;;

        CLEANUP)
            cleanup
            exit "$EXIT_CODE"
            ;;

        *)
            ERR_MSG="Unknown state: $STATE"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
    esac
done