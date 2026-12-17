#!/bin/sh

Log() {
    case "$1" in
    info) printf '%b[ INFO    ]%b %s\n' "$WHITE_BOLD" "$RESET" "$2" ;;
    ok) printf '%b[ SUCCESS ]%b %s\n' "$GREEN_BOLD" "$RESET" "$2" ;;
    warn) printf '%b[ WARNING ]%b %s\n' "$YELLOW_BOLD" "$RESET" "$2" ;;
    error) printf '%b[ ERROR   ]%b %s\n' "$RED_BOLD" "$RESET" "$2" >&2 ;;
    esac
}