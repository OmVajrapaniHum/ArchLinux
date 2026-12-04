#!/bin/sh

TARGET_ROOT="/mnt"
TARGET_BOOT="/mnt/boot"
TARGET_DATA="/mnt/home/data"
CHROOT_RESTORE_SCRIPT="/boot/scripts/restore-system.sh"
REQUIRED_TOOLS="lsblk findmnt mount umount arch-chroot"

STATE="CHECK_ROOT"
EXIT_CODE=0
ERR_MSG=""
REMAINING_TOOLS=""
CUR_TOOL=""
CUR_PKG=""
PACMAN_OUT=""
ROOT_DEV=""
BOOT_DEV=""
DATA_DEV=""
INPUT_DEV=""

log_info() { printf "\033[1;34m[ INFO ]\033[0m %s\n" "$1"; }
log_ok() { printf "\033[1;32m[  OK  ]\033[0m %s\n" "$1"; }
log_warn() { printf "\033[1;33m[ WARN ]\033[0m %s\n" "$1"; }
log_error() { printf "\033[1;31m[ERROR ]\033[0m %s\n" "$1" >&2; }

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
            ERR_MSG="Run as root (e.g. $0)"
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
            STATE="SHOW_DEVICES"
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
        lsblk | findmnt | mount | umount)
            CUR_PKG="util-linux"
            ;;
        arch-chroot)
            CUR_PKG="arch-install-scripts"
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

    SHOW_DEVICES)
        log_info "Available block devices:"
        lsblk -o NAME,SIZE,FSTYPE,FSVER,LABEL,PARTLABEL,MOUNTPOINTS
        STATE="PROMPT_ROOT_DEV"
        ;;

    PROMPT_ROOT_DEV)
        printf "\nEnter ROOT partition (e.g. /dev/nvme0n1p2 or nvme0n1p2): "
        read -r INPUT_DEV
        case "$INPUT_DEV" in
        /dev/*)
            ROOT_DEV="$INPUT_DEV"
            ;;
        "")
            ERR_MSG="ROOT partition is required."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        *)
            ROOT_DEV="/dev/$INPUT_DEV"
            ;;
        esac

        case "$STATE" in
        PROMPT_ROOT_DEV)
            test -b "$ROOT_DEV"
            case $? in
            0)
                STATE="PROMPT_BOOT_DEV"
                ;;
            *)
                ERR_MSG="Block device does not exist: $ROOT_DEV"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
            ;;
        esac
        ;;

    PROMPT_BOOT_DEV)
        printf "Enter BOOT partition (e.g. /dev/nvme0n1p1 or nvme0n1p1): "
        read -r INPUT_DEV
        case "$INPUT_DEV" in
        /dev/*)
            BOOT_DEV="$INPUT_DEV"
            ;;
        "")
            ERR_MSG="BOOT partition is required."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        *)
            BOOT_DEV="/dev/$INPUT_DEV"
            ;;
        esac

        case "$STATE" in
        PROMPT_BOOT_DEV)
            test -b "$BOOT_DEV"
            case $? in
            0)
                STATE="PROMPT_DATA_DEV"
                ;;
            *)
                ERR_MSG="Block device does not exist: $BOOT_DEV"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
            ;;
        esac
        ;;

    PROMPT_DATA_DEV)
        printf "Enter DATA (/home/data) partition (e.g. /dev/sda1 or sda1): "
        read -r INPUT_DEV
        case "$INPUT_DEV" in
        /dev/*)
            DATA_DEV="$INPUT_DEV"
            ;;
        "")
            ERR_MSG="DATA partition is required."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        *)
            DATA_DEV="/dev/$INPUT_DEV"
            ;;
        esac

        case "$STATE" in
        PROMPT_DATA_DEV)
            test -b "$DATA_DEV"
            case $? in
            0)
                STATE="MOUNT_ROOT"
                ;;
            *)
                ERR_MSG="Block device does not exist: $DATA_DEV"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
            ;;
        esac
        ;;

    MOUNT_ROOT)
        log_info "Mounting $ROOT_DEV on $TARGET_ROOT..."
        mkdir -p "$TARGET_ROOT"
        if findmnt -rn -M "$TARGET_ROOT" >/dev/null 2>&1; then
            log_warn "$TARGET_ROOT is already mounted; skipping mount."
            STATE="MOUNT_BOOT"
        else
            mount "$ROOT_DEV" "$TARGET_ROOT"
            case $? in
            0)
                log_ok "Mounted $ROOT_DEV on $TARGET_ROOT."
                STATE="MOUNT_BOOT"
                ;;
            *)
                ERR_MSG="Failed to mount $ROOT_DEV on $TARGET_ROOT"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
        fi
        ;;

    MOUNT_BOOT)
        log_info "Mounting $BOOT_DEV on $TARGET_BOOT..."
        mkdir -p "$TARGET_BOOT"
        if findmnt -rn -M "$TARGET_BOOT" >/dev/null 2>&1; then
            log_warn "$TARGET_BOOT is already mounted; skipping mount."
            STATE="MOUNT_DATA"
        else
            mount "$BOOT_DEV" "$TARGET_BOOT"
            case $? in
            0)
                log_ok "Mounted $BOOT_DEV on $TARGET_BOOT."
                STATE="MOUNT_DATA"
                ;;
            *)
                ERR_MSG="Failed to mount $BOOT_DEV on $TARGET_BOOT"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
        fi
        ;;

    MOUNT_DATA)
        log_info "Mounting $DATA_DEV on $TARGET_DATA..."
        mkdir -p "$TARGET_DATA"
        if findmnt -rn -M "$TARGET_DATA" >/dev/null 2>&1; then
            log_warn "$TARGET_DATA is already mounted; skipping mount."
            STATE="VERIFY_RESTORE_SCRIPT"
        else
            mount "$DATA_DEV" "$TARGET_DATA"
            case $? in
            0)
                log_ok "Mounted $DATA_DEV on $TARGET_DATA."
                STATE="VERIFY_RESTORE_SCRIPT"
                ;;
            *)
                ERR_MSG="Failed to mount $DATA_DEV on $TARGET_DATA"
                EXIT_CODE=1
                STATE="ERROR"
                ;;
            esac
        fi
        ;;

    VERIFY_RESTORE_SCRIPT)
        log_info "Checking for $TARGET_ROOT$CHROOT_RESTORE_SCRIPT..."
        test -f "$TARGET_ROOT$CHROOT_RESTORE_SCRIPT"
        case $? in
        0)
            log_ok "Found restore script at $TARGET_ROOT$CHROOT_RESTORE_SCRIPT."
            STATE="RUN_RESTORE"
            ;;
        *)
            ERR_MSG="Restore script not found at $TARGET_ROOT$CHROOT_RESTORE_SCRIPT"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    RUN_RESTORE)
        log_info "Launching restore inside chroot ($TARGET_ROOT)..."
        arch-chroot "$TARGET_ROOT" sh "$CHROOT_RESTORE_SCRIPT"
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
