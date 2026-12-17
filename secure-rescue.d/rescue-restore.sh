#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

TARGET_ROOT="/mnt"
TARGET_BOOT="/mnt/boot"
TARGET_DATA="/mnt/home/data"
RESTORE_SCRIPT_REL="/boot/scripts/restore-system.sh"
REQUIRED_TOOLS="lsblk findmnt mount umount arch-chroot"

Log info "Checking root privileges..."
if [ "$(id -u)" -ne 0 ]; then
    Log error "Run as root (e.g. $0)"
    exit 1
fi

Log info "Checking required tools..."
tools_required "$REQUIRED_TOOLS" || {
    Log error "Missing required tools: $REQUIRED_TOOLS"
    exit 1
}

Log info "Available block devices:"
lsblk -o NAME,SIZE,FSTYPE,FSVER,LABEL,PARTLABEL,MOUNTPOINTS

ROOT_DEV=""
BOOT_DEV=""
DATA_DEV=""

PromptDevice "ROOT" "/dev/nvme0n1p2 or nvme0n1p2" "ROOT_DEV" "newline" || {
    Log error "$ERR_MSG"
    exit 1
}

PromptDevice "BOOT" "/dev/nvme0n1p1 or nvme0n1p1" "BOOT_DEV" "" || {
    Log error "$ERR_MSG"
    exit 1
}

PromptDevice "DATA (/home/data)" "/dev/sda1 or sda1" "DATA_DEV" "" || {
    Log error "$ERR_MSG"
    exit 1
}

MountTarget "$ROOT_DEV" "$TARGET_ROOT" || {
    Log error "$ERR_MSG"
    exit 1
}

MountTarget "$BOOT_DEV" "$TARGET_BOOT" || {
    Log error "$ERR_MSG"
    exit 1
}

MountTarget "$DATA_DEV" "$TARGET_DATA" || {
    Log error "$ERR_MSG"
    exit 1
}

Log info "Checking for $TARGET_ROOT$RESTORE_SCRIPT_REL..."
if [ ! -f "$TARGET_ROOT$RESTORE_SCRIPT_REL" ]; then
    Log error "Restore script not found at $TARGET_ROOT$RESTORE_SCRIPT_REL"
    exit 1
fi
Log ok "Found restore script at $TARGET_ROOT$RESTORE_SCRIPT_REL."

Log info "Launching restore inside chroot ($TARGET_ROOT)..."
arch-chroot "$TARGET_ROOT" sh "$RESTORE_SCRIPT_REL" || {
    Log error "Restore script exited with a non-zero status."
    exit 1
}
Log ok "Restore completed inside chroot."

Log ok "All mount & restore steps finished. Unmount with 'umount -R /mnt' and reboot when ready."
exit 0