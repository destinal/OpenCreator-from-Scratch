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
| web server | nginx (Buildroot's stable version, with its default HTTP modules). OpenCreator starts `/usr/prog/nginx/sbin/nginx`, which first boot makes a link to it, with OCFS's own `nginx.conf` (`firstboot/usershare/nginx/conf/`) |
| more tools | what the stock system has and people use on a printer: see "Commands" below |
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
| `S10firstboot` | when usershare was not set up by this OCFS version (`/usr/prog/.ocfs-firstboot`): mounts userdata and runs OCFS's first-boot program `/usr/share/ocfs/firstboot/firstboot.sh` (below). It runs before S11 on purpose: nothing from a usershare that FlashForge's firmware filled may run or load first |
| `S10mdev` | Buildroot's (mdev as hotplug daemon, module coldplug; the root file system has an empty `modules.dep`, so it loads nothing) |
| `S11modules` | Buildroot's (loads what `/etc/modules-load.d` lists: nothing) |
| `S11earlyhook` | runs `/usr/prog/module/driver.sh` if present: OpenCreator's early hook (mounts `/usr/data`, runs a recovery stick's script, starts OpenCreator) |
| `S21userdata` | `mount_mmc_ext4.sh userdata /usr/data/` (skipped if the early hook mounted it) |
| `S22seedrng` | Buildroot's `S01seedrng`, moved after `S21userdata` by `post-build.sh`: the random seed is kept in `/usr/data/ocfs/seedrng` (`/etc/default/seedrng`) |
| `S40nginxdirs` | makes nginx's log and cache folders under `/var` (in memory). nginx itself is started by OpenCreator from `/usr/prog/nginx` |
| `S40network` | Buildroot's (`lo`) |
| `S41dhcpcd` | Buildroot's (DHCP on any interface until `app_startup.sh` stops it, as on stock) |
| `S50crond` | BusyBox's (no jobs of OCFS's own) |
| `S50dropbear` | SSH. Host keys are made on the printer at its first start and kept in `/usr/data/ocfs/dropbear`. SFTP uses Entware's `/opt/libexec/sftp-server`, which OpenCreator installs, so OpenCreator's `06-sftp.sh` has nothing to patch |
| `S96ocfsmcu` | the four controller chips (`firstboot/steps/mcu.sh`, docs/chips.md): leaves the chips not yet flashed with this root file system's images (`/usr/share/ocfs/seed/mcu`) for OpenCreator's start-up to flash at this power-on, and looks, in the background, at what the chips report once Klipper is up |
| `S98ocfsnetwork` | while `/usr/data/ocfs/network-steps.pending` exists: starts first boot's network steps (`firstboot/steps/network.sh`) in the background |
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

## First boot (`firstboot/`)

`firstboot/firstboot.sh` is installed as `/usr/share/ocfs/firstboot/firstboot.sh` and run by
`S10firstboot` on the first boot of an OCFS version. It keeps the printer's user data
(docs/plan.md Q12) and makes usershare OCFS's own:

1. **Guard.** What FlashForge's firmware keeps on usershare (its `PROGRAM`, `module`,
   `modules`, `etc`, `nginx`, its Klipper, Python and library folders, its pictures: the
   names in docs/inventory.md) is moved into `/usr/prog/before-ocfs/`. Nothing there is run
   or loaded, and nothing is deleted: the user can delete the folder to get its space back.
   Names OCFS does not know stay where they are (OpenCreator's Moonraker, the user's own
   files). At every run, any kernel module on usershare that is not one of OCFS's three, and
   FlashForge's panel script, is moved aside too: FlashForge's modules lock OCFS's kernel up
   (docs/flashforge-modules.md).
   **The model.** The printer becomes the model the package was built for
   (`firstboot/steps/model.sh`, which reads it from the `ota` partition), kept in
   `/usr/data/ocfs-machine`. Nothing is asked. A package for the other model than
   FlashForge's firmware on the printer named (its start-up script's `MACHINE=` line) is
   refused: that script goes aside too, nothing more is set up, the console and
   `/usr/data/ocfs/firstboot.log` say which package to write, and so does the screen.
2. **`/etc`.** A new `/usr/prog/etc` is a copy of this root file system's `/etc`. After an
   OCFS update, the root file system's files replace the copies the user did not change
   (compared with checksums kept in `/usr/prog/.ocfs-etc.md5`), and changed files stay. The
   account files (`passwd`, `group`, `shadow`) are never replaced once they exist and never
   compared. A kept `/etc` from FlashForge's firmware went aside in step 1: it hid OCFS's
   certificates, its `os-release` and its init scripts.
3. **usershare.** nginx's folder (`/usr/prog/nginx`: a link to `/usr/sbin/nginx`, OCFS's
   `nginx.conf`, `mime.types`), an empty `/usr/prog/mjpg-streamer` (OpenCreator's camera
   start-up changes into it before it starts any streamer), then the clean-room set-up (CR2's `usershare-setup.sh`):
   OCFS's three modules, the two flashers, OpenCreator's early hook and launcher, and CR1's
   `app_startup.sh` with the printer's model (from `/usr/data/ocfs-machine`, else kept from
   the script that was there).
