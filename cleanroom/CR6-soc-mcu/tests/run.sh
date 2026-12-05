#!/bin/sh
# SPDX-License-Identifier: MIT
# CR6 on the target (BusyBox ash, needs devmem): /usr/prog/modules/soc_mcu.ko on OCFS's
# kernel, with amendment A1. One line a vector; exit 0 only when all pass. If the module is not
# loaded yet, it is loaded first with enable_jtag_debug=0 (vector 7), removed, and loaded with
# 1, as the boot does; otherwise vector 7 needs a fresh boot and is skipped.
#
#   v1-insmod      insmod soc_mcu.ko enable_jtag_debug=1 exits 0 (or it was loaded at boot)
#   v2-again       a second insmod fails with "File exists"
#   v3-parameter   /sys/module/soc_mcu/parameters/enable_jtag_debug reads 1
#   v4-modinfo     the file's vermagic starts with this kernel's release; licence GPL
#   v5-pins        port B (0x13602000): PB00-PB03 in function 2 (INT 0, MSK 0, PAT1 1, PAT0 0);
#                  with vector 7 run, the other port B bits of those registers unchanged
#   v6-clock-bit   bit 31 of 0x12200FE0 clear
#   v7-off         with enable_jtag_debug=0: the port B registers and 0x12200FE0 unchanged
#   v8-no-ttyM     no /dev/ttyM*

KO=/usr/prog/modules/soc_mcu.ko
PB=0x13602000
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }
skip() { echo "SKIP $1${2:+: $2}"; }
rd() { devmem "$1" 32; }
regs() { echo "$(rd $((PB + 0x10))) $(rd $((PB + 0x20))) $(rd $((PB + 0x30))) $(rd $((PB + 0x40))) $(rd 0x12200FE0)"; }

before=
if [ -d /sys/module/soc_mcu ]; then
    result v1-insmod 0 "already loaded at boot"
    skip v7-off "the module was loaded at boot; needs a fresh boot without it"
else
    before=$(regs)
    out=$(insmod $KO enable_jtag_debug=0 2>&1); rc=$?
    after=$(regs)
    [ $rc = 0 ] && [ "$before" = "$after" ]; result v7-off $? "exit $rc; before $before; after $after"
    rmmod soc_mcu 2>/dev/null
    out=$(insmod $KO enable_jtag_debug=1 2>&1); result v1-insmod $? "$out"
fi
out=$(insmod $KO enable_jtag_debug=1 2>&1); rc=$?
case $out in *exists*) [ $rc != 0 ] ;; *) false ;; esac; result v2-again $? "exit $rc: $out"
p=$(cat /sys/module/soc_mcu/parameters/enable_jtag_debug 2>/dev/null); [ "$p" = 1 ]; result v3-parameter $? "$p"
rel=$(uname -r)
vm=$(tr '\0' '\n' < $KO | sed -n 's/^vermagic=//p' | head -n 1)
lic=$(tr '\0' '\n' < $KO | sed -n 's/^license=//p' | head -n 1)
case $vm in "$rel "*) [ "$lic" = GPL ] ;; *) false ;; esac; result v4-modinfo $? "vermagic '$vm', kernel $rel, licence $lic"

set -- $(regs)
int=$(($1)); msk=$(($2)); pat1=$(($3)); pat0=$(($4)); clk=$(($5))
ok=0
[ $((int & 15)) = 0 ] && [ $((msk & 15)) = 0 ] && [ $((pat1 & 15)) = 15 ] && [ $((pat0 & 15)) = 0 ] || ok=1
if [ -n "$before" ]; then
    set -- $before
    [ $((int & ~15)) = $(($1 & ~15)) ] && [ $((msk & ~15)) = $(($2 & ~15)) ] &&
        [ $((pat1 & ~15)) = $(($3 & ~15)) ] && [ $((pat0 & ~15)) = $(($4 & ~15)) ] || ok=1
fi
result v5-pins $ok "INT $(printf 0x%08x $int) MSK $(printf 0x%08x $msk) PAT1 $(printf 0x%08x $pat1) PAT0 $(printf 0x%08x $pat0)"
[ $((clk & 0x80000000)) = 0 ]; result v6-clock-bit $? "0x12200FE0 = $(printf 0x%08x $clk)"
ls /dev/ttyM* > /dev/null 2>&1 && result v8-no-ttyM 1 "$(ls /dev/ttyM*)" || result v8-no-ttyM 0

echo "CR6: $fails failed"
[ $fails = 0 ]
