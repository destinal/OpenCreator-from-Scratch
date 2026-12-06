# Inventory: an OpenCreator-installed Creator 5, and where OCFS gets each part

What is on a Creator 5 / 5 Pro running OpenCreator (Public Beta 0.1.0 installed over
FlashForge firmware 1.9.9 / 2.0.0, kernel package 2.0.7), grouped by component, and how OCFS
provides each. Read from a Creator 5 Pro's eMMC (boot area, both kernels, both root file
systems, usershare) and from an emulated Creator 5 Pro after OpenCreator's real installer ran
(userdata), all read-only, in the dirty room. File counts are approximate (`~`) where a tree
changes with versions.

## Classes

| Class | Meaning | OCFS does |
|---|---|---|
| **a** | Open source (including vendor GPL code with public source) | builds it from its primary source, pinned in `sources.lock` |
| **b** | OpenCreator / the C5 modding group's own (MIT, LGPL-3.0, GPL) | takes it from its repository at a pinned commit |
| **c** | Needed under OpenCreator, but only a FlashForge (or Ingenic prebuilt) binary, script or data file exists | clean-room replacement (`cleanroom/`) |
| **d** | FlashForge-only, not needed under OpenCreator | dropped |
| **e** | Entware | used as is: fetched on the printer at first boot exactly as OpenCreator's installer fetches it; not rebuilt, not reimplemented |

