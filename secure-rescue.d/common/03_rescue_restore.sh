#!/bin/sh
# shellcheck disable=SC2034

PromptDevice() {
    # Erwartet:
    #   $1 = Label (z. B. "ROOT", "BOOT", "DATA (/home/data)")
    #   $2 = Beispiel (z. B. "/dev/nvme0n1p2 or nvme0n1p2")
    #   $3 = Name der Zielvariable (z. B. "ROOT_DEV")
    #   $4 = Führender Umbruch ("newline" oder "")
    # Setzt bei Erfolg: genannte Variable ($3)
    # Setzt bei Fehler: ERR_MSG, EXIT_CODE

    _PD_LABEL="$1"
    _PD_EXAMPLE="$2"
    _PD_TARGET="$3"
    _PD_NEWLINE="$4"
    _PD_INPUT=""
    _PD_DEV=""

    case "$_PD_NEWLINE" in
    newline)
        printf "\n"
        ;;
    esac

    printf "Enter %s partition (e.g. %s): " "$_PD_LABEL" "$_PD_EXAMPLE"
    read -r _PD_INPUT

    case "$_PD_INPUT" in
    "")
        ERR_MSG="$_PD_LABEL partition is required."
        EXIT_CODE=1
        return 1
        ;;
    /dev/*)
        _PD_DEV="$_PD_INPUT"
        ;;
    *)
        _PD_DEV="/dev/$_PD_INPUT"
        ;;
    esac

    test -b "$_PD_DEV"
    case $? in
    0)
        eval "$_PD_TARGET=\$_PD_DEV"
        return 0
        ;;
    *)
        ERR_MSG="Block device does not exist: $_PD_DEV"
        EXIT_CODE=1
        return 1
        ;;
    esac
}

MountTarget() {
    # Erwartet:
    #   $1 = Quell-Device (z. B. "$ROOT_DEV")
    #   $2 = Ziel-Mountpoint (z. B. "$TARGET_ROOT")
    # Setzt bei Fehler: ERR_MSG, EXIT_CODE

    _MT_SRC="$1"
    _MT_DST="$2"

    log_info "Mounting $_MT_SRC on $_MT_DST..."
    mkdir -p "$_MT_DST"

    findmnt -rn -M "$_MT_DST" >/dev/null 2>&1
    case $? in
    0)
        log_warn "$_MT_DST is already mounted; skipping mount."
        return 0
        ;;
    esac

    mount "$_MT_SRC" "$_MT_DST"
    case $? in
    0)
        log_ok "Mounted $_MT_SRC on $_MT_DST."
        return 0
        ;;
    *)
        ERR_MSG="Failed to mount $_MT_SRC on $_MT_DST"
        EXIT_CODE=1
        return 1
        ;;
    esac
}
