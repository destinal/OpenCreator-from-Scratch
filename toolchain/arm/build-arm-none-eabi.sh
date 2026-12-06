#!/bin/sh
# SPDX-License-Identifier: MIT
# The controller chips' compiler and C library, built from Arm's own source snapshot of
# the Arm GNU Toolchain 13.2.Rel1 (the release whose prebuilt binaries OCFS used before,
# and the GCC the modding group's chip builds name): binutils 2.41, GCC 13.2.1, newlib
# 4.3.0 and newlib-nano (Kalico links -lc_nano). Configured as Arm's own build was
# (the configure lines in the prebuilt release's manifest), with these differences:
#   - the Cortex-M libraries only (--with-multilib-list=rmprofile; Arm adds the Cortex-A
#     ones): the chips are a Cortex-M7 and Cortex-M4s
#   - C only (Arm adds C++ and Fortran): Kalico's chip code is C
#   - no GDB; the build machine's own GMP, MPFR and MPC (they are part of the compiler
#     program, not of what it produces)
#   - its own version string, so that nothing it builds says it was built by Arm
#
#   build-arm-none-eabi.sh SNAPSHOT.tar.xz WORKDIR PREFIX [JOBS]
#
# Stages (each one is skipped when its .done file exists in WORKDIR): binutils, gcc1
# (the C compiler without a C library), newlib, gcc2 (the C compiler and libgcc with
# newlib), nano (newlib-nano, installed as libc_nano.a etc. beside newlib as Arm does).
# Run it under nice; it takes about 40 minutes at -j4.
set -eu
SNAP=$1; W=$2; P=$3; JOBS=${4:-4}
T=arm-none-eabi
PKGV="OCFS from Arm GNU Toolchain 13.2.Rel1 sources"  # (no comma: binutils puts it into a sed command)
mkdir -p "$W" "$P"
W=$(cd "$W" && pwd); P=$(cd "$P" && pwd)
S=$W/src
# The snapshot holds each component's tree side by side: GCC in the top folder named after
# the release, binutils in binutils-gdb, newlib in newlib-cygwin (and others this build does
# not use: glibc, Linux, GDB, GMP, ...).
GS=$S/arm-gnu-toolchain-src-snapshot-13.2.Rel1
BS=$S/binutils-gdb
NS=$S/newlib-cygwin
say() { printf '%s\n' "armtc: $*"; }

