# The OCFS root file system

`./build.sh rootfs` builds `out/rootfs.squashfs` (about 11 MiB, zstd), the read-only root file
system written to the `rootfs` and `rootfs2` partitions (100 MiB each). It is built with
[Buildroot](https://buildroot.org) 2026.02.3 (the current LTS, pinned in `sources.lock`),
with this folder as a `BR2_EXTERNAL` tree and Ingenic's r6.0.0 MIPS toolchain as an external
toolchain.

## Why these choices

- **Ingenic's r6.0.0 toolchain (GCC 12.1, glibc 2.33).** FlashForge's root file system uses
  this C library, and OpenCreator's binaries are linked against it: python-hf
  (`ld-linux-mipsn8.so.1`, `libc.so.6`, `libm`, `libpthread`, `libdl`, `libutil`,
  `libatomic.so.1`) and Kalico's `c_helper.so`. GrumpyScreen is static, and Entware brings
  its own C library. Buildroot copies the toolchain's glibc, libgcc, libatomic and libstdc++
  into the image.
- **Target:** MIPS32 release 5, hard float, FPU in 64-bit mode, 2008 NaN, the same as the
  toolchain's defaults. Buildroot has no XBurst2 entry. XBurst2 runs MIPS32r5 code, and the
  kernel is built for MIPS32_R5.
- **Upstream Buildroot rather than the SDK's 2023.08.3** (plan Q17). The SDK's copy is an
  older branch that no longer gets fixes, and its host tools do not build with current host
  compilers (GCC 15 and later default to C23). OCFS does not use the SDK's own additions:
  Ingenic's prebuilt `libhardware2` tools have no source, and CR8 replaces the two that
  OpenCreator calls. Upstream's LTS gets security fixes, and its packages' sources are pinned
  by its own `package/*/*.hash` files. Downloads are kept in `dl/buildroot/`.

## What is in it

| | |
|---|---|
| init | BusyBox init, `/etc/init.d/rcS` running `S??*` in order, mdev |
| shell and tools | BusyBox 1.37 with Buildroot's configuration and `busybox.fragment`: no `devmem` (see below), plus `ntpd`, `taskset`, `timeout` and the other applets OpenCreator's scripts call, and `stat`, `pgrep`, `pkill`, `modinfo`, `nc`, `rfkill` and a few more everyday tools |
| storage | e2fsprogs (`mkfs.ext4`, `fsck.ext4`, `resize2fs`, ...), util-linux (`fdisk`, `sfdisk`, `blkid`, `lsblk`, `partx`, ...) |
| network | wpa_supplicant (nl80211, control socket, `wpa_cli`), `iw`, wireless-regdb, dhcpcd, BusyBox `udhcpc`, dropbear (SSH), curl with OpenSSL and CA certificates |
| libraries | glibc 2.33 and the GCC 12.1 runtime (toolchain: libgcc, libatomic, libstdc++, and also libgomp and libgfortran, which Buildroot's toolchain check wants declared because the toolchain has them), OpenSSL 3, zlib, libjpeg-turbo |
| OCFS | the init scripts and `mount_mmc_ext4.sh` (`overlay/`), the clean-room parts (below) |

Not in it, on purpose: FlashForge's kernel modules (no `/module_driver`, which the build
checks: OCFS's kernel has the SoC drivers built in, and FlashForge's modules crash it),
Ingenic's prebuilt tools, the adb gadget and the factory test, mjpg-streamer (the camera uses
ustreamer, plan Q6), Python (OpenCreator uses its own python-hf).

**No `devmem`.** OpenCreator turns on legacy-NaN support on FlashForge's kernels by writing a
byte into kernel memory at an address that only fits those kernels. OCFS's kernel has
`ieee754=relaxed` built in instead, so Entware's legacy-NaN programs run as they are. Without
the applet, a stray `busybox devmem` fails instead of corrupting the kernel. The build
checks that no `devmem` is installed in a folder on the PATH.

The on-target tests need to read registers (CR6's vectors read GPIO port B and a clock
register). For them the package `package/ocfs-regread` builds a small reader of our own
(`regread.c`, MIT), installed as `/usr/libexec/ocfs-tests/devmem`. Only `ocfs-run-tests` puts
that folder on the PATH. It maps `/dev/mem` read-only and refuses a value to write, so
nothing can change memory through it.

## Start-up

