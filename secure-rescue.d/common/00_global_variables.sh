#!/bin/sh

# Shared status variables for sourced helpers and sub-operations
export ERR_MSG=""
export EXIT_CODE=0

# Shared tool lists populated across helper and main scripts
export REQUIRED_TOOLS
export REMAINING_TOOLS

export RESET='\033[0m'

export BLACK='\033[0;30m'
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[0;33m'
export BLUE='\033[0;34m'
export MAGENTA='\033[0;35m'
export CYAN='\033[0;36m'
export WHITE='\033[0;37m'

export BLACK_BOLD='\033[1;30m'
export RED_BOLD='\033[1;31m'
export GREEN_BOLD='\033[1;32m'
export YELLOW_BOLD='\033[1;33m'
export BLUE_BOLD='\033[1;34m'
export MAGENTA_BOLD='\033[1;35m'
export CYAN_BOLD='\033[1;36m'
export WHITE_BOLD='\033[1;37m'