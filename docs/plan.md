# OCFS plan

## Decisions

- **Q1, model (2026-12-04):** one package for both models. If the printer's usershare already
  says `MACHINE=`, first boot keeps it. On a blank board it asks once, on the touchscreen.
- **Q3, device tree (2026-12-04):** our own, written from documented facts, and diffed against
  the stock one in the emulator.
- **Q4, cloner burner (2026-12-04):** our own, built from the SDK's U-Boot. It needs one
  hardware test with the cloner.
- **Q5, FlashForge GPL request (2026-12-04):** not sent. Not needed: OCFS uses the SDK's drivers
  and the clean-room parts.
- **Q6, camera (2026-12-04):** ustreamer only, built from source.
- **Q12, erase policy (2026-12-04):** by default the package keeps user data. It writes the
  boot area, kernels, root filesystems and usershare, and leaves userdata (`/usr/data`)
  untouched. A separate full-wipe package or switch is for a clean board.
- **Q17, Buildroot (2026-12-04, phase 3):** upstream Buildroot 2026.02.3 (LTS), not the SDK's
  2023.08.3. The SDK's branch gets no more fixes, and its host tools do not build with current
  host compilers. OCFS uses none of the SDK's additions. Ingenic's r6.0.0 toolchain is the
  external toolchain, as planned (rootfs/README.md).
- **Root login (2026-12-04):** OCFS matches OpenCreator. OCFS writes no password or key
  itself. Root's login is whatever OpenCreator's own install steps set up, which phase 4's
  first boot runs as on any OpenCreator printer. The root filesystem must not conflict with
  that step. Until that step has run, root has no usable login over the network (dropbear
  refuses blank passwords).
- **Q8, OpenCreator changes (2026-12-04):** not proposed upstream for now. OCFS carries its own
  small patches and wrappers at first boot. The installer's `devmem` write never runs on OCFS's
  kernel.

- **Phase 4's own choices (2026-12-04, made by the phase 4 job while the owner was away;
  each can be changed, see Q20-Q23):** what FlashForge's firmware keeps on usershare is moved
  into `/usr/prog/before-ocfs`, not deleted. A kept `/usr/prog/etc` from FlashForge's firmware
  is set aside whole and a new one made from OCFS's `/etc`, not merged file by file. The
  root login is then set up again by OpenCreator's own `enable-root.sh`, as on any OpenCreator
  printer. A `camera.conf` that chooses mjpg-streamer is switched to ustreamer (Q6). nginx's
  workers run as root, as everything on this printer does.

## Phases

| # | Phase | Output | Proof |
|---|---|---|---|
| 1 | Survey (done 2026-12-04) | `docs/inventory.md`, `docs/ingenic-format.md`, `ingenic/pack.py`, `sources.lock`, `build.sh` skeleton, `cleanroom/` specs CR1-CR8 | placeholder package accepted by scribbler's `create` |
| 2 | Kernel and modules (built 2026-12-04; see boot/kernel/README.md: boots in scribbler, touch not yet proven there) | `build.sh kernel modules`: Linux 5.10.186 from Ingenic's SDK v5.0 with c5-kernel-test's configuration and patches, `ieee754=relaxed`, `/proc/config.gz`, the board DT (Q3); `soc_mcu.ko` (CR6), `8821cu.ko`, `gt9xx_touch.ko` | boots in scribbler's emulated Creator 5 Pro with FlashForge's rootfs (a test image only, never published): all serial ports, touch, Wi-Fi, camera |
| 3 | Root file system (built and proven in scribbler 2026-12-04: docs/test-plan.md, Results) | `build.sh rootfs`: Buildroot with Ingenic's r6.0.0 toolchain as external toolchain (glibc 2.33, which python-hf is linked against), our init scripts (`rootfs/`), CR8 tools | OCFS kernel + rootfs boot in scribbler; S09/S11/S21/S99 hooks work; empty usershare/userdata get formatted |
| 4 | First boot and the stack (**4a done and proven in scribbler 2026-12-04**: a printer that keeps its user data, docs/test-plan.md; **4b not written**: the stack from a seed) | `firstboot/`: usershare per CR2, CR1 start-up, CR3 defaults, then OpenCreator's own install steps (Entware, opencreator-fs, python-hf, Kalico, Moonraker, web UI, GrumpyScreen) from a seed in the rootfs; `build.sh python kalico stack firstboot`. **4a:** `firstboot/firstboot.sh` on a printer that has OpenCreator on userdata: FlashForge's usershare content set aside (the guard against its kernel modules), a new `/usr/prog/etc`, the clean-room parts, nginx from source, OpenCreator's installer steps in the seed (`build.sh firstboot`). **4b:** the same for a printer with no OpenCreator on userdata (a stock FlashForge printer, or an erased one): `build.sh python kalico stack`, `firstboot/steps/` | 4a: an emulated printer that kept its user data boots OCFS's kernel and root file system from cold to Klipper ready with its four chips, homes and prints. 4b: a fresh emulated printer reaches Klipper ready with OpenCreator's services |
| 5 | Clean-room implementations | CR1-CR8 by a separate agent who never saw the originals, each with `PROVENANCE.md` | each spec's test vectors pass |
| 6 | SPL and package (**built, and the package proven in scribbler 2026-12-05**, docs/test-plan.md; the SPL has run nowhere, boot/spl/README.md) | `build.sh boot package`: SPL from the SDK's U-Boot with the Creator 5's partition table; `OCFS-creator5-<version>.ingenic`, and `OCFS-creator5-<version>-keep-spl.ingenic`, which leaves the boot area alone | `pack.py apply` image boots in scribbler end to end (test plan below); SPL checked as far as an emulator can (Q2) |
| 7 | Hardware | the owner flashes a printer with Ingenic's cloner (or nocry) | boots, prints, updates |
| 8 | Upstream | proposals to OpenCreator (Q8) and, if the owner wants, scribbler/nocry support for X2600 packages (Q15, Q16) | merged or declined |

