#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

# --- Configuration ---

TARGET_ROOT="/mnt"
TARGET_BOOT="/mnt/boot"
TARGET_DATA="/mnt/home/data"
# Path inside the chroot where install.sh deploys the maintenance scripts.
RESTORE_SCRIPT_REL="/boot/scripts/restore-system.sh"
REQUIRED_TOOLS="lsblk findmnt mount umount arch-chroot"

# --- Runtime state ---

SCRIPT_DIR=""
ROOT_DEV=""
BOOT_DEV=""
DATA_DEV=""

# --- Functions ---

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

SelectDevices() {
    Log info "Available block devices:"
    lsblk -o NAME,SIZE,FSTYPE,FSVER,LABEL,PARTLABEL,MOUNTPOINTS

    # Collect target block devices interactively before assembling the mount tree.
    for _spec in \
        "ROOT|/dev/sdc3 or sdc3|ROOT_DEV|newline" \
        "BOOT|/dev/sdc1 or sdc1|BOOT_DEV|" \
        "DATA (/home/data)|/dev/sdb1 or sdb1|DATA_DEV|"
    do
        IFS='|'
        # shellcheck disable=SC2086
        set -- $_spec
        unset IFS

        PromptDevice "$1" "$2" "$3" "$4" || return $?
    done
}

MountTree() {
    # Mount root first so /mnt/boot and /mnt/home/data sit under the target tree.
    for _pair in "$ROOT_DEV:$TARGET_ROOT" "$BOOT_DEV:$TARGET_BOOT" "$DATA_DEV:$TARGET_DATA"; do
        IFS=':'
        # shellcheck disable=SC2086
        set -- $_pair
        unset IFS

        MountTarget "$1" "$2" || return $?
    done
}

RunRestore() {
    Log info "Checking $TARGET_ROOT$RESTORE_SCRIPT_REL..."
    if ! test -f "$TARGET_ROOT$RESTORE_SCRIPT_REL"; then
        Log fail "Restore script missing: $TARGET_ROOT$RESTORE_SCRIPT_REL"
        return 1
    fi
    Log pass "Restore script found."

    # Run inside chroot so restore-system.sh operates against the mounted target paths.
    Log info "Running restore in chroot ($TARGET_ROOT)..."
    if ! arch-chroot "$TARGET_ROOT" sh "$RESTORE_SCRIPT_REL"; then
        Log fail "Restore failed (non-zero exit)."
        return 1
    fi
    Log pass "Restore finished."

    Log pass "Done. Unmount with 'umount -R /mnt' and reboot when ready."
}

Main() {
    LoadCommon || return $?
    CheckPreconditions || return $?
    SelectDevices || return $?
    MountTree || return $?
    RunRestore || return $?
}

# --- Execution ---

Main "$@"
exit $?