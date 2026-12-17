#!/bin/sh

# Enforce runtime preconditions before executing privileged or tool-dependent steps
Required() {
    case "$1" in
    root)
        Log info "Checking root..."
        [ "$(id -u)" -eq 0 ] || {
            Log error "Must run as root (e.g. sudo $0)."
            return 1
        }
        ;;
    tools)
        Log info "Checking tools..."
        tools_required "$2" || {
            Log error "Missing tools: $2"
            return 1
        }
        ;;
    esac
}