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
PACMAN_OUT=""
CURL_PROGRESS_OPTS="-sS"

log_info() { printf "\033[1;34m[ INFO ]\033[0m %s\n" "$1"; }
log_ok() { printf "\033[1;32m[  OK  ]\033[0m %s\n" "$1"; }
log_warn() { printf "\033[1;33m[ WARN ]\033[0m %s\n" "$1"; }
log_error() { printf "\033[1;31m[ERROR ]\033[0m %s\n" "$1" >&2; }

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

if test -t 1; then
    CURL_PROGRESS_OPTS="--progress-bar"
fi

while true; do
    case "$STATE" in

    CHECK_ROOT)
        log_info "Checking root privileges..."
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
        sha256sum | mktemp)
            CUR_PKG="coreutils"
            ;;
        awk)
            CUR_PKG="gawk"
            ;;
        blkid | findmnt | mount | umount)
            CUR_PKG="util-linux"
            ;;
        *)
            CUR_PKG="$CUR_TOOL"
            ;;
        esac
        STATE="INSTALL_TOOL_PKG"
        ;;

    INSTALL_TOOL_PKG)
        log_warn "Missing tool: $CUR_TOOL. Installing package $CUR_PKG..."
        PACMAN_OUT="$(pacman -S --noconfirm --needed "$CUR_PKG" 2>&1)"
        case $? in
        0)
            STATE="VERIFY_INSTALLED_TOOL"
            ;;
        *)
            ERR_MSG="Failed to install package $CUR_PKG:\n$PACMAN_OUT"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_INSTALLED_TOOL)
        command -v "$CUR_TOOL" >/dev/null 2>&1
        case $? in
        0)
            log_ok "Tool $CUR_TOOL installed successfully."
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
        log_info "Detecting /boot UUID and filesystem..."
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
        log_ok "Boot device ready (uuid=$BOOT_UUID, fstype=${BOOT_FSTYPE:-unknown}, prefix=${PATH_PREFIX:-/})."
        STATE="MAKE_TEMP_DIR"
        ;;

    MAKE_TEMP_DIR)
        log_info "Preparing temporary work and mount directories..."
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
        log_info "Fetching $SUMS_NAME..."
        curl -fsSL --retry 3 -o "$WORK_DIR/$SUMS_NAME" "$MIRROR_BASE/$SUMS_NAME"
        case $? in
        0)
            log_ok "Fetched $SUMS_NAME."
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
            log_warn "No local ISO present; download required."
            STATE="DOWNLOAD_ISO"
            ;;
        esac
        ;;

    COMPARE_HASH)
        log_info "Verifying existing local ISO checksum..."
        # Comparing SHA-256 avoids clock skew and unreliable Last-Modified headers on mirrors
        LOCAL_HASH="$(sha256sum "$LOCAL_ISO" | awk '{ print $1 }')"
        case "$LOCAL_HASH" in
        "$EXPECTED_HASH")
            log_ok "Local ISO is up to date; skipping download."
            STATE="READ_LABEL"
            ;;
        *)
            log_warn "Local ISO hash differs; download required."
            STATE="DOWNLOAD_ISO"
            ;;
        esac
        ;;

    DOWNLOAD_ISO)
        log_info "Downloading $ISO_NAME..."
        # shellcheck disable=SC2086
        curl -fL --retry 3 $CURL_PROGRESS_OPTS -o "$WORK_DIR/$ISO_NAME" "$MIRROR_BASE/$ISO_NAME"
        case $? in
        0)
            log_ok "Downloaded $ISO_NAME."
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
        log_info "Verifying SHA-256 checksum for $ISO_NAME..."
        printf "%s  %s\n" "$EXPECTED_HASH" "$WORK_DIR/$ISO_NAME" | sha256sum -c - >/dev/null 2>&1
        case $? in
        0)
            log_ok "SHA-256 checksum verified."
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
        log_info "Installing ISO to $LOCAL_ISO..."
        cp -f "$WORK_DIR/$ISO_NAME" "$LOCAL_ISO"
        case $? in
        0)
            log_ok "Installed $LOCAL_ISO."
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
        log_info "Reading ISO volume label..."
        ISO_LABEL="$(blkid -s LABEL -o value "$LOCAL_ISO" || true)"
        test -n "$ISO_LABEL"
        case $? in
        0)
            log_ok "Detected ISO label: $ISO_LABEL"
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
        log_info "Mounting $LOCAL_ISO on $MOUNT_TMP..."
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
        log_info "Copying vmlinuz-linux to $TARGET_DIR..."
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
        log_info "Copying initramfs-linux.img to $TARGET_DIR..."
        cp -f "$MOUNT_TMP/arch/boot/x86_64/initramfs-linux.img" "$TARGET_DIR/initramfs-linux.img"
        case $? in
        0)
            log_ok "Kernel and initramfs updated in $TARGET_DIR."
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
        log_info "Unmounting ISO..."
        umount "$MOUNT_TMP" 2>/dev/null || true
        STATE="WRITE_ENTRY"
        ;;

    WRITE_ENTRY)
        log_info "Writing systemd-boot entry $ENTRY_FILE..."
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
        log_error "$ERR_MSG"
        STATE="CLEANUP"
        ;;

    DONE)
        log_ok "Updated $ENTRY_FILE (label=$ISO_LABEL, uuid=$BOOT_UUID, prefix=${PATH_PREFIX:-/})"
        STATE="CLEANUP"
        ;;

    CLEANUP)
        cleanup
        exit "$EXIT_CODE"
        ;;

    esac
done
