#!/bin/sh

MIRROR_BASE="https://geo.mirror.pkgbuild.com/iso/latest"
ISO_NAME="archlinux-x86_64.iso"
SUMS_NAME="sha256sums.txt"
TARGET_DIR="/boot/archiso"
LOCAL_ISO="$TARGET_DIR/$ISO_NAME"
ENTRY_FILE="/boot/loader/entries/archiso.conf"
REQUIRED_TOOLS="curl sha256sum blkid findmnt mount umount awk mktemp"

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
REMAINING_TOOLS=""
CUR_TOOL=""
CUR_PKG=""

cleanup() {
    if test -n "$MOUNT_TMP"; then
        umount "$MOUNT_TMP" 2>/dev/null || true
        rmdir "$MOUNT_TMP" 2>/dev/null || true
    fi
    if test -n "$WORK_DIR"; then
        rm -rf "$WORK_DIR"
    fi
}

trap cleanup EXIT INT TERM

while true; do
    case "$STATE" in
    CHECK_ROOT)
        test "$(id -u)" -eq 0
        case $? in
        0)
            STATE="CHECK_TOOLS_INIT"
            ;;
        *)
            ERR_MSG="Run as root (e.g. sudo $0)"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_TOOLS_INIT)
        REMAINING_TOOLS="$REQUIRED_TOOLS"
        STATE="CHECK_TOOL_NEXT"
        ;;

    CHECK_TOOL_NEXT)
        case "$REMAINING_TOOLS" in
        "")
            STATE="READ_BOOT_UUID"
            ;;
        *" "*)
            CUR_TOOL="${REMAINING_TOOLS%% *}"
            REMAINING_TOOLS="${REMAINING_TOOLS#* }"
            STATE="CHECK_TOOL_VERIFY"
            ;;
        *)
            CUR_TOOL="$REMAINING_TOOLS"
            REMAINING_TOOLS=""
            STATE="CHECK_TOOL_VERIFY"
            ;;
        esac
        ;;

    CHECK_TOOL_VERIFY)
        command -v "$CUR_TOOL" >/dev/null 2>&1
        case $? in
        0)
            STATE="CHECK_TOOL_NEXT"
            ;;
        *)
            STATE="RESOLVE_TOOL_PKG"
            ;;
        esac
        ;;

    RESOLVE_TOOL_PKG)
        case "$CUR_TOOL" in
        curl)
            CUR_PKG="curl"
            ;;
        sha256sum|mktemp)
            CUR_PKG="coreutils"
            ;;
        awk)
            CUR_PKG="gawk"
            ;;
        blkid|findmnt|mount|umount)
            CUR_PKG="util-linux"
            ;;
        *)
            CUR_PKG="$CUR_TOOL"
            ;;
        esac
        STATE="INSTALL_TOOL_PKG"
        ;;

    INSTALL_TOOL_PKG)
        printf "Installing missing dependency %s (package: %s)...\n" "$CUR_TOOL" "$CUR_PKG"
        pacman -S --noconfirm --needed "$CUR_PKG"
        case $? in
        0)
            STATE="VERIFY_INSTALLED_TOOL"
            ;;
        *)
            ERR_MSG="Failed to install package $CUR_PKG for $CUR_TOOL"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_INSTALLED_TOOL)
        command -v "$CUR_TOOL" >/dev/null 2>&1
        case $? in
        0)
            STATE="CHECK_TOOL_NEXT"
            ;;
        *)
            ERR_MSG="Command still missing after installing $CUR_PKG: $CUR_TOOL"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    READ_BOOT_UUID)
        BOOT_UUID="$(findmnt -no UUID /boot || true)"
        test -n "$BOOT_UUID"
        case $? in
        0)
            STATE="DETECT_ESP_PREFIX"
            ;;
        *)
            ERR_MSG="Could not determine UUID for /boot"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    DETECT_ESP_PREFIX)
        BOOT_FSTYPE="$(findmnt -no FSTYPE /boot || true)"
        # Paths in systemd-boot entries are relative to the ESP when /boot itself is vfat
        test "$BOOT_FSTYPE" = "vfat"
        case $? in
        0)
            PATH_PREFIX=""
            ;;
        *)
            PATH_PREFIX="/boot"
            ;;
        esac
        STATE="MAKE_TEMP_DIR"
        ;;

    MAKE_TEMP_DIR)
        WORK_DIR="$(mktemp -d /tmp/archiso_fsm_XXXXXX)"
        MOUNT_TMP="/mnt/archiso_mount_$$"
        STATE="MAKE_TARGET_DIRS"
        ;;

    MAKE_TARGET_DIRS)
        mkdir -p "$TARGET_DIR" "$MOUNT_TMP"
        case $? in
        0)
            STATE="FETCH_SUMS"
            ;;
        *)
            ERR_MSG="Failed to create target or mount directories"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    FETCH_SUMS)
        printf "Fetching %s...\n" "$SUMS_NAME"
        curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"
        case $? in
        0)
            STATE="PARSE_HASH"
            ;;
        *)
            ERR_MSG="Failed to fetch $SUMS_NAME"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    PARSE_HASH)
        EXPECTED_HASH="$(awk -v file="$ISO_NAME" '$2 == file { print $1; exit }' "$WORK_DIR/$SUMS_NAME")"
        test -n "$EXPECTED_HASH"
        case $? in
        0)
            STATE="CHECK_LOCAL_EXISTS"
            ;;
        *)
            ERR_MSG="No checksum entry found for $ISO_NAME in $SUMS_NAME"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_LOCAL_EXISTS)
        test -f "$LOCAL_ISO"
        case $? in
        0)
            STATE="COMPARE_HASH"
            ;;
        *)
            printf "No local ISO present; download required.\n"
            STATE="DOWNLOAD_ISO"
            ;;
        esac
        ;;

    COMPARE_HASH)
        # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
        LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
        case "$LOCAL_HASH" in
        "$EXPECTED_HASH")
            printf "Local ISO is up to date; skipping download.\n"
            STATE="READ_LABEL"
            ;;
        *)
            printf "Local ISO hash differs; download required.\n"
            STATE="DOWNLOAD_ISO"
            ;;
        esac
        ;;

    DOWNLOAD_ISO)
        printf "Downloading %s...\n" "$ISO_NAME"
        curl -fsSL --retry 3 -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"
        case $? in
        0)
            STATE="VERIFY_HASH"
            ;;
        *)
            ERR_MSG="Failed to download $ISO_NAME"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_HASH)
        printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c -
        case $? in
        0)
            STATE="INSTALL_ISO"
            ;;
        *)
            ERR_MSG="SHA-256 verification failed for $ISO_NAME"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    INSTALL_ISO)
        cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"
        case $? in
        0)
            STATE="READ_LABEL"
            ;;
        *)
            ERR_MSG="Failed to copy verified ISO to $LOCAL_ISO"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    READ_LABEL)
        ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
        test -n "$ISO_LABEL"
        case $? in
        0)
            STATE="MOUNT_ISO"
            ;;
        *)
            ERR_MSG="Could not determine LABEL for $LOCAL_ISO"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    MOUNT_ISO)
        mount -o loop,ro "$LOCAL_ISO" "$MOUNT_TMP"
        case $? in
        0)
            STATE="COPY_KERNEL"
            ;;
        *)
            ERR_MSG="Failed to loop-mount $LOCAL_ISO"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    COPY_KERNEL)
        cp -f "$MOUNT_TMP/arch/boot/x86_64/vmlinuz-linux" "$TARGET_DIR/vmlinuz-linux"
        case $? in
        0)
            STATE="COPY_INITRAMFS"
            ;;
        *)
            ERR_MSG="Failed to copy vmlinuz-linux from ISO"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    COPY_INITRAMFS)
        cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img"
        case $? in
        0)
            STATE="UNMOUNT_ISO"
            ;;
        *)
            ERR_MSG="Failed to copy initramfs-linux.img from ISO"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    UNMOUNT_ISO)
        umount "$MOUNT_TMP" 2>/dev/null || true
        STATE="WRITE_ENTRY"
        ;;

    WRITE_ENTRY)
        cat <<EOF >"$ENTRY_FILE"
title   Arch Linux Rescue (archiso)
linux   ${PATH_PREFIX}/archiso/vmlinuz-linux
initrd  ${PATH_PREFIX}/archiso/initramfs-linux.img
options archisolabel=${ISO_LABEL} img_dev=/dev/disk/by-uuid/${BOOT_UUID} img_loop=${PATH_PREFIX}/archiso/${ISO_NAME} copytoram
EOF
        case $? in
        0)
            STATE="DONE"
            ;;
        *)
            ERR_MSG="Failed to write $ENTRY_FILE"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    ERROR)
        printf "%s\n" "$ERR_MSG" >&2
        STATE="CLEANUP"
        ;;

    DONE)
        printf "Updated %s (label=%s, uuid=%s, prefix=%s)\n" \
            "$ENTRY_FILE" "$ISO_LABEL" "$BOOT_UUID" "${PATH_PREFIX:-/}"
        STATE="CLEANUP"
        ;;

    CLEANUP)
        cleanup
        exit "$EXIT_CODE"
        ;;

    esac
done