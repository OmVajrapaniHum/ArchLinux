#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0) . "$common_script" ;;
    esac
done

TARGET_ROOT="/mnt"
TARGET_BOOT="/mnt/boot"
TARGET_DATA="/mnt/home/data"
RESTORE_SCRIPT_REL="/boot/scripts/restore-system.sh"
REQUIRED_TOOLS="lsblk findmnt mount umount arch-chroot"

log_info "Checking root privileges..."
test "$(id -u)" -eq 0
case $? in
0) ;;
*)
    log_error "Run as root (e.g. $0)"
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

log_info "Available block devices:"
lsblk -o NAME,SIZE,FSTYPE,FSVER,LABEL,PARTLABEL,MOUNTPOINTS

ROOT_DEV=""
BOOT_DEV=""
DATA_DEV=""

PromptDevice "ROOT" "/dev/nvme0n1p2 or nvme0n1p2" "ROOT_DEV" "newline"
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

PromptDevice "BOOT" "/dev/nvme0n1p1 or nvme0n1p1" "BOOT_DEV" ""
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

PromptDevice "DATA (/home/data)" "/dev/sda1 or sda1" "DATA_DEV" ""
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

MountTarget "$ROOT_DEV" "$TARGET_ROOT"
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

MountTarget "$BOOT_DEV" "$TARGET_BOOT"
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

MountTarget "$DATA_DEV" "$TARGET_DATA"
case $? in
0) ;;
*)
    log_error "$ERR_MSG"
    exit 1
    ;;
esac

log_info "Checking for $TARGET_ROOT$RESTORE_SCRIPT_REL..."
test -f "$TARGET_ROOT$RESTORE_SCRIPT_REL"
case $? in
0) log_ok "Found restore script at $TARGET_ROOT$RESTORE_SCRIPT_REL." ;;
*)
    log_error "Restore script not found at $TARGET_ROOT$RESTORE_SCRIPT_REL"
    exit 1
    ;;
esac

log_info "Launching restore inside chroot ($TARGET_ROOT)..."
arch-chroot "$TARGET_ROOT" sh "$RESTORE_SCRIPT_REL"
case $? in
0) log_ok "Restore completed inside chroot." ;;
*)
    log_error "Restore script exited with a non-zero status."
    exit 1
    ;;
esac

log_ok "All mount & restore steps finished. Unmount with 'umount -R /mnt' and reboot when ready."
exit 0