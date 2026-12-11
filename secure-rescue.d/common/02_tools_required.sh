#!/bin/sh

tools_required() {
    REQUIRED_TOOLS="$1"
    REMAINING_TOOLS="$REQUIRED_TOOLS"

    CUR_TOOL=""
    CUR_PKG=""

    PACMAN_OUT=""

    ERR_MSG=""
    EXIT_CODE=1

    STATE="CHECK_TOOL_NEXT"
    while true; do
        case "$STATE" in
        CHECK_TOOL_NEXT)
            case "$REMAINING_TOOLS" in
            "")
                STATE="DONE"
                ;;
            " "*)
                REMAINING_TOOLS="${REMAINING_TOOLS# }"
                ;;
            "	"*)
                REMAINING_TOOLS="${REMAINING_TOOLS#	}"
                ;;
            *" "*)
                CUR_TOOL="${REMAINING_TOOLS%% *}"
                REMAINING_TOOLS="${REMAINING_TOOLS#* }"
                STATE="CHECK_TOOL_VERIFY"
                ;;
            *"	"*)
                CUR_TOOL="${REMAINING_TOOLS%%	*}"
                REMAINING_TOOLS="${REMAINING_TOOLS#*	}"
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
            rsync)
                CUR_PKG="rsync"
                ;;
            curl)
                CUR_PKG="curl"
                ;;
            sha256sum | mktemp)
                CUR_PKG="coreutils"
                ;;
            awk)
                CUR_PKG="gawk"
                ;;
            blkid | findmnt | lsblk | mount | umount)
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
                ERR_MSG="Failed to install package $CUR_PKG: $PACMAN_OUT"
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

        DONE)
            return 0
            ;;

        ERROR)
            log_error "$ERR_MSG"
            return "$EXIT_CODE"
            ;;
        esac
    done
}
