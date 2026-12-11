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

INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="common rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh"
REQUIRED_TOOLS="findmnt"

EXIT_CODE=0
ERR_MSG=""
REMAINING_TOOLS=""
REMAINING_SCRIPTS=""
CUR_SCRIPT=""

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
            ERR_MSG="Run as root (e.g. sudo $0)"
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
            STATE="CHECK_BOOT_MOUNT"
            ;;
        *)
            ERR_MSG="Missing required tools: $REMAINING_TOOLS"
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
        test -e "$SCRIPT_DIR/$CUR_SCRIPT"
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
        cp -fR "$SCRIPT_DIR/$CUR_SCRIPT" "$INSTALL_DIR/$CUR_SCRIPT"
        case $? in
        0)
            test -f "$INSTALL_DIR/$CUR_SCRIPT"
            case $? in
            0)
                chmod 0755 "$INSTALL_DIR/$CUR_SCRIPT" 2>/dev/null || true
                ;;
            esac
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
