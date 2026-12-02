#!/bin/bash
################################################################################
# BASHRC
# Author: Jakob Janzen
# Last Modified: 2026-05-27
#
# ~/.bashrc
################################################################################

# Prevent circular sourcing.
export ___SOURCED_BASHRC=1

# --- UNIVERSAL DISCOVERY BLOCK ---
# If I am the first one called, I assume the role of Master and source the others.
# If I am not the first, the Master has already set my guards, so I do nothing.

if [ -z "$___SOURCED_MASTER" ]; then
    export ___SOURCED_MASTER=1
    [ -f "$HOME/.bash_profile" ] && [ -z "$___SOURCED_BASH_PROFILE" ] && . "$HOME/.bash_profile"
    [ -f "$HOME/.profile" ] && [ -z "$___SOURCED_PROFILE" ] && . "$HOME/.profile"
    [ -f "$HOME/.bashrc" ] && [ -z "$___SOURCED_BASHRC" ] && . "$HOME/.bashrc"
fi

case $- in
*i*) ;;
*) return ;;
esac

export HISTCONTROL=ignoreboth
export HISTSIZE=1000
export HISTFILESIZE=2000
export HISTTIMEFORMAT="%Y-%m-%d %H:%M:%S "

shopt -s autocd
shopt -s cdspell
shopt -s checkwinsize
shopt -s dirspell
shopt -s globstar
shopt -s histappend
shopt -s histverify

if [[ "$EUID" -eq 0 ]]; then
  PC="31"
else
  PC="32"
fi

export PS1="\[\e[01;${PC}m\]\u@\h\[\e[00m\]:\[\e[01;34m\]\w\[\e[01;${PC}m\]\\$ \[\e[0m\]"

if [[ -x /usr/bin/dircolors ]]; then
  eval "$(dircolors -b)"
  alias ls='ls --color=auto'
fi

if [[ -f ~/.bash_aliases ]]; then
  # shellcheck disable=SC1090,SC1091
  . ~/.bash_aliases
fi

# Enable bash completion (Arch Linux specific)
if ! shopt -oq posix && [[ -f /usr/share/bash-completion/bash_completion ]]; then
  # shellcheck disable=SC1091
  . /usr/share/bash-completion/bash_completion
fi

# Idempotent XDG export
if [[ ":$XDG_DATA_DIRS:" != *":/var/lib/flatpak/exports/share:"* ]]; then
  export XDG_DATA_DIRS=$XDG_DATA_DIRS:/var/lib/flatpak/exports/share:/usr/local/share:/usr/share
fi

alias ytd='yt-dlp -f bv+ba/b --cookies-from-browser firefox -o "~/Downloads/Video/%(title)s.%(ext)s"'

