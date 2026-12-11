#!/bin/sh

log_info() {
    printf '%b[ INFO    ]%b %s\n' "$WHITE_BOLD" "$RESET" "$1"
}

log_ok() {
    printf '%b[ SUCCESS ]%b %s\n' "$GREEN_BOLD" "$RESET" "$1"
}

log_warn() {
    printf '%b[ WARNING ]%b %s\n' "$YELLOW_BOLD" "$RESET" "$1"
}

log_error() {
    printf '%b[ ERROR   ]%b %s\n' "$RED_BOLD" "$RESET" "$1" >&2
}
