#!/bin/sh
# SPDX-License-Identifier: MIT
# expect.h for bench.c: the results the kernels give on the build machine (its own
# compiler, -O1, strict IEEE: no fused multiply-add). Run again when bench.c's data change.
set -eu
cd "$(dirname "$0")"
R=${1:-40}
printf '#define EXPECT_ROUNDS %s\nstatic const unsigned long long expected[] = { 0 };\n' "$R" > expect.h
cc -O1 -ffp-contract=off -o /tmp/ocfs-bench-host bench.c tune.c
{ printf '/* made by make-expect.sh */\n#define EXPECT_ROUNDS %s\nstatic const unsigned long long expected[] = {\n' "$R"
  /tmp/ocfs-bench-host --expect; printf '};\n'; } > expect.h.new
mv expect.h.new expect.h; rm -f /tmp/ocfs-bench-host
