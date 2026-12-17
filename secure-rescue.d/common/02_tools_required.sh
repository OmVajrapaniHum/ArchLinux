tools_required() {
    for _tool in $1; do
        command -v "$_tool" >/dev/null 2>&1 && continue

        case "$_tool" in
        sha256sum | mktemp) _pkg="coreutils" ;;
        awk) _pkg="gawk" ;;
        blkid | findmnt | lsblk | mount | umount) _pkg="util-linux" ;;
        arch-chroot) _pkg="arch-install-scripts" ;;
        *) _pkg="$_tool" ;;
        esac

        Log warn "Missing tool: $_tool. Installing $_pkg..."
        pacman -S --noconfirm --needed "$_pkg" || {
            Log error "Failed to install package $_pkg."
            return 1
        }

        if ! command -v "$_tool" >/dev/null 2>&1; then
            Log error "Command still missing after installing $_pkg: $_tool"
            return 1
        fi

        Log ok "Tool $_tool ready."
    done

    return 0
}