#!/bin/sh
# shellcheck disable=SC2034

PromptDevice() {
    # $1 = Label, $2 = Beispiel, $3 = Zielvariable, $4 = "newline" oder ""

    case "$4" in
    newline) printf "\n" ;;
    esac

    printf "Enter %s partition (e.g. %s): " "$1" "$2"
    read -r _pd_input

    case "$_pd_input" in
    "")
        ERR_MSG="$1 partition is required."
        EXIT_CODE=1
        return 1
        ;;
    /dev/*) _pd_dev="$_pd_input" ;;
    *) _pd_dev="/dev/$_pd_input" ;;
    esac

    test -b "$_pd_dev"
    case $? in
    0)
        eval "$3=\$_pd_dev"
        return 0
        ;;
    *)
        ERR_MSG="Block device does not exist: $_pd_dev"
        EXIT_CODE=1
        return 1
        ;;
    esac
}

MountTarget() {
    # $1 = Quell-Device, $2 = Ziel-Mountpoint

    log_info "Mounting $1 on $2..."
    mkdir -p "$2"
    case $? in
    0) ;;
    *)
        ERR_MSG="Failed to create mountpoint $2"
        EXIT_CODE=1
        return 1
        ;;
    esac

    findmnt -rn -M "$2" >/dev/null 2>&1
    case $? in
    0)
        log_warn "$2 is already mounted; skipping mount."
        return 0
        ;;
    esac

    mount "$1" "$2"
    case $? in
    0)
        log_ok "Mounted $1 on $2."
        return 0
        ;;
    *)
        ERR_MSG="Failed to mount $1 on $2"
        EXIT_CODE=1
        return 1
        ;;
    esac
}