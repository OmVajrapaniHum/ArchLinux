#!/bin/sh

# Prompt for a block device path and assign it to the caller's target variable name.
PromptDevice() {
    # $1 = Label, $2 = Example, $3 = Target variable name, $4 = "newline" or ""

    test "$4" = "newline" && printf "\n"

    printf "Enter %s partition (e.g. %s): " "$1" "$2"
    read -r _pd_input

    # Accept either full /dev paths or bare device names like sdc3.
    case "$_pd_input" in
    "")
        Log error "$1 partition required."
        return 1
        ;;
    /dev/*) _pd_dev="$_pd_input" ;;
    *) _pd_dev="/dev/$_pd_input" ;;
    esac

    if ! test -b "$_pd_dev"; then
        Log error "Missing block device: $_pd_dev"
        return 1
    fi

    # Indirect assignment to support dynamic variable names passed in $3.
    eval "$3=\$_pd_dev"
    return 0
}

# Create mountpoint if needed and mount the block device idempotently.
MountTarget() {
    # $1 = Source device, $2 = Target mountpoint

    Log info "Mounting $1 on $2..."
    if ! mkdir -p "$2"; then
        Log error "Cannot create mountpoint: $2"
        return 1
    fi

    # Avoid failing if the rescue/target mountpoint is already active.
    if findmnt -rn -M "$2" >/dev/null 2>&1; then
        Log warn "$2 already mounted; skipped."
        return 0
    fi

    if ! mount "$1" "$2"; then
        Log error "Mount failed: $1 -> $2"
        return 1
    fi

    Log pass "Mounted $1 on $2."
    return 0
}