## Open questions and what settles each

| # | Question | Settled by |
|---|---|---|
| Q1 | How does first boot know Creator 5 vs Pro (`MACHINE=`, `PID=`)? FlashForge fixes it per model package. | Owner's choice among: two packages (model written into the `ota` partition after the flag); keep it from an existing usershare; ask on the screen at first boot (CR1). |
| Q2 | The SPL: the riskiest part (a bad SPL means USB-boot recovery). scribbler's X2600 starts Linux directly and does not run an SPL. | Build `x2600e_base_ota_xImage_msc0` from the SDK v5.0 U-Boot with our partition table and FlashForge-equivalent memory arguments; compare its built-in command line and partition table with the printer's (dirty room); first hardware test with the cloner at hand. Option: keep a printer's own SPL in place (the policy can skip the boot area) for the first hardware tests. |
| Q3 | Device tree (CR7): decompiled stock (A), opencreator-os rewrite (B), or our own from facts (C)? | Owner. Recommendation C, diffed against A in the emulator. |
| Q4 | Put Ingenic's cloner burner (`firmwares/x2600/spl*.bin`, `uboot.bin`) into the `.ingenic`, or build a burner from the SDK's U-Boot (`burner_x2600`), as nocry did for the X2000? | Owner. Phase 6 can build one; it needs a hardware test. |
| Q5 | Sources of FlashForge's GPL modules (`soc_*.ko`, the virtual UART in `soc_mcu.ko`, the Realtek driver with Ingenic's `power_on` hook) and of Ingenic's `libhardware2` tools: in neither public SDK (v2.0, v5.0). | A GPL source request to FlashForge (owner; we contact nobody). Not blocking: OCFS uses the SDK's in-tree drivers and CR6/CR8. |
| Q6 | Camera: mjpg-streamer (OpenCreator's default, from FlashForge's `/usr/prog`) or ustreamer only? | Owner. Building mjpg-streamer from source is easy; OpenCreator already supports ustreamer. |
| Q7 | OpenCreator downloads prebuilt binaries: python-hf (opencreator-fs release zip), GrumpyScreen and ustreamer (release binaries, ustreamer checked by a fixed SHA-256 at every boot), Fluidd/Mainsail zips. OCFS builds them itself. | Seed them where OpenCreator looks and use the installer's overrides (`OC_PYTHON_HF_URL` etc.); for ustreamer, an OpenCreator change (accept a preinstalled build) or our build reproducing theirs byte for byte (unlikely). |
| Q8 | OpenCreator changes OCFS needs (to propose upstream; until then OCFS carries small patches in `firstboot/`): (1) the installer's `kernel_supported` and `install-entware.sh` write a byte into kernel memory with `devmem` at a stock-kernel address: **this must never run on OCFS's kernel**; skip it when `/proc/config.gz` exists, as `01-fixnan.sh` already does; (2) `09-emmc-clock.sh`, `oc-plugin`, tunneled mode use `/usr/prog/Python-3.8.2`: fall back to python-hf; (3) the installer's camera-firmware step uses FlashForge's updater: skip when absent; (4) `30-camera.sh`: accept a preinstalled ustreamer. | Owner decides whether to propose them; until then OCFS's first boot runs the installer steps with its own wrappers. |
| Q9 | Do all Creator 5 eMMCs have 15065088 sectors? The GPT is written for one size. | The GPT header of a second printer (a plain Creator 5): `alt LBA` only. |
| Q10 | Cloner settings for the Creator 5: DDR part and whether msc0 needs the 1.8 V pin group. | Dirty room: the DDR parameters in FlashForge's SPL header; then the owner's cloner run. |
| Q11 | Backup GPT: the cloner's policies do not write it (Creality's packages do not either). | First boot repairs it (sfdisk from util-linux in Buildroot), or a policy at the disk's end once Q9 is settled. |
| Q12 | Default erase policy: keep usershare/userdata (keeps a printer's calibration in `firmwareRes`, its Wi-Fi, and FlashForge's files until first boot clears `/usr/prog`) or erase all? | Owner. Default now: keep-data; first boot then replaces `/usr/prog` with OCFS's and keeps `/usr/data/firmwareRes`. |
| Q13 | How to put a Creator 5's X2600 into USB boot mode (button, pad, or an empty boot area)? | Owner / hardware notes from the modding group; opencreator-os says it is untested. |
| Q14 | IAP wire protocol (CR4). | Dirty room: FlashForge's `IAPCommand` run inside the emulator against the emulated boot stage, UART tapped. |
| Q15 | scribbler takes the OCFS `.ingenic` itself? Today it takes an eMMC image (`pack.py apply`). | Main's decision; a small reader in scribbler's Creator 5 path (flashforge.rs) using the policy offsets. |
| Q16 | nocry reading X2600 packages: nocry's reader expects the X2000E K1 family's partition names (`rtos`, `sn_mac`, ...). | Owner (nocry is his; OCFS does not change it). |
| Q17 | Buildroot: Ingenic's 2023.08.3 (SDK v5.0) or upstream LTS, with the r6.0.0 toolchain as external toolchain? | Settled: upstream 2026.02.3 LTS (Decisions). |
| Q18 | Kalico revision: OpenCreator's chip builds are d949eb53; its installer clones the branch head at install time. | Pin d949eb53 for chips and host; OpenCreator's updater moves both together later. |
| Q19 | The second display panel (`lcd_st7701s`) and `cst8xx_touch`: are some printers built with them? | Dirty room: `lcd.sh`'s choice logic; owner: printers seen. |
| Q20 | What first boot does with FlashForge's files on a kept usershare. Now: moved into `/usr/prog/before-ocfs` (about 250 MiB on the test printer; more on a real one), never used, and the user may delete the folder. | Owner: keep it so (reversible), or delete it at first boot (the space; "nothing of FlashForge's" on the disk at all), or delete it once phase 4b needs the room for Moonraker's environment. |
| Q21 | The root login on a kept printer. The old `/etc` (with the login OpenCreator's installer added, and a password the user may have changed) is set aside, and OpenCreator's `enable-root.sh` adds its standard login to the new one. A changed password therefore goes back to OpenCreator's published default. | Owner: accept that (OCFS handles no account file itself), or let first boot carry the old `opencreator` line over into the new file (OCFS then copies a password entry, on the printer only). |
| Q22 | Phase 4b, a printer with no network yet (an erased eMMC has no saved Wi-Fi): Entware, Moonraker's Python packages and OpenCreator's git checkouts all come from the network in OpenCreator's installer. | Seed what can be seeded (opencreator-fs and Kalico checkouts, python-hf, GrumpyScreen, the web UI, built or pinned by `build.sh`), start the screen from the seed so the user can join Wi-Fi, and run the network steps (Entware, pip) when the network is up. Owner: whether Moonraker's packages are seeded as wheels built by `build.sh` (more to build, no network needed) or fetched as OpenCreator does. |
| Q23 | On a kept printer, userdata keeps what OpenCreator's installer fetched as binaries: python-hf, GrumpyScreen, ustreamer (OpenCreator's camera script fetches it again when its checksum differs from the one it names). They are the modding group's builds, not FlashForge's, and not built by OCFS. | Owner: leave kept installs alone (now), or have first boot replace them with OCFS's builds once phase 4b has them (for ustreamer that needs Q8's change 4). |
| Q24 | A printer with no model known (no `MACHINE=`, no `/usr/data/ocfs-machine`) is asked on the touchscreen during first boot, before anything else starts. In scribbler the prompt has only been seen with synthetic touch events. | A run on an emulated printer made without `keep_machine`, with the emulator's touch; then a real printer. |
| Q25 | The printer's own SPL holds code that Ingenic's SDK v5.0 source does not have (its messages speak of a serial pin and of a test), and says it was built from a changed tree. OCFS's SPL is the SDK's source with the console, command line and partition table set (boot/spl/README.md). | Dirty room: what that code does and when it runs (a factory test? a pin that turns the console off?), and whether clocks, DDR settings or pin groups differ from Ingenic's board; then a behaviour note, and a change to OCFS's SPL only if a printer needs it. |
| Q26 | The SPL is built with GCC 12.1 (OCFS's one toolchain); the printer's was built with Ingenic's GCC 7.2.0 release. A 2013 U-Boot under a 2022 compiler is untested. | Owner: pin Ingenic's older toolchain for the SPL alone (one more download, the compiler Ingenic builds this U-Boot with), or keep one toolchain and let the hardware test decide. |
| Q27 | Which package the first hardware flash uses. `build.sh package` writes both: the full one (MBR, GPT, OCFS's SPL) and `-keep-spl` (the boot area untouched: the printer boots OCFS's kernel with the SPL it has). | Mine, for now: both are built and neither is the default. Owner: the first flash with `-keep-spl` (a bad kernel or root file system is then recoverable by the same route, the SPL is not at risk), OCFS's SPL later with the cloner and a serial console at hand. |

## Test plan in scribbler

The full test plan, with the clean-room parts' on-target tests, the dirty room's
differential tests and the real-hardware checks, is [test-plan.md](test-plan.md).

Rules: the installed scribbler CLI/GUI only; at most one test printer, named
`test - ocfs ...`, visible in the launcher; builds under `nice -n 19 -j4`; speed-ups said
in every result.

1. **Image.** `./build.sh` then `python3 ingenic/pack.py apply out/OCFS-creator5-<v>.ingenic
   --out work/ocfs-emmc.img --layout ingenic/creator5-layout.json`.
2. **Printer.** `scribbler create "test - ocfs <v>" flashforge-creator5-pro work/ocfs-emmc.img
   chips=<Kalico builds of the pinned commit>`; started visibly
   (`scribbler-gui --start ID`).
3. **First boot** (no speed-ups): console log shows usershare and userdata formatted, CR1's
   `/etc` bind, the three modules loaded, first boot's steps, Entware fetched from
   bin.entware.net over the emulator's network, `binutils` at 2.45.1-1, an Entware program
   (legacy NaN, soft-float) runs without the `devmem` patch.
4. **OpenCreator's services:** `/tmp/opencreator.log` shows every `startup/scripts/*.sh`
   started; `scribbler wait ID ready` (Klipper ready with all four chips: mcu, eboard,
   eheaterboard, levelboard); Moonraker and Fluidd on the forwarded ports; `opencreator_updater.py
   soc --once` applies cleanly and finds `firmwareExe`, `driver.sh`, `IAPCommand`/`ISPCommand`.
5. **Screen:** OpenCreator's boot-logo frames (CR8 `cmd_jpeg_display`), then GrumpyScreen;
   a touch moves through its pages.
6. **Camera:** ustreamer (or mjpg-streamer) stream in Fluidd.
7. **Wi-Fi:** joins `scribbler-open` by itself and `scribbler` from GrumpyScreen's Wi-Fi page.
8. **Buzzer:** `C5_BUZZER` through `cmd_pwm` (CR8).
9. **Motion and print:** G28, tool changes T0-T3, OpenCreator's offset calibration using the
   CR3 defaults, a short print (`scribbler run-test`), with fast heating and a saved flat mesh
   (said so).
10. **MCU update path:** `oc-mcu-flash` with the pinned Kalico builds (CR4/CR5) once the
    emulator models the boot stage's upload and the GD32 ROM bootloader.
11. **Restart:** stop, start: second boot is quick, nothing re-installed.
12. **Model:** the same with `flashforge-creator5` (no chamber heater in `printer.model.cfg`).
13. **No FlashForge bytes:** the dirty room hashes every file of FlashForge's firmware and
    searches the OCFS image's file systems for any of them (and for FlashForge strings);
    result recorded, the hashes stay private.
14. **Snapshot** the first-booted printer (`scribbler snapshot`) for later phases.

## What OCFS needs from the owner

- Q1 (model), Q3 (device tree), Q4 (cloner burner), Q6 (camera), Q12 (erase policy): choices.
- Q8: whether to propose the OpenCreator changes, or keep patches in OCFS.
- Q5: whether to send FlashForge a GPL source request.
- Q9/Q10/Q13: facts from a second printer (GPT header only) and how USB boot mode is entered.
- Phase 7: a printer to test on, with the cloner, when phase 6 passes in scribbler.
