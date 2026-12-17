#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="common rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh"
REQUIRED_TOOLS="findmnt"

Log info "Checking root privileges..."
if [ "$(id -u)" -ne 0 ]; then
    Log error "Run as root (e.g. sudo $0)"
    exit 1
fi

Log info "Checking required tools..."
tools_required "$REQUIRED_TOOLS" || {
    Log error "Missing required tools: $REQUIRED_TOOLS"
    exit 1
}

Log info "Checking /boot mountpoint..."
findmnt -rn -M /boot >/dev/null 2>&1 || {
    Log error "/boot is not mounted; aborting."
    exit 1
}

Log info "Verifying sources in $SCRIPT_DIR..."
for _item in $SCRIPTS_LIST; do
    if [ ! -e "$SCRIPT_DIR/$_item" ]; then
        Log error "Missing source: $SCRIPT_DIR/$_item"
        exit 1
    fi
done
Log ok "All sources verified."

Log info "Creating target directory $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR" || {
    Log error "Failed to create target directory $INSTALL_DIR"
    exit 1
}

for _item in $SCRIPTS_LIST; do
    Log info "Installing $_item to $INSTALL_DIR..."
    cp -fR "$SCRIPT_DIR/$_item" "$INSTALL_DIR/$_item" || {
        Log error "Failed to copy $_item to $INSTALL_DIR"
        exit 1
    }
    test -f "$INSTALL_DIR/$_item" && chmod 0755 "$INSTALL_DIR/$_item" 2>/dev/null || true
    Log ok "Installed $INSTALL_DIR/$_item"
done

Log ok "All scripts installed in $INSTALL_DIR."
exit 0