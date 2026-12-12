#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS: which printer this is, the Creator 5 or the Creator 5 Pro (docs/plan.md Q1).
#
# Each OCFS package is built for one model (OCFS-creator5-<version>.ingenic,
# OCFS-creator5pro-<version>.ingenic). The packer writes the model into the ota partition,
# in the sector after the boot flag: "ocfs-model=Creator5" or "ocfs-model=Creator5Pro" and a
# newline (ingenic/pack.py; the boot stage reads only the flag's sector). Nothing is asked.
#
#   model.sh package   prints the model the package names, or nothing (a package made
#                      without one, or an ota partition written by something else)
#   model.sh set       first boot: the package's model becomes the printer's, kept in
#                      /usr/data/ocfs-machine, where CR1's installer takes it from
#                      (cleanroom/CR1-startup/install-app-startup.sh). Exit 0, with one line
#                      for the console; 3 when the package is for the other model, with the
#                      lines to say (nothing is written then)
#   model.sh stock     prints the model FlashForge's own firmware gave the printer, or
#                      nothing: the MACHINE= line of its start-up script (on usershare, or the
#                      copy first boot keeps in /usr/prog/before-ocfs/), never one OCFS wrote
#
# The check for a wrong package: a printer coming from FlashForge's firmware has that
# firmware's start-up script, made for its model by FlashForge (a different script for each
# model). If it names the other model, the package was the wrong one, and nothing is set up.
# A printer with no such script (an erased printer, or one set up by OCFS before) has
# nothing to check against: the boards of the two models cannot be told apart before
# Klipper runs (cleanroom/CR1-startup.md, "Open question: which model"), so the package's
# model is taken as it is. Writing the other package changes the model.
#
# OCFS_ROOT (empty on the printer) prefixes every path; OCFS_OTA names a file to read as the
# ota partition (the host tests use both).
set -u

R=${OCFS_ROOT:-}
PROG=$R/usr/prog
SAVED=$R/usr/data/ocfs-machine
OCFS_LINE='# OCFS /usr/prog/app_startup.sh'

valid() { case ${1:-} in Creator5|Creator5Pro) return 0 ;; esac; return 1; }
name_of() { case $1 in Creator5) echo "Creator 5" ;; Creator5Pro) echo "Creator 5 Pro" ;; esac; }
file_of() {  # MODEL: the package for it
    v=$(cat "$R/etc/ocfs-version" 2>/dev/null || echo '<version>')
    echo "OCFS-$(echo "$1" | tr 'A-Z' 'a-z')-$v.ingenic"
}

ota_dev() {
    if [ -n "${OCFS_OTA:-}" ]; then echo "$OCFS_OTA"; return 0; fi
    for u in /sys/class/block/mmcblk0p*/uevent; do
        [ -f "$u" ] || continue
        grep -qx 'PARTNAME=ota' "$u" && { echo "/dev/$(sed -n 's/^DEVNAME=//p' "$u")"; return 0; }
    done
    return 1
}

package_model() {
    dev=$(ota_dev) || return 0
    m=$(dd if="$dev" bs=512 skip=1 count=1 2>/dev/null | tr -d '\000' | sed -n 's/^ocfs-model=//p' | head -n 1)
    valid "$m" && echo "$m"
    return 0
}

machine_of() {  # FILE: the first MACHINE= value, as OpenCreator reads it
    sed -n 's/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p' "$1" 2>/dev/null | head -n 1
}

stock_model() {
    for f in "$PROG/app_startup.sh" "$PROG/before-ocfs/app_startup.sh"; do
        [ -f "$f" ] || continue
        grep -qF "$OCFS_LINE" "$f" && continue
        m=$(machine_of "$f")
        valid "$m" && { echo "$m"; return 0; }
    done
    return 0
}

set_model() {
    pm=$(package_model)
    if [ -z "$pm" ]; then
        echo "the package names no model: the printer keeps the one it has"
        return 0
    fi
    st=$(stock_model)
    if [ -n "$st" ] && [ "$st" != "$pm" ]; then
        echo "WRONG PACKAGE: this package is for the $(name_of "$pm"), but this printer's FlashForge firmware says it is a $(name_of "$st")"
        echo "nothing was set up: write $(file_of "$st") onto this printer instead"
        return 3
    fi
    was=$(tr -d ' \t\r\n' 2>/dev/null < "$SAVED")
    if [ "$was" != "$pm" ]; then
        mkdir -p "$(dirname "$SAVED")"
        printf '%s\n' "$pm" > "$SAVED.new" && mv "$SAVED.new" "$SAVED" ||
            { echo "FAILED: cannot write /usr/data/ocfs-machine"; return 1; }
    fi
    case $was in
    ''|"$pm") echo "model $pm, from the package" ;;
    *) echo "model $pm, from the package (it was $was)" ;;
    esac
    return 0
}

case ${1:-} in
package) package_model ;;
stock) stock_model ;;
set) set_model ;;
*) echo "usage: model.sh package|set|stock" >&2; exit 1 ;;
esac
