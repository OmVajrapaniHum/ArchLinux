#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0)
        . "$common_script"
        ;;
    esac
done

TARGET_ROOT="/mnt"
TARGET_BOOT="/mnt/boot"
TARGET_DATA="/mnt/home/data"
RESTORE_SCRIPT_REL="/boot/scripts/restore-system.sh"

REQUIRED_TOOLS="lsblk findmnt mount umount arch-chroot"
REMAINING_TOOLS=""

EXIT_CODE=0
ERR_MSG=""
ROOT_DEV=""
BOOT_DEV=""
DATA_DEV=""

STATE="CHECK_ROOT"
while true; do
    case "$STATE" in

    CHECK_ROOT)
        log_info "Checking root privileges..."
        test "$(id -u)" -eq 0
        case $? in
        0)
            STATE="CHECK_TOOLS"
            ;;
        *)
            ERR_MSG="Run as root (e.g. $0)"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    CHECK_TOOLS)
        log_info "Checking required tools..."
        tools_required "$REQUIRED_TOOLS"
        case $? in
        0)
            STATE="SHOW_DEVICES"
            ;;
        *)
            ERR_MSG="Missing required tools: $REMAINING_TOOLS"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    SHOW_DEVICES)
        log_info "Available block devices:"
        lsblk -o NAME,SIZE,FSTYPE,FSVER,LABEL,PARTLABEL,MOUNTPOINTS
        STATE="PROMPT_ROOT_DEV"
        ;;

    PROMPT_ROOT_DEV)
        PromptDevice "ROOT" "/dev/nvme0n1p2 or nvme0n1p2" "ROOT_DEV" "newline"
        case $? in
        0)
            STATE="PROMPT_BOOT_DEV"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    PROMPT_BOOT_DEV)
        PromptDevice "BOOT" "/dev/nvme0n1p1 or nvme0n1p1" "BOOT_DEV" ""
        case $? in
        0)
            STATE="PROMPT_DATA_DEV"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    PROMPT_DATA_DEV)
        PromptDevice "DATA (/home/data)" "/dev/sda1 or sda1" "DATA_DEV" ""
        case $? in
        0)
            STATE="MOUNT_ROOT"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    MOUNT_ROOT)
        MountTarget "$ROOT_DEV" "$TARGET_ROOT"
        case $? in
        0)
            STATE="MOUNT_BOOT"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    MOUNT_BOOT)
        MountTarget "$BOOT_DEV" "$TARGET_BOOT"
        case $? in
        0)
            STATE="MOUNT_DATA"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    MOUNT_DATA)
        MountTarget "$DATA_DEV" "$TARGET_DATA"
        case $? in
        0)
            STATE="VERIFY_RESTORE_SCRIPT"
            ;;
        *)
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_RESTORE_SCRIPT)
        log_info "Checking for $TARGET_ROOT$RESTORE_SCRIPT_REL..."
        test -f "$TARGET_ROOT$RESTORE_SCRIPT_REL"
        case $? in
        0)
            log_ok "Found restore script at $TARGET_ROOT$RESTORE_SCRIPT_REL."
            STATE="RUN_RESTORE"
            ;;
        *)
            ERR_MSG="Restore script not found at $TARGET_ROOT$RESTORE_SCRIPT_REL"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    RUN_RESTORE)
        log_info "Launching restore inside chroot ($TARGET_ROOT)..."
        arch-chroot "$TARGET_ROOT" sh "$RESTORE_SCRIPT_REL"
        case $? in
        0)
            log_ok "Restore completed inside chroot."
            STATE="DONE"
            ;;
        *)
            ERR_MSG="Restore script exited with a non-zero status."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    ERROR)
        log_error "$ERR_MSG"
        STATE="EXIT"
        ;;

    DONE)
        log_ok "All mount & restore steps finished. Unmount with 'umount -R /mnt' and reboot when ready."
        EXIT_CODE=0
        STATE="EXIT"
        ;;

    EXIT)
        exit "$EXIT_CODE"
        ;;

    esac
done
