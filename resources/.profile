#!/bin/sh
################################################################################
# PROFILE
# Author: Jakob Janzen
# Last Modified: 2026-05-27
#
# ~/.profile
################################################################################

# Prevent circular sourcing.
export ___SOURCED_PROFILE=1

# --- UNIVERSAL DISCOVERY BLOCK ---
# If I am the first one called, I assume the role of Master and source the others.
# If I am not the first, the Master has already set my guards, so I do nothing.

if [ -z "$___SOURCED_MASTER" ]; then
    export ___SOURCED_MASTER=1
    [ -f "$HOME/.bash_profile" ] && [ -z "$___SOURCED_BASH_PROFILE" ] && . "$HOME/.bash_profile"
    [ -f "$HOME/.profile" ] && [ -z "$___SOURCED_PROFILE" ] && . "$HOME/.profile"
    [ -f "$HOME/.bashrc" ] && [ -z "$___SOURCED_BASHRC" ] && . "$HOME/.bashrc"
fi

# Ensure paths are exported so child processes inherit them correctly
if [ -d "$HOME/.local/bin" ]; then
    PATH="$HOME/.local/bin:$PATH"
fi

if [ -d "$HOME/bin" ]; then
    PATH="$HOME/.bin:$PATH"
fi

export PATH

export GTK_OVERLAY_SCROLLING=0
