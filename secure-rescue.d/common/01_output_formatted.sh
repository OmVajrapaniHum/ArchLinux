#!/bin/sh

# Print formatted status lines; errors go to stderr for log separation
Log() {
    case "$1" in
    info) echo "[ INFO ] $2" ;;
    pass) echo "[ PASS ] $2" ;;
    warn) echo "[ WARN ] $2" ;;
    fail) echo "[ FAIL ] $2" >&2 ;;
    esac
}