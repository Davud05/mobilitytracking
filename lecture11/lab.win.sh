#!/usr/bin/env bash
# Windows + Git Bash helper (not part of the starter). Usage: source ./lab.win.sh
# lab.sh builds LAB_ROOT with `pwd -P`, which gives /c/Users/... in Git Bash; Docker for Windows needs C:/Users/...
# The supplied lab.sh stays unchanged; this file only overrides LAB_ROOT after sourcing it.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'
source "$(dirname -- "${BASH_SOURCE[0]}")/lab.sh"
LAB_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -W)"
# Same shorthand as the lab text, step 6.
report() { dotnet run --project src/MobilityTicketing.Reports -- "$@"; }