# GCC 13 and binutils 2.41 predate C23 and C++20 as defaults of the build machine's compiler
CC_HOST="${CC:-gcc} -std=gnu17"
CXX_HOST="${CXX:-g++} -std=gnu++17"
export CC="$CC_HOST" CXX="$CXX_HOST"
export PATH="$P/bin:$PATH"
# A source snapshot has no generated lexers: GCC's gengtype-lex.cc is made by the build
# machine's flex. Since flex 2.6.5 that file defines a macro yybegin, the name of one of
# gengtype's own functions: the macro is taken out again.
mkdir -p "$W/bin"
cat > "$W/bin/flex" <<'EOF2'
#!/bin/sh
out=
prev=
for a; do
    case $prev in -o) out=$a ;; esac
    case $a in -o?*) out=${a#-o} ;; esac
    prev=$a
done
PATH=$(printf '%s' "$PATH" | sed "s|^$(dirname "$0"):||") flex "$@" || exit $?
[ -z "$out" ] || [ ! -f "$out" ] || sed -i '/^#define yybegin(s)/d' "$out"
EOF2
chmod +x "$W/bin/flex"
export PATH="$W/bin:$PATH"

# what the compiler builds for the chips must not carry this machine's folder names
TFLAGS="-ffile-prefix-map=$S=/src -ffile-prefix-map=$W=/build"

if [ ! -f "$W/src.done" ]; then
    say "unpacking $(basename "$SNAP")"
    rm -rf "$S"; mkdir -p "$S"
    tar -xJf "$SNAP" -C "$S" "$(basename "$GS")" "$(basename "$BS")" "$(basename "$NS")" 2>"$W/unpack.log" ||
        { echo "armtc: the snapshot did not unpack, see $W/unpack.log" >&2; exit 1; }
    [ -x "$GS/configure" ] && [ -d "$GS/gcc" ] && [ -x "$BS/configure" ] && [ -d "$BS/gas" ] &&
        [ -x "$NS/configure" ] && [ -d "$NS/newlib" ] ||
        { echo "armtc: the snapshot is not laid out as expected" >&2; exit 1; }
    touch "$W/src.done"
fi

stage() {  # NAME: a fresh build folder
    B=$W/b-$1; rm -rf "$B"; mkdir -p "$B"; say "$1 (log $W/$1.log)"
}
done_() { touch "$W/$1.done"; }
skip() { [ -f "$W/$1.done" ] && say "$1: done before" ; }

OFF="--disable-gdb --disable-gdbserver --disable-sim --disable-gold --disable-gprofng --disable-werror"

# binutils (manifest: binutils_configure)
if ! skip binutils; then
    stage binutils
    ( cd "$B" && "$BS/configure" --target=$T --prefix="$P" --with-sysroot="$P/$T" \
        --enable-initfini-array --disable-nls --without-x --disable-gdbtk --without-tcl --without-tk \
        --enable-plugins $OFF --with-pkgversion="$PKGV" &&
      make -j"$JOBS" all-binutils all-gas all-ld && make install-binutils install-gas install-ld ) > "$W/binutils.log" 2>&1
    done_ binutils
fi

GCC_COMMON="--target=$T --prefix=$P --disable-shared --disable-nls --disable-threads --disable-tls
  --enable-checking=release --with-newlib --with-gnu-as --with-gnu-ld --with-sysroot=$P/$T
  --with-multilib-list=rmprofile
  --with-as=$P/bin/$T-as --with-ld=$P/bin/$T-ld $OFF"

# gcc1: the C compiler with no C library yet (manifest: gcc1_configure)
if ! skip gcc1; then
    stage gcc1
    # (GCC_COMMON is split into words on purpose; the version string with its spaces apart)
    ( cd "$B" && "$GS/configure" $GCC_COMMON --with-pkgversion="$PKGV" \
        --enable-languages=c --without-cloog --without-isl --without-headers &&
      make -j"$JOBS" all-gcc && make install-gcc ) > "$W/gcc1.log" 2>&1
    done_ gcc1
fi

NEWLIB_OFF="--disable-gcc --disable-libgcc --disable-binutils --disable-gas --disable-ld --disable-gprof
  --disable-libstdc++-v3 --disable-libssp --disable-libquadmath --disable-libgfortran --disable-libobjc
  --disable-libatomic --disable-libgomp --disable-libitm --disable-libsanitizer --disable-libvtv
  --disable-libbacktrace --disable-libcc1 --disable-lto-plugin --disable-zlib --disable-libiberty $OFF"

newlib_build() {  # NAME PREFIX CFLAGS CONFIGURE-OPTIONS...
    n=$1; pre=$2; cf=$3; shift 3
    stage "$n"
    ( cd "$B" && "$NS/configure" --target=$T --prefix="$pre" $NEWLIB_OFF "$@" &&
      make -j"$JOBS" CFLAGS_FOR_TARGET="$cf" all-target-newlib all-target-libgloss &&
      make install-target-newlib install-target-libgloss ) > "$W/$n.log" 2>&1
}

# newlib (manifest: newlib_configure)
if ! skip newlib; then
    newlib_build newlib "$P" "-g -O2 -ffunction-sections -fdata-sections $TFLAGS" \
        --disable-newlib-supplied-syscalls --enable-newlib-retargetable-locking \
        --enable-newlib-reent-check-verify --enable-newlib-io-long-long --enable-newlib-io-c99-formats \
        --enable-newlib-register-fini --enable-newlib-mb
    done_ newlib
fi

# gcc2: the C compiler and libgcc, with newlib's headers (manifest: gcc2_configure)
if ! skip gcc2; then
    stage gcc2
    ( cd "$B" && "$GS/configure" $GCC_COMMON --with-pkgversion="$PKGV" \
        --enable-languages=c --with-headers=yes --with-native-system-header-dir=/include &&
      make -j"$JOBS" CFLAGS_FOR_TARGET="-g -O2 $TFLAGS" all-gcc all-target-libgcc &&
      make install-gcc install-target-libgcc ) > "$W/gcc2.log" 2>&1
    done_ gcc2
fi

# newlib-nano (manifest: newlib_nano_configure), into its own prefix, then beside newlib
# under the names Arm's toolchain gives it
if ! skip nano; then
    PN=$W/nano-install; rm -rf "$PN"
    newlib_build nano "$PN" "-g -Os -ffunction-sections -fdata-sections $TFLAGS" \
        --disable-newlib-supplied-syscalls --enable-newlib-retargetable-locking \
        --enable-newlib-reent-check-verify --enable-newlib-nano-malloc --disable-newlib-unbuf-stream-opt \
        --enable-newlib-reent-small --disable-newlib-fseek-optimization --enable-newlib-nano-formatted-io \
        --disable-newlib-fvwrite-in-streamio --disable-newlib-wide-orient --enable-lite-exit \
        --enable-newlib-global-atexit
    ( cd "$PN/$T/lib" && find . -name libc.a ) | while read -r f; do
        d=$(dirname "$f")
        for l in c g rdimon; do
            [ -f "$PN/$T/lib/$d/lib$l.a" ] && cp "$PN/$T/lib/$d/lib$l.a" "$P/$T/lib/$d/lib${l}_nano.a"
        done
    done
    mkdir -p "$P/$T/include/newlib-nano"
    cp "$PN/$T/include/newlib.h" "$P/$T/include/newlib-nano/newlib.h"
    done_ nano
fi

"$P/bin/$T-gcc" --version | head -n 1
say "done: $P"
