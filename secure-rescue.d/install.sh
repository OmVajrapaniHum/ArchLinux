#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
for common_script in "$SCRIPT_DIR"/common/*.sh; do
    test -f "$common_script" && . "$common_script"
done

INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="common rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh README.txt"
REQUIRED_TOOLS="findmnt"

Required root || exit 1
Required tools "$REQUIRED_TOOLS" || exit 1

# --- Pre-flight and source verification ---

# Ensure /boot is mounted so scripts stay available from rescue/boot media.
Log info "Checking /boot mount..."
findmnt -rn -M /boot >/dev/null 2>&1 || {
    Log error "/boot not mounted."
    exit 1
}

# Verify all scripts and helpers exist before modifying /boot/scripts.
Log info "Checking sources in $SCRIPT_DIR..."
for _item in $SCRIPTS_LIST; do
    [ -e "$SCRIPT_DIR/$_item" ] || {
        Log error "Missing source: $SCRIPT_DIR/$_item"
        exit 1
    }
done
Log ok "Sources verified."

# --- Deployment to /boot/scripts ---

Log info "Preparing $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR" || {
    Log error "Cannot create $INSTALL_DIR."
    exit 1
}

for _item in $SCRIPTS_LIST; do
    Log info "Installing $_item..."
    # Remove stale files or directories first for a clean replacement.
    rm -rf "${INSTALL_DIR:?}/$_item" 2>/dev/null || true
    cp -fR "$SCRIPT_DIR/$_item" "$INSTALL_DIR/$_item" || {
        Log error "Copy failed: $_item"
        exit 1
    }
    # Preserve execute permissions for standalone scripts.
    test -f "$INSTALL_DIR/$_item" && chmod 0755 "$INSTALL_DIR/$_item" 2>/dev/null || true
    Log ok "Installed $_item."
done

Log ok "Installed all scripts to $INSTALL_DIR."
exit 0