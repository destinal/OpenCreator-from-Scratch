#!/bin/sh
# SPDX-License-Identifier: MIT
# CR6 on the target (BusyBox ash): /usr/prog/modules/soc_mcu.ko on OCFS's kernel. One line a
# vector; exit 0 only when all pass. If the module is not loaded yet it is loaded (as the boot
# does); nothing else changes.
#
#   v1-insmod      insmod soc_mcu.ko enable_jtag_debug=1 exits 0 (or the module is already
#                  loaded, as CR1 loads it at boot)
#   v2-again       a second insmod fails with "File exists"
#   v3-parameter   /sys/module/soc_mcu/parameters/enable_jtag_debug reads 1
#   v4-modinfo     the file's vermagic starts with this kernel's release; licence GPL

KO=/usr/prog/modules/soc_mcu.ko
fails=0
result() { if [ "$2" = 0 ]; then echo "PASS $1${3:+: $3}"; else echo "FAIL $1${3:+: $3}"; fails=$((fails + 1)); fi; }

if [ -d /sys/module/soc_mcu ]; then
    result v1-insmod 0 "already loaded at boot"
else
    out=$(insmod $KO enable_jtag_debug=1 2>&1); result v1-insmod $? "$out"
fi
out=$(insmod $KO enable_jtag_debug=1 2>&1); rc=$?
case $out in *"File exists"*|*"exists"*) [ $rc != 0 ] ;; *) false ;; esac; result v2-again $? "exit $rc: $out"
p=$(cat /sys/module/soc_mcu/parameters/enable_jtag_debug 2>/dev/null); [ "$p" = 1 ]; result v3-parameter $? "$p"
rel=$(uname -r)
vm=$(tr '\0' '\n' < $KO | sed -n 's/^vermagic=//p' | head -n 1)
lic=$(tr '\0' '\n' < $KO | sed -n 's/^license=//p' | head -n 1)
case $vm in "$rel "*) [ "$lic" = GPL ] ;; *) false ;; esac; result v4-modinfo $? "vermagic '$vm', kernel $rel, licence $lic"

echo "CR6: $fails failed"
[ $fails = 0 ]