4. **userdata.** CR3's default calibration files where the printer has none.
5. **The stack.** A kept OpenCreator install is left as it is. Where userdata has no
   OpenCreator (a printer that ran FlashForge's firmware until now, or an erased one),
   `firstboot/steps/install.sh` installs it from the seed with no network: python-hf,
   OpenCreator's files, Kalico with its Python environment and the printer's configuration
   (OpenCreator's own installer steps, pointed at the seed's repositories), GrumpyScreen and
   ustreamer (OCFS's builds), and an nginx site where the printer has none. What needs a network follows
   later: see "The network steps" below.
6. **Settle.** A `camera.conf` that chooses mjpg-streamer is switched to ustreamer (OCFS has
   no mjpg-streamer, plan Q6); the old file is kept beside it. What OpenCreator's installer
   had written into the old `/etc` is written into the new one by the installer's own steps
   from the seed (`/usr/share/ocfs/seed/installer`, the pinned touchscreen-installer as it
   is): its root login (`enable-root.sh`), and Entware's folders on the login shell's PATH.

When every step worked it writes the OCFS version to `/usr/prog/.ocfs-firstboot`; otherwise
the next boot runs it again. Its log is `/usr/data/ocfs/firstboot.log`. OCFS writes no
password or key of its own (docs/plan.md, "Root login" and Q21).

OpenCreator's early hook `/usr/prog/module/driver.sh` is written again by first boot, as
OpenCreator's installer and updater write it. Anything else that keeps a line in that file
(the scribbler emulator's adb start line, for one) has to put it back.

### The network steps

A printer that got OpenCreator from the seed has Klipper's files, the screen and the camera
after its first boot, but no Moonraker and no web interface yet, and without Moonraker the
screen only says that it is waiting for it and Klipper stops in its start-up (the filament
changer's start-up macro needs Moonraker's database): OpenCreator's installer fetches
those from the network, and so does OCFS (docs/plan.md Q28). `install.sh` leaves the note
`/usr/data/ocfs/network-steps.pending`; `S98ocfsnetwork` starts
`firstboot/steps/network.sh` in the background at every boot while the note exists. It
waits until the printer has a network (Wi-Fi joined on the screen, or a USB Ethernet
adapter), then runs OpenCreator's own steps from the seed, each once: Entware (git, gcc,
curl; the legacy-NaN kernel patch it would apply never runs, `steps/shims/busybox`),
Moonraker with its Python packages (pip; Pillow and streaming-form-data are OCFS's
cross-built wheels in the seed), timelapse, Mainsail and Fluidd with nginx serving Fluidd,
SFTP, the filament-dryer check. Finished steps are listed in
`/usr/data/ocfs/network-steps.done`, the log is `/usr/data/ocfs/network-steps.log`, and the
note goes when all have worked. LoopScript's Moonraker loop then starts Moonraker by itself,
and the steps start Klipper again. `wget` in these steps is `steps/shims/wget`, which hands
the download to curl (docs/plan.md Q43).

## Commands

OCFS's root file system has the stock system's commands that OpenCreator's scripts call, and
the everyday tools people use on a printer. Compared by name with the stock root file
system's command list:

| Stock commands | OCFS |
|---|---|
| BusyBox, e2fsprogs, util-linux, wpa_supplicant, dropbear, curl, dhcpcd | there (newer versions) |
| `debugfs`, `e2image`, `e4defrag` | added (e2fsprogs) |
| exFAT and NTFS tools (`mkfs.exfat`, `fsck.exfat`, `ntfs-3g`, `mkntfs`, `ntfsfix`, ...) | added (exfatprogs, ntfs-3g). The kernel mounts FAT, exFAT and NTFS sticks by itself |
| `ip` with `bridge`, `tc`, `ss` and the rest of iproute2 | added (iproute2) |
| `ethtool`, `tcpdump`, `strace`, `memtester`, `hostapd` | added |
| `devmem` | left out on purpose (above) |
| `gdb`, `gdbserver` | left out: Ingenic's r6.0.0 toolchain has no `gdbserver` to copy, and a debugger is not needed on the printer |
| `lua`, `luac`, PCRE's and expat's test programs (`pcregrep`, `xmlwf`), `dhrystone` | left out: nothing uses them |
| CAN tools (`candump`, `cansend`, ...), MTD and UBI tools (`flash_erase`, `ubiattach`, ...), `mount_ubifs.sh` | left out: the printer has no CAN bus and no raw flash |
| FUSE's `fusermount`, `fuse2fs` | left out: the file systems above are in the kernel |
| Ingenic's prebuilt tools (`cmd_fb`, `cmd_gpio`, `cmd_mcu`, `cmd_rmem_extra`, `cmd_uevent`, `cmd_usb_device_state`, `show_boot_time`, `jacd`, `jcat`, `jspy`, `jsr`, `bcmserver`, `apptime`) and sample scripts (`adbserver.sh`, `usb_adb_enable.sh`, `rmem_extra_*.sh`) | left out: no public source, and OpenCreator uses none of them. `cmd_pwm` and `cmd_jpeg_display`, which it does use, are clean-room parts (CR8) |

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
and `cmd_jpeg_display`. Files whose place is on usershare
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
| `configs/toolchain-own.fragment`, `toolchain-ingenic.fragment` | the target and toolchain lines build.sh adds to it: `OCFS_TC=own` (OCFS's toolchain, built from source; `toolchain/README.md`) or `OCFS_TC=ingenic` (Ingenic's prebuilt one; the default until the other is proven) |
| `busybox.fragment` | BusyBox applets on top of Buildroot's configuration |
| `dropbear-localoptions.h` | dropbear's SFTP server path |
| `overlay/` | the init scripts and `mount_mmc_ext4.sh` |
| `../firstboot/` | the first-boot program and what it puts on usershare besides the clean-room parts |
| `post-build.sh` | first boot's files, mount points, `/etc/os-release`, `/var/db` on tmpfs, `S22seedrng`, the empty `modules.dep`, the module seed, the tests, checks (no `/module_driver`, no `devmem`) |
| `package/ocfs-cleanroom/` | the clean-room parts' build |
| `package/ocfs-regread/` | the tests' read-only register reader |
| `external.desc`, `external.mk`, `Config.in` | the `BR2_EXTERNAL` tree |
