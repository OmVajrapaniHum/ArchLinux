#!/bin/sh

# Enforce runtime preconditions before executing privileged or tool-dependent steps
Required() {
    case "$1" in
    root)
        Log info "Checking root..."
        if ! test "$(id -u)" -eq 0; then
            Log fail "Must run as root (e.g. sudo $0)."
            return 1
        fi
        ;;
    tools)
        Log info "Checking tools..."
        ToolsRequired "$2" || return 1
        ;;
    *)
        Log fail "Unknown requirement: $1"
        return 1
        ;;
    esac
}