Counts (rows of the tables below; a row is one component, often many files): **a 33,
b 10, c 9, d 17, e 2**, 3 rows split between two classes (a/c: the boot-logo script and the
panel drivers; a/b: GrumpyScreen), and 8 rows of things not shipped either way (boot ROM,
second slot, password and key files, run-time data, the chips' own boot stages, see-above).
The clean-room rows come down to eight parts, CR1-CR8 in `cleanroom/`. In files: the root
file system has about 810-950 entries, usershare about 16,000-20,000 (mostly FlashForge's
builds of Python 3.8.2, OpenSSL, OpenCV, FFmpeg and its Klipper fork, all dropped or rebuilt),
userdata about 11,000 after the installer (a third of it Entware). Rows marked
"FlashForge build" are open-source programs FlashForge compiled; OCFS rebuilds them (or drops
them where OpenCreator does not use them).

## 1. Boot stages

| Item | What is there | Class | OCFS source |
|---|---|---|---|
| Boot ROM | Ingenic X2600 mask ROM, in the SoC (not on the eMMC); boots from MSC0 or USB (`a108:eaef`) | - | not shipped |
| Boot area (MBR + GPT) | protective MBR, GPT with 8 entries (layout in docs/ingenic-format.md) | a | written by `ingenic/pack.py` |
| SPL | FlashForge build (Nov 2025) of Ingenic U-Boot SPL 2013.07, config `x2600e_base_ota_xImage_msc0`: picks the slot from `ota`, boots Linux directly | a | Ingenic X2600 SDK v5.0 `u-boot/` (GPL-2.0), same config, our partition table; also k1-debian/u-boot (GPL-2.0) |
| `ota` flag | `ota:kernel` / `ota:kernel2` | a | `ota.bin` in the package |
| Kernel (both slots) | FlashForge build of Linux 5.10.186+ (Ingenic MIPS Linux Tools GCC 12.1, Release 6.0.1), uImage at 0x80F00000, gzip-compressed, no `/proc/config.gz`; packages 2.0.1, 2.0.6, 2.0.7, 2.0.8 known | a | Ingenic X2600 SDK v5.0 `kernel/kernel-5.10` (GPL-2.0) with c5-kernel-test's configuration fragments (matched to FlashForge's 2.0.7 by symbol table) and patches 0001-0005 (GPL-2.0, kept under `boot/kernel/patches/` with their licence); `ieee754=relaxed` built in (no legacy-NaN `devmem` patching); `/proc/config.gz` on |
| Device tree (built into the kernel) | FlashForge's board description | c | CR7 (owner's choice among c5-kernel-test's decompiled DTS, opencreator-os's rewritten DTS, or our own from facts) |
| Kernel command line | from the SPL: console ttyS0 115200, loglevel 8, memory layout (236 MiB + 256 MiB, 16 MiB rmem, 4 MiB RISC-V RTOS; the printer has 512 MiB of RAM, 256 MiB of it above the 256 MiB mark: a real Creator 5's `/proc/meminfo`, 2026-12-05), `init=/linuxrc`, squashfs root | a | our SPL build; `ieee754=relaxed` added by the kernel's built-in extension |
| Second slot | the previous FlashForge firmware (here: kernel 2.0.6 + its rootfs) | - | OCFS writes the same system to both slots |

Kernel source availability: **public.** Ingenic publishes the X2600 Linux SDKs on its public
FTP (`DevSupport/X2600E/01_SW/`: v2.0 2023-09 for kernel 4.4.94 and 5.10, v3.0, v4.0, v4.1,
v5.0 2025-11 for 5.10.186, and a 6.6 SDK). FlashForge's kernel matches the SDK's 5.10.186
(c5-usb-serial-modules: SDK v2.0 + toolchain r6.0.0 reproduce its vermagic and every symbol
its modules import; c5-kernel-test: SDK v5.0 with FlashForge's configuration and device tree
boots a printer with all its devices). FlashForge has published no GPL source of its own.

## 2. Kernel modules

| Module | Where, what | Licence (modinfo) | Class | OCFS source |
|---|---|---|---|---|
| `soc_mcu.ko` | usershare `modules/`; FlashForge build of Ingenic's MCU/RISC-V driver plus a virtual UART (`ttyM`); OpenCreator loads it, uses nothing from it | GPL | c | CR6: a module of that name; RISC-V core via the SDK's remoteproc drivers |
| `8821cu.ko` | usershare `modules/`; Realtek vendor driver v5.15.9.5 (2025) with Ingenic's `power_on=` pin parameter; Wi-Fi | GPL | a | morrownr/8821cu-20210916 (GPL-2.0, Ingenic's Buildroot package uses it) built for our kernel, with a `power_on=<pin>` parameter of ours |
| `gt9xx_touch.ko` | usershare `modules/`; Goodix touch with `gtp_*` parameters | GPL | a | SDK v5.0 `module_drivers/drivers/input/touchscreen/gt9xx_touch/` |
| `cst8xx_touch.ko` | usershare `modules/` (another touch panel model) | GPL | a | SDK, only if a printer has that panel (to check) |
| `lcd_kx070_u1.ko`, `lcd_st7701s.ko`, `lcd.sh` | usershare `module/` (from FlashForge's kernel update): the two panels FlashForge ships and the script that picks one | GPL | a / c | panel timing as facts (opencreator-os `kernel/patches/0004`, GPL-2.0, from the stock register dump); the second panel to confirm |
| 25 modules in the rootfs `/module_driver/` | FlashForge builds of Ingenic's out-of-tree "module_driver" set: `soc_adc`, `soc_aic`, `soc_dtrng`, `soc_fb`, `soc_fb_layer_mixer`, `soc_gpio`, `soc_i2c`, `soc_icodec`, `soc_mac_driver`, `soc_mcu`, `soc_pwm`, `soc_watchdog`, `utils`, `rmem_manager`, `gpio_backlight`, `gpio_regulator`, `keyboard_gpio_add`, `lcd_fw050`, `lcd_kx070`, `lcd_st7701s`, `lcd_st7789v_4line_spi`, `gt9xx_touch`, `tsc2007_touch`, `rtl8188fu`, `x2600_510_icodec_sound_card`, loaded by `driver_default_init_script.sh` and their `.sh` files | all GPL | a | not shipped as such: OCFS's kernel has the SDK v5.0's own drivers for the same hardware (display/DPU, GPIO, I2C, PWM, ADC, watchdog, DTRNG, codec) built in. Their exact sources (`module_driver/soc/x2600_510/` in Ingenic's tree) are in neither public SDK (v2.0, v5.0); being GPL, FlashForge owes them on request |
| usb-serial, cdc-acm, USB Ethernet | not in kernel 2.0.8 (built in before); c5-usb-serial-modules builds them | GPL-2.0 | a | built into OCFS's kernel (c5-kernel-test's fragments) |

## 3. Root file system (`rootfs`, `rootfs2`: squashfs, ~810-950 entries)

FlashForge build of Ingenic's Buildroot 2020.02.1, BusyBox init.

