#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script"
    case $? in
    0) . "$common_script" ;;
    esac
done

INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="common rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh"
REQUIRED_TOOLS="findmnt"

log_info "Checking root privileges..."
test "$(id -u)" -eq 0
case $? in
0) ;;
*)
    log_error "Run as root (e.g. sudo $0)"
    exit 1
    ;;
esac

log_info "Checking required tools..."
tools_required "$REQUIRED_TOOLS"
case $? in
0) ;;
*)
    log_error "Missing required tools: $REQUIRED_TOOLS"
    exit 1
    ;;
esac

log_info "Checking /boot mountpoint..."
findmnt -rn -M /boot >/dev/null 2>&1
case $? in
0) ;;
*)
    log_error "/boot is not mounted; aborting."
    exit 1
    ;;
esac

log_info "Verifying sources in $SCRIPT_DIR..."
for _item in $SCRIPTS_LIST; do
    test -e "$SCRIPT_DIR/$_item"
    case $? in
    0) ;;
    *)
        log_error "Missing source: $SCRIPT_DIR/$_item"
        exit 1
        ;;
    esac
done
log_ok "All sources verified."

log_info "Creating target directory $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
case $? in
0) ;;
*)
    log_error "Failed to create target directory $INSTALL_DIR"
    exit 1
    ;;
esac

for _item in $SCRIPTS_LIST; do
    log_info "Installing $_item to $INSTALL_DIR..."
    cp -fR "$SCRIPT_DIR/$_item" "$INSTALL_DIR/$_item"
    case $? in
    0)
        test -f "$INSTALL_DIR/$_item"
        case $? in
        0) chmod 0755 "$INSTALL_DIR/$_item" 2>/dev/null || true ;;
        esac
        log_ok "Installed $INSTALL_DIR/$_item"
        ;;
    *)
        log_error "Failed to copy $_item to $INSTALL_DIR"
        exit 1
        ;;
    esac
done

log_ok "All scripts installed in $INSTALL_DIR."
exit 0