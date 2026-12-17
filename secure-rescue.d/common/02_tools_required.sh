tools_required() {
    for _tool in $1; do
        command -v "$_tool" >/dev/null 2>&1
        case $? in
        0)
            ;;
        *)
            case "$_tool" in
            sha256sum | mktemp) _pkg="coreutils" ;;
            awk) _pkg="gawk" ;;
            blkid | findmnt | lsblk | mount | umount) _pkg="util-linux" ;;
            arch-chroot) _pkg="arch-install-scripts" ;;
            *) _pkg="$_tool" ;;
            esac

            log_warn "Missing tool: $_tool. Installing $_pkg..."
            pacman -S --noconfirm --needed "$_pkg"
            case $? in
            0)
                ;;
            *)
                log_error "Failed to install package $_pkg."
                return 1
                ;;
            esac

            command -v "$_tool" >/dev/null 2>&1
            case $? in
            0)
                log_ok "Tool $_tool ready."
                ;;
            *)
                log_error "Command still missing after installing $_pkg: $_tool"
                return 1
                ;;
            esac
            ;;
        esac
    done

    return 0
}