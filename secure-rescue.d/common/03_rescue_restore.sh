#!/bin/sh
# shellcheck disable=SC2034

# Prompt for a block device path and assign it to the caller's target variable name
PromptDevice() {
    # $1 = Label, $2 = Beispiel, $3 = Zielvariable, $4 = "newline" oder ""

    [ "$4" = "newline" ] && printf "\n"

    printf "Enter %s partition (e.g. %s): " "$1" "$2"
    read -r _pd_input

    # Accept either full /dev paths or bare device names like sdc3
    case "$_pd_input" in
    "")
        ERR_MSG="$1 partition required."
        EXIT_CODE=1
        return 1
        ;;
    /dev/*) _pd_dev="$_pd_input" ;;
    *) _pd_dev="/dev/$_pd_input" ;;
    esac

    if [ ! -b "$_pd_dev" ]; then
        ERR_MSG="Missing block device: $_pd_dev"
        EXIT_CODE=1
        return 1
    fi

    # Indirect assignment to support dynamic variable names passed in $3
    eval "$3=\$_pd_dev"
    return 0
}

# Create mountpoint if needed and mount the block device idempotently
MountTarget() {
    # $1 = Quell-Device, $2 = Ziel-Mountpoint

    Log info "Mounting $1 on $2..."
    mkdir -p "$2" || {
        ERR_MSG="Cannot create mountpoint: $2"
        EXIT_CODE=1
        return 1
    }

    # Avoid failing if the rescue/target mountpoint is already active
    if findmnt -rn -M "$2" >/dev/null 2>&1; then
        Log warn "$2 already mounted; skipped."
        return 0
    fi

    mount "$1" "$2" || {
        ERR_MSG="Mount failed: $1 -> $2"
        EXIT_CODE=1
        return 1
    }

    Log ok "Mounted $1 on $2."
    return 0
}