| Item | Class | OCFS source |
|---|---|---|
| BusyBox 1.31.1 (init, shell, utilities, `devmem`, udhcpc) | a | Buildroot (SDK v5.0 ships Buildroot 2023.08.3) |
| glibc 2.33 + libgcc/libstdc++/libatomic of GCC 12.1 (from Ingenic's r6.0.x toolchain) | a | toolchain r6.0.0 (glibc 2.33, as python-hf is linked against) |
| e2fsprogs (mke2fs, e2fsck, tune2fs, resize2fs, debugfs, fuse2fs, ...), util-linux libraries (libblkid, libuuid, libsmartcols) | a | Buildroot |
| exFAT (fuse-exfat, exfat-utils), NTFS-3G, FUSE 2.9.9 | a | Buildroot |
| networking: iproute2, dhcpcd, wpa_supplicant/hostapd (hostap), libnl 3, ethtool, rfkill, tcpdump/libpcap | a | Buildroot |
| Dropbear (SSH; OpenCreator's `06-sftp.sh` patches a copy to use Entware's sftp-server) | a | Buildroot; built with Entware's sftp-server path so no patching is needed (OpenCreator's script then finds nothing to patch and says so) |
| OpenSSL 1.1, curl/libcurl, zlib, expat, libffi 7, ncurses, readline, PCRE, libjpeg 9, Lua 5.1 | a | Buildroot |
| debugging: gdb, gdbserver, strace, memtester, dhrystone, can-utils, mtd-utils, ubi tools | a | Buildroot (only what is wanted) |
| init scripts S08-S99, rcS/rcK, inittab, fstab, mdev.conf | a | our own `rootfs/` overlay with the same hooks OpenCreator relies on: S09 mounts usershare on `/usr/prog`, S11 runs `/usr/prog/module/driver.sh`, S21 mounts userdata on `/usr/data`, S99 runs `/usr/prog/app_startup.sh` (OpenCreator `config-docs/CREATOR5_EARLY_BOOT.md`) |
| `mount_mmc_ext4.sh` (find a GPT partition by name, fsck, mount `-o sync`, format if it will not mount), `mount_ubifs.sh` | a | our own script with that behaviour (Ingenic SDK script; ours is a few lines) |
| S10 boot logo (`cmd_fb`, `cmd_jpeg_display /usr/prog/logo.jpeg`, backlight on) | a / c | our init script; `cmd_jpeg_display`: CR8 |
| Ingenic prebuilt tools: `cmd_jpeg_display`, `cmd_pwm` (used by OpenCreator/Kalico) | c | CR8 |
| Ingenic prebuilt tools not used under OpenCreator: `cmd_fb`, `cmd_gpio`, `cmd_mcu`, `cmd_rmem_extra`, `cmd_uevent`, `cmd_usb_device_state`, `libhardware2.so`, `libutils2.so`, `show_boot_time`, `jacd`/`jcat`/`jspy`/`jsr`, `bcmserver`, `apptime` | d | dropped (no public source in SDK v2.0 or v5.0) |
| Ingenic sample scripts: factory test (`S99factory_test_shell` body, `/etc/factory_test/`), OTA scripts (`/etc/ota_bin/*`), adb gadget (`S90adb`, `usb_adb_enable.sh`, `adbserver.sh`), `rmem_extra_*.sh` | d | dropped (OCFS's S99 only runs app_startup.sh) |
| `/etc/logo.jpeg`, `/etc/ota_info`, `/etc/os-release` | d | our own |
| `/etc/passwd`, `/etc/shadow`, dropbear host keys | - | not read; OCFS's Buildroot makes its own; keys are made on the printer at first start |

## 4. usershare (`/usr/prog`, ext4, 1 GiB) on an OpenCreator printer

| Item | Files | Class | OCFS source |
|---|---|---|---|
| `app_startup.sh` (MACHINE=, PID=, `/etc` bind, modules, starts firmwareExe) | 1 | c | CR1 |
| `etc/` (copy of the rootfs `/etc`, bound on `/etc`) | ~110 | c | CR1/CR2 (made from OCFS's own `/etc`) |
| `module/driver.sh` (OpenCreator's early hook) | 1 | b | opencreator-fs `fs/usr/data/opencreator/firmware/driver.sh` |
| `PROGRAM/software/firmwareExe` (OpenCreator's launcher script, replacing FlashForge's) | 1 | b | opencreator-fs `firmware/firmwareExe` |
| `PROGRAM/control/<ver>/IAPCommand` | 1 | c | CR4 |
| `PROGRAM/control/<ver>/ISPCommand` | 1 | c | CR5 |
| `PROGRAM/control/<ver>/run.sh`, `Update`, `*_fail.img`, `mcu.img` | ~8 | d | dropped |
| `PROGRAM/control/<ver>/*.hex` (FlashForge's chip firmware, VDS dryer firmware) | 5 | d | dropped (OpenCreator flashes its Kalico builds) |
| `PROGRAM/software/<ver>/` (FlashForge's screen program `firmwareExe` and its zip) | ~3 | d | dropped |
| `PROGRAM/kernel/<ver>/` (FlashForge's kernel OTA) | ~10 | d | dropped |
| `PROGRAM/library/<ver>/` (sample 3MF models, fonts, pictures) | ~40 | d | dropped |
| `PROGRAM/ffstartup-arm`, `ffstartup.cfg` | 2 | d | dropped |
| `modules/` (soc_mcu, 8821cu, gt9xx_touch, cst8xx_touch) | 4 | see §2 | see §2 |
| `klipper/` (FlashForge's Klipper fork, GPL-3.0, with `klipperDaemon`, `checkEboard`, `moonrakerDaemon`, `runConfig/`) | ~2400 | d | dropped (OpenCreator runs Kalico from `/usr/data`) |
| `libmcu-bare.bin` (the RISC-V core's program) | 1 | d | dropped (OpenCreator's firmwareExe does not load it) |
| `moonraker/moonraker` (git checkout of Arksine/moonraker) and `moonraker-env` (venv on python-hf, made by OpenCreator) | ~3950 | a | Moonraker at a pinned commit; the venv made at first boot as OpenCreator's installer does |
| `nginx/` (FlashForge build of nginx 1.5.0: `sbin/nginx`, `conf/`, `html/`) | ~70 | a | nginx built from source (current stable), our own `nginx.conf` that includes OpenCreator's `/usr/data/nginx` sites and conf.d |
| `mjpg-streamer/` (FlashForge build of mjpg-streamer with input_uvc/output_http) | ~50 | a | mjpg-streamer built from source (or ustreamer only; plan Q6) |
| `Python-3.8.2/` (FlashForge build of CPython 3.8.2) | ~10200 | a | not shipped; OpenCreator's few users (`09-emmc-clock.sh`, `oc-plugin`, tunneled mode) to use python-hf (plan: OpenCreator change) |
| `openssl-1.0.2d/` (FlashForge build) | ~1660 | a | not shipped (only for Python 3.8.2 and FlashForge's programs) |
| `libffi-3.4.4/`, `libsodium/`, `libzip-1.10.1/`, `curl-7.55.1/` (FlashForge builds) | ~600 | a | not shipped (FlashForge's screen program's libraries) |
| `ffmpeg-402/`, `ffmpeg-4.0.2/`, `x264/` (FlashForge builds) | ~420 | a | not shipped: OpenCreator's timelapse installs Entware's ffmpeg when these are absent |
| `opencv-4.2/`, `tslib-1.12/` (FlashForge builds) | ~530 | a | not shipped (FlashForge's screen program) |
| `bin/` (`unTar`, `sys_start.sh`, `freecach.sh`, `wakeup_level`, `pycmd.py`; FlashForge builds of `gdb`, `mencoder`, `telnetd`, `zip`) | 9 | d | dropped |
| `wifi/wpa_supplicant.conf` (saved networks; OpenCreator's firmwareExe and GrumpyScreen use it) | 1 | c | CR2 (created empty at first boot) |
| `wifi/bin/` (`iwlist`, `wifi_reconnect`), `rtl_hostapd_2G.conf`, `udhcpd.conf` | 4 | d | dropped |
| `logo.jpeg`, `main2.jpg`, `start.img` (FlashForge pictures) | 3 | d | our own logo (CR2) |
| `manifest.xml`, `(dev).tmpl` | 2 | d | dropped |
| `c5-tunnel-socat/` (OpenCreator tunnel bridge, tunneled mode only) | ~10 | b | opencreator-tunnel, only if tunneled mode is wanted |
| `scripts/` (OpenCreator Legacy loop scripts) | 11 | b | not shipped (legacy) |

## 5. userdata (`/usr/data`, ext4, 5.7 GiB) after OpenCreator's installer

| Item | Files | Class | OCFS source |
|---|---|---|---|
| `python-hf/` (Python 3.13.9 hard-float bundle + c_helper.so + cc/ wrapper) | ~3400 | b (+a inside) | build-python-13 `./build.sh c5` (MIT; its sources pinned in its `sources.txt`) |
| `opencreator/{firmware,startup,moonraker,fluidd,mcu-flash,plugin-manager,tunneled}` | ~150 | b | opencreator-fs `fs/usr/data/opencreator` |
| `opencreator/opencreator-fs/` (the checkout the updater follows) | ~600 | b | opencreator-fs, cloned at first boot as the installer does (so OpenCreator's updater keeps working) |
| `opencreator/klipper/klipper/` (Kalico) | ~2300 | a | Kalico (C5 modding group fork, GPL-3.0) at the pinned commit |
| `opencreator/klipper/klippy-env/` (venv on python-hf) | ~10 | b | made at first boot as the installer does |
| `opencreator/klipper/config/`, `/usr/data/config/` (OpenCreator's printer configuration and updater templates) | ~40 | b | opencreator-fs `fs/usr/data/config` |
| chip firmware for eBoard, heaterBoard, levelBoard, mainBoardGD (flashed by the installer) | 4 | a | built from Kalico at the pinned commit (OpenCreator's release ships the same as prebuilt `.hex`) |
| `opencreator/moonraker-timelapse/` | ~30 | a | mainsail-crew/moonraker-timelapse (GPL-3.0) |
| `opencreator/camera/ustreamer` (fetched by `30-camera.sh` from the modding group's release) | 1 | a | FlashForge-C5-Modding-Group/ustreamer (GPL-3.0) built from source (plan Q7) |
| `fluidd/` or `mainsail/` (web UI release) | ~260 / ~200 | a | release zips at pinned versions |
| `nginx/{sites-available,sites-enabled,conf.d,mime.types}` | ~8 | b | opencreator-fs + installer |
| `grumpyscreen/` (touchscreen UI, static MIPS binary + languages) | ~12 | a/b | FlashForge-C5-Modding-Group/grumpyscreen (GPL-3.0) built from source |
| `helixscreen` (optional UI) | - | a | prumaxx/helixscreen if chosen (not by default) |
| `bin/opt/` bound on `/opt` (Entware: opkg, git, git-http, curl, ca-bundle, gcc 8.4, tar, xz, openssh-sftp-server and their dependencies; binutils pinned to 2.45.1-1; `/opt/include`; ffmpeg for timelapse) | ~3500 | e | fetched at first boot from bin.entware.net (mipselsf-k3.4, `generic.sh`) with the same packages and pins as OpenCreator's `install-entware.sh`; legacy-NaN programs run because OCFS's kernel has `ieee754=relaxed` |
| Entware's `include.tar.gz` (headers for pip builds) | ~1 | e | fetched the same way |
| `firmwareRes/config/{extruder,zoffset,test}.json` (FlashForge's per-printer calibration) | 3 | c | CR3 (defaults; kept if present) |
| `logs/`, `gcodes/`, Moonraker database, `.moonraker.uuid`, certificates, home folders | - | - | created at run time |

## 6. Outside the SoC

| Item | Class | OCFS |
|---|---|---|
| FlashForge boot stages in the N32G455/N32G430 chips' flash ("Ready" banner, IAP upload) | - | stay in the chips, never shipped or touched; CR4 talks to them |
| GD32H737 ROM bootloader | - | in the chip; CR5 talks to it |
| Camera module firmware and FlashForge's updater for it (`V4L2_FWUpdate_mips`, `x1226.bin`; OpenCreator's installer has an optional step that uses them) | d | dropped; that installer step is skipped |
| VDS dryer firmware (`VDS_V*.hex`) | d | dropped |

## Notes on provenance

- c5-kernel-test's `dts/creator5_stock.dts` is FlashForge's built-in device tree decompiled
  (FlashForge's data under the kernel's GPL-2.0). opencreator-os's `kernel/dts/creator5pro.dts`
  is rewritten from it with marked deviations (GPL-2.0). Neither is copied into OCFS without
  the owner's decision (CR7).
- c5-kernel-test's patches (GPL-2.0) are taken as a GPL-2.0 component under
  `boot/kernel/patches/` with their own licence; OCFS's MIT code does not include them.
- OpenCreator's installer (touchscreen-installer, LGPL-3.0) carries FlashForge's camera
  firmware and updater in `payload-template/camera-firmware/`; OCFS does not take that folder.
