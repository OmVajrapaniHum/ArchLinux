#!/bin/sh

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh"
REQUIRED_TOOLS="findmnt"

STATE="CHECK_ROOT"
EXIT_CODE=0
ERR_MSG=""
REMAINING_TOOLS=""
CUR_TOOL=""
CUR_PKG=""
PACMAN_OUT=""
REMAINING_SCRIPTS=""
CUR_SCRIPT=""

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
            STATE="CHECK_BOOT_MOUNT"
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
        findmnt)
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

    CHECK_BOOT_MOUNT)
        log_info "Checking /boot mountpoint..."
        findmnt -rn -M /boot >/dev/null 2>&1
        case $? in
        0)
            STATE="VERIFY_SOURCES_INIT"
            ;;
        *)
            ERR_MSG="/boot is not mounted; aborting."
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    VERIFY_SOURCES_INIT)
        log_info "Verifying source scripts in $SCRIPT_DIR..."
        REMAINING_SCRIPTS="$SCRIPTS_LIST"
        STATE="VERIFY_SOURCE_NEXT"
        ;;

    VERIFY_SOURCE_NEXT)
        case "$REMAINING_SCRIPTS" in
        "")
            log_ok "All source scripts verified."
            STATE="PREPARE_TARGET_DIR"
            ;;
        *" "*)
            CUR_SCRIPT="${REMAINING_SCRIPTS%% *}"
            REMAINING_SCRIPTS="${REMAINING_SCRIPTS#* }"
            STATE="VERIFY_SOURCE_FILE"
            ;;
        *)
            CUR_SCRIPT="$REMAINING_SCRIPTS"
            REMAINING_SCRIPTS=""
            STATE="VERIFY_SOURCE_FILE"
            ;;
        esac
        ;;

    VERIFY_SOURCE_FILE)
        test -f "$SCRIPT_DIR/$CUR_SCRIPT"
        case $? in
        0)
            STATE="VERIFY_SOURCE_NEXT"
            ;;
        *)
            ERR_MSG="Missing source script: $SCRIPT_DIR/$CUR_SCRIPT"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    PREPARE_TARGET_DIR)
        log_info "Creating target directory $INSTALL_DIR..."
        mkdir -p "$INSTALL_DIR"
        case $? in
        0)
            STATE="INSTALL_SCRIPTS_INIT"
            ;;
        *)
            ERR_MSG="Failed to create target directory $INSTALL_DIR"
            EXIT_CODE=1
            STATE="ERROR"
            ;;
        esac
        ;;

    INSTALL_SCRIPTS_INIT)
        REMAINING_SCRIPTS="$SCRIPTS_LIST"
        STATE="INSTALL_SCRIPT_NEXT"
        ;;

    INSTALL_SCRIPT_NEXT)
        case "$REMAINING_SCRIPTS" in
        "")
            STATE="DONE"
            ;;
        *" "*)
            CUR_SCRIPT="${REMAINING_SCRIPTS%% *}"
            REMAINING_SCRIPTS="${REMAINING_SCRIPTS#* }"
            STATE="INSTALL_SCRIPT_COPY"
            ;;
        *)
            CUR_SCRIPT="$REMAINING_SCRIPTS"
            REMAINING_SCRIPTS=""
            STATE="INSTALL_SCRIPT_COPY"
            ;;
        esac
        ;;

    INSTALL_SCRIPT_COPY)
        log_info "Installing $CUR_SCRIPT to $INSTALL_DIR..."
        cp -f "$SCRIPT_DIR/$CUR_SCRIPT" "$INSTALL_DIR/$CUR_SCRIPT"
        case $? in
        0)
            log_ok "Installed $INSTALL_DIR/$CUR_SCRIPT"
            STATE="INSTALL_SCRIPT_NEXT"
            ;;
        *)
            ERR_MSG="Failed to copy $CUR_SCRIPT to $INSTALL_DIR"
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
        log_ok "All scripts installed in $INSTALL_DIR."
        EXIT_CODE=0
        STATE="EXIT"
        ;;

    EXIT)
        exit "$EXIT_CODE"
        ;;

    esac
done
