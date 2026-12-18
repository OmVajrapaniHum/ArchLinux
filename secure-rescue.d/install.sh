#!/bin/sh
# shellcheck disable=SC1007,SC1090,SC2319

# --- Configuration ---

INSTALL_DIR="/boot/scripts"
SCRIPTS_LIST="common rescue-restore.sh restore-system.sh setup-archiso-rescue.sh snapshot-system.sh README.txt"
REQUIRED_TOOLS="findmnt"

# --- Runtime state ---

SCRIPT_DIR=""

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

    # Ensure /boot is mounted so scripts stay available from rescue/boot media.
    Log info "Checking /boot mount..."
    if ! findmnt -rn -M /boot >/dev/null 2>&1; then
        Log fail "/boot not mounted."
        return 1
    fi

    # Verify all scripts and helpers exist before modifying /boot/scripts.
    Log info "Checking sources in $SCRIPT_DIR..."
    for _item in $SCRIPTS_LIST; do
        if ! test -e "$SCRIPT_DIR/$_item"; then
            Log fail "Missing source: $SCRIPT_DIR/$_item"
            return 1
        fi
    done
    Log pass "Sources verified."
}

DeployScripts() {
    Log info "Preparing $INSTALL_DIR..."
    if ! mkdir -p "$INSTALL_DIR"; then
        Log fail "Cannot create $INSTALL_DIR."
        return 1
    fi

    for _item in $SCRIPTS_LIST; do
        Log info "Installing $_item..."
        # Remove stale files or directories first for a clean replacement.
        rm -rf "${INSTALL_DIR:?}/$_item" 2>/dev/null || true
        if ! cp -fR "$SCRIPT_DIR/$_item" "$INSTALL_DIR/$_item"; then
            Log fail "Copy failed: $_item"
            return 1
        fi
        # Preserve execute permissions for standalone scripts.
        test -f "$INSTALL_DIR/$_item" && chmod 0755 "$INSTALL_DIR/$_item" 2>/dev/null || true
        Log pass "Installed $_item."
    done

    Log pass "Installed all scripts to $INSTALL_DIR."
}

Main() {
    LoadCommon || return $?
    CheckPreconditions || return $?
    DeployScripts || return $?
}

# --- Execution ---

Main "$@"
exit $?