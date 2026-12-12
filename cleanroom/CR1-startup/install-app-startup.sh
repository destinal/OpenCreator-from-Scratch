#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot: write /usr/prog/app_startup.sh (CR1) with the printer's model.
#
#   install-app-startup.sh TEMPLATE
#
# The model, first found of (cleanroom/CR1-startup.md, amendment A2):
#   1. /usr/data/ocfs-machine (one word): first boot writes the model the package was
#      built for there (firstboot/steps/model.sh)
#   2. the MACHINE= line of an existing /usr/prog/app_startup.sh (a package that names no
#      model, on a printer that has one)
# Nothing is asked. With neither, nothing is written and the exit status is 1.
# A model is Creator5 or Creator5Pro. OCFS_ROOT (empty on the printer) prefixes every path.
set -u

R=${OCFS_ROOT:-}
PROG=$R/usr/prog
SAVED=$R/usr/data/ocfs-machine
TEMPLATE=${1:?usage: install-app-startup.sh TEMPLATE}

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
if [ -f "$SAVED" ]; then
    m=$(tr -d ' \t\r\n' < "$SAVED")
    valid "$m" && say "model $m from /usr/data/ocfs-machine" || { say "ignoring /usr/data/ocfs-machine: '$m'"; m=; }
fi
if [ -z "$m" ] && [ -f "$PROG/app_startup.sh" ]; then
    m=$(machine_of "$PROG/app_startup.sh")
    valid "$m" && say "model $m from the existing app_startup.sh" || m=
fi
if [ -z "$m" ]; then
    say "the printer's model is not known: write the package made for it (OCFS-creator5-<version>.ingenic for the Creator 5, OCFS-creator5pro-<version>.ingenic for the Creator 5 Pro)" >&2
    exit 1
fi

mkdir -p "$PROG"
sed "s/@MACHINE@/$m/" "$TEMPLATE" | write_atomic "$PROG/app_startup.sh" 0755 ||
    { say "could not write app_startup.sh" >&2; exit 1; }
say "wrote /usr/prog/app_startup.sh (MACHINE=$m)"