The same mount points and the same start-up order as the system OpenCreator was written for
(OpenCreator's `config-docs/CREATOR5_EARLY_BOOT.md`):

| Script | Does |
|---|---|
| `S01syslogd`, `S02klogd`, `S02sysctl` | Buildroot's |
| `S09usershare` | `mount_mmc_ext4.sh usershare /usr/prog/` |
| `S10bootlogo` | unblanks the frame buffer, draws `/usr/prog/logo.jpeg` (else `/etc/logo.jpeg`) with `cmd_jpeg_display` (CR8) when that is installed, backlight on |
| `S10mdev` | Buildroot's (mdev as hotplug daemon, module coldplug; the root file system has an empty `modules.dep`, so it loads nothing) |
| `S11modules` | Buildroot's (loads what `/etc/modules-load.d` lists: nothing) |
| `S11earlyhook` | runs `/usr/prog/module/driver.sh` if present: OpenCreator's early hook (mounts `/usr/data`, runs a recovery stick's script, starts OpenCreator) |
| `S21userdata` | `mount_mmc_ext4.sh userdata /usr/data/` (skipped if the early hook mounted it) |
| `S22firstboot` | when `/usr/prog` has no `app_startup.sh`: runs OCFS's first-boot program `/usr/share/ocfs/firstboot/firstboot.sh` (phase 4; until then it says that there is none) |
| `S22seedrng` | Buildroot's `S01seedrng`, moved after `S21userdata` by `post-build.sh`: the random seed is kept in `/usr/data/ocfs/seedrng` (`/etc/default/seedrng`) |
| `S40network` | Buildroot's (`lo`) |
| `S41dhcpcd` | Buildroot's (DHCP on any interface until `app_startup.sh` stops it, as on stock) |
| `S50crond` | BusyBox's (no jobs of OCFS's own) |
| `S50dropbear` | SSH. Host keys are made on the printer at its first start and kept in `/usr/data/ocfs/dropbear`. SFTP uses Entware's `/opt/libexec/sftp-server`, which OpenCreator installs, so OpenCreator's `06-sftp.sh` has nothing to patch |
| `S99appstartup` | runs `/usr/prog/app_startup.sh` (CR1) once with `/bin/sh`, in the background |

**`mount_mmc_ext4.sh NAME DIR`** (in `/usr/sbin`, on the PATH, because OpenCreator's
`driver.sh` calls it by name) finds the eMMC partition by its GPT name, checks it
(`fsck.ext4 -y`) and mounts it as ext4 with `-o sync`. A partition with no ext2/3/4 file
system is formatted first (`mkfs.ext4 -L NAME`), which is how first boot gets an empty
usershare and userdata. A partition that has a file system but does not mount is left alone
and reported. It is never formatted over, unlike Ingenic's sample script, which formats
whenever the mount fails.

The rest of `/etc` is Buildroot's: `/etc/profile` sources `/etc/profile.d/*.sh` (OpenCreator
links its login banner there), and `passwd`/`group` have Buildroot's standard users (root,
`www-data`, `nobody`, ...) plus `dhcpcd`. The root file system is read-only. CR1 copies `/etc`
to `/usr/prog/etc` at first start and bind-mounts it on `/etc`, which is how OpenCreator's
installer and scripts can change `/etc`. Changing state under `/var` goes to `/tmp` and
`/run` (tmpfs). `/opt` is the mount point for Entware (`/usr/data/bin/opt`).

## The clean-room parts (`cleanroom/`)

The package `package/ocfs-cleanroom` builds every `cleanroom/CR*/` folder that has a
`Makefile` and no `Kbuild`. A `Kbuild` folder is a kernel module (CR6), which
`./build.sh modules` builds. Each folder gets:

1. `make CC=... CFLAGS=... LDFLAGS=...`: the target's compiler and flags on the command
   line, so they override the Makefile's own. libjpeg(-turbo)'s headers and library are in
   the compiler's sysroot.
2. `make install DESTDIR=<root file system> PREFIX=/usr BINDIR=/usr/bin
   OCFS_SEED=/usr/share/ocfs/seed OCFS_USERSHARE=/usr/share/ocfs/seed/usershare
   OCFS_USERDATA=/usr/share/ocfs/seed/userdata`, if the Makefile has an `install` target.
   Without one, `cmd_pwm` and `cmd_jpeg_display` are copied to `/usr/bin` if they were built.

Programs that run from the root file system go into `$(DESTDIR)$(BINDIR)`: CR8's `cmd_pwm`
and `cmd_jpeg_display`, and CR1's `ocfs-ask-model`. Files whose place is on usershare
(`/usr/prog`) or userdata (`/usr/data`) go under `$(DESTDIR)$(OCFS_USERSHARE)` or
`$(DESTDIR)$(OCFS_USERDATA)`, laid out as on the printer: CR1's start-up script, CR2's
layout, CR3's defaults (`firmwareRes/config/`), CR4/CR5's flashers
(`PROGRAM/control/0.0.1/`). First boot copies them into place. The kernel modules from
`out/modules/` (`8821cu.ko`, `gt9xx_touch.ko`, and `soc_mcu.ko` once CR6 exists) are put in
the seed at `usershare/modules/` by `post-build.sh`.

## Files

| File | |
|---|---|
| `configs/ocfs_creator5_defconfig` | the Buildroot configuration |
| `busybox.fragment` | BusyBox applets on top of Buildroot's configuration |
| `dropbear-localoptions.h` | dropbear's SFTP server path |
| `overlay/` | the init scripts and `mount_mmc_ext4.sh` |
| `post-build.sh` | mount points, `/etc/os-release`, `/var/db` on tmpfs, `S22seedrng`, the empty `modules.dep`, the module seed, the tests, checks (no `/module_driver`, no `devmem`) |
| `package/ocfs-cleanroom/` | the clean-room parts' build |
| `package/ocfs-regread/` | the tests' read-only register reader |
| `external.desc`, `external.mk`, `Config.in` | the `BR2_EXTERNAL` tree |
