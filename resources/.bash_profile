#!/bin/bash
################################################################################
# BASH_PROFILE
# Author: Jakob Janzen
# Last Modified: 2026-05-27
#
# ~/.bash_profile
################################################################################

# Prevent circular sourcing.
export ___SOURCED_BASH_PROFILE=1

# --- UNIVERSAL DISCOVERY BLOCK ---
# If I am the first one called, I assume the role of Master and source the others.
# If I am not the first, the Master has already set my guards, so I do nothing.

if [ -z "$___SOURCED_MASTER" ]; then
    export ___SOURCED_MASTER=1
    [ -f "$HOME/.bash_profile" ] && [ -z "$___SOURCED_BASH_PROFILE" ] && . "$HOME/.bash_profile"
    [ -f "$HOME/.profile" ] && [ -z "$___SOURCED_PROFILE" ] && . "$HOME/.profile"
    [ -f "$HOME/.bashrc" ] && [ -z "$___SOURCED_BASHRC" ] && . "$HOME/.bashrc"
fi

## USER HOME BINARY PATH
[[ -d "$HOME/bin" ]] && export PATH="$HOME/bin:$PATH"

## USER HOME LOCAL BINARY PATH
[[ ! -d "$HOME/.local/bin" ]] && mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

## PYTHON
export PYTHONSTARTUP="$HOME/.pythonrc"
