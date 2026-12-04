#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot: write /usr/prog/app_startup.sh (CR1) with the printer's model.
#
#   install-app-startup.sh TEMPLATE [ASK-COMMAND]
#
# The model, first found of (cleanroom/QUESTIONS.md Q1):
#   1. the MACHINE= line of an existing /usr/prog/app_startup.sh
#   2. /usr/data/ocfs-machine (one word)
#   3. ASK-COMMAND (default ocfs-ask-model: the touchscreen prompt), whose answer is then
#      saved to /usr/data/ocfs-machine so a reflash keeps it
# A model is Creator5 or Creator5Pro. OCFS_ROOT (empty on the printer) prefixes every path.
set -u

R=${OCFS_ROOT:-}
PROG=$R/usr/prog
SAVED=$R/usr/data/ocfs-machine
TEMPLATE=${1:?usage: install-app-startup.sh TEMPLATE [ASK-COMMAND]}
ASK=${2:-ocfs-ask-model}

say() { echo "install-app-startup: $*"; }

valid() { case ${1:-} in Creator5|Creator5Pro) return 0 ;; esac; return 1; }

machine_of() {  # FILE: the first MACHINE= value, as OpenCreator reads it
    sed -n 's/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p' "$1" 2>/dev/null | head -n 1
}

write_atomic() {  # FILE MODE: stdin to FILE through a temporary file in its folder
    tmp=$1.tmp.$$
    cat > "$tmp" && chmod "$2" "$tmp" && sync && mv "$tmp" "$1" && sync && return 0
    rm -f "$tmp"; return 1
}

m=
if [ -f "$PROG/app_startup.sh" ]; then
    m=$(machine_of "$PROG/app_startup.sh")
    valid "$m" && say "model $m from the existing app_startup.sh" || m=
fi
if [ -z "$m" ] && [ -f "$SAVED" ]; then
    m=$(tr -d ' \t\r\n' < "$SAVED")
    valid "$m" && say "model $m from /usr/data/ocfs-machine" || { say "ignoring /usr/data/ocfs-machine: '$m'"; m=; }
fi
if [ -z "$m" ]; then
    say "asking for the model on the touchscreen"
    m=$($ASK | tr -d ' \t\r\n')
    valid "$m" || { say "no valid answer from $ASK: '$m'" >&2; exit 1; }
    mkdir -p "$(dirname "$SAVED")"
    printf '%s\n' "$m" | write_atomic "$SAVED" 0644 || say "could not save /usr/data/ocfs-machine"
    say "model $m chosen on the touchscreen, saved"
fi

mkdir -p "$PROG"
sed "s/@MACHINE@/$m/" "$TEMPLATE" | write_atomic "$PROG/app_startup.sh" 0755 ||
    { say "could not write app_startup.sh" >&2; exit 1; }
say "wrote /usr/prog/app_startup.sh (MACHINE=$m)"
