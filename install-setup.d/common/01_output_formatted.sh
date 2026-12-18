#!/bin/sh

# Print formatted status lines; errors go to stderr for log separation
Log() {
    case "$1" in
    info) printf '%b[ INFO ]%b %s\n' "$WHITE_BOLD" "$RESET" "$2" ;;
    ok) printf '%b[ PASS ]%b %s\n' "$GREEN_BOLD" "$RESET" "$2" ;;
    warn) printf '%b[ WARN ]%b %s\n' "$YELLOW_BOLD" "$RESET" "$2" ;;
    error) printf '%b[ FAIL ]%b %s\n' "$RED_BOLD" "$RESET" "$2" >&2 ;;
    esac
}