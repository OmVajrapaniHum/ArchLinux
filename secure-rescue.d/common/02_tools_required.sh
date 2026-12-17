#!/bin/sh

# Verify required commands and install missing Arch packages on demand.
tools_required() {
    for _tool in $1; do
        command -v "$_tool" >/dev/null 2>&1 && continue

        # Map commands to Arch package names where binary and package names differ.
        case "$_tool" in
        sha256sum | mktemp) _pkg="coreutils" ;;
        awk) _pkg="gawk" ;;
        blkid | findmnt | lsblk | mount | umount) _pkg="util-linux" ;;
        arch-chroot) _pkg="arch-install-scripts" ;;
        *) _pkg="$_tool" ;;
        esac

        Log warn "Missing $_tool; installing $_pkg..."
        pacman -S --noconfirm --needed "$_pkg" || {
            Log error "Install failed: $_pkg."
            return 1
        }

        # Catch package mismatches where install succeeded without providing the command.
        if ! command -v "$_tool" >/dev/null 2>&1; then
            Log error "Still missing after $_pkg: $_tool"
            return 1
        fi

        Log ok "$_tool ready."
    done

    return 0
}