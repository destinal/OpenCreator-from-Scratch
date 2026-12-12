# OCFS plan

## Status

> **Not yet tested on a physical printer.** Everything described as seen was seen in the
> [scribbler](https://github.com/destinal/scribbler) emulator. The package's SPL has run there
> on models of the SoC's memory controller, fuses and clocks, not on the silicon; the boot ROM
> has not run, and the package has never been written by Ingenic's USB cloner.
> Do not flash this onto a printer you cannot recover.

The goal is a package that works on a physical Creator 5 and Creator 5 Pro. Phases 0 to 6 are
built and seen in the emulator (docs/test-plan.md, "Results"); phase 7, the first write to a
real printer, has not started, and no printer was at hand for it. What only hardware can show
is listed in docs/test-plan.md, "What the emulator does not prove".

## Decisions

- **Q1, model (2026-12-12, replaces the decision of 2026-12-04):** two packages, one per
  model (`OCFS-creator5-<version>.ingenic`, `OCFS-creator5pro-<version>.ingenic`), the same
  system in each. The packer writes the model into the `ota` partition after the boot flag;
  first boot makes it the printer's model and asks nothing (CR1 amendment A2). A package for
  the other model than FlashForge's firmware on the printer named is refused, with a picture
  on the screen that names the right package. (Before: one package that asked on the
  touchscreen.)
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

- **Chips (the owner, 2026-12-05):** OCFS does itself what OpenCreator's installer and
  updater do for the four controller chips, with firmware OCFS builds from source: a
  printer coming from FlashForge's firmware ends fully working with no separate updater
  run. `build.sh chips`, `firstboot/steps/mcu.sh`, [chips.md](chips.md); the choices made
  in building it are Q33 to Q36 and Q45.

- **Phase 4b's own choices (2026-12-05, made by the phase 4b jobs while the owner was
  away; each can be changed, see Q28 to Q36, Q43 to Q45, Q47 and Q48):** Moonraker, the web
  interfaces and Entware are fetched when the printer first has a network, as OpenCreator
  does; everything else comes from the seed. GrumpyScreen is linked against the root file
  system's C library. Kalico's C helper is the one built with python-hf. The chips are
  flashed at power-on, all four at OCFS's first boot.

## Phases

| # | Phase | Output | Proof |
|---|---|---|---|
| 1 | Survey (done 2026-12-04) | `docs/inventory.md`, `docs/ingenic-format.md`, `ingenic/pack.py`, `sources.lock`, `build.sh` skeleton, `cleanroom/` specs CR1-CR8 | placeholder package accepted by scribbler's `create` |
| 2 | Kernel and modules (built 2026-12-04; see boot/kernel/README.md: boots in scribbler, touch not yet proven there) | `build.sh kernel modules`: Linux 5.10.186 from Ingenic's SDK v5.0 with c5-kernel-test's configuration and patches, `ieee754=relaxed`, `/proc/config.gz`, the board DT (Q3); `soc_mcu.ko` (CR6), `8821cu.ko`, `gt9xx_touch.ko` | boots in scribbler's emulated Creator 5 Pro with FlashForge's rootfs (a test image only, never published): all serial ports, touch, Wi-Fi, camera |
| 3 | Root file system (built and proven in scribbler 2026-12-04: docs/test-plan.md, Results) | `build.sh rootfs`: Buildroot with Ingenic's r6.0.0 toolchain as external toolchain (glibc 2.33, which python-hf is linked against), our init scripts (`rootfs/`), CR8 tools | OCFS kernel + rootfs boot in scribbler; S09/S11/S21/S99 hooks work; empty usershare/userdata get formatted |
| 4 | First boot and the stack (**4a done and proven in scribbler 2026-12-04**: a printer that keeps its user data; **4b built 2026-12-05**: the stack from a seed and the chips, docs/test-plan.md for what was seen) | `firstboot/`: usershare per CR2, CR1 start-up, CR3 defaults, then OpenCreator's own install steps (Entware, opencreator-fs, python-hf, Kalico, Moonraker, web UI, GrumpyScreen) from a seed in the rootfs; `build.sh python kalico stack firstboot`. **4a:** `firstboot/firstboot.sh` on a printer that has OpenCreator on userdata: FlashForge's usershare content set aside (the guard against its kernel modules), a new `/usr/prog/etc`, the clean-room parts, nginx from source, OpenCreator's installer steps in the seed (`build.sh firstboot`). **4b:** the same for a printer with no OpenCreator on userdata (a stock FlashForge printer, or an erased one): `build.sh python kalico chips stack`, `firstboot/steps/` (`install.sh` with no network, `network.sh` once there is one, `mcu.sh` for the chips) | 4a: an emulated printer that kept its user data boots OCFS's kernel and root file system from cold to Klipper ready with its four chips, homes and prints. 4b: a fresh emulated printer reaches Klipper ready with OpenCreator's services |
| 5 | Clean-room implementations | CR1-CR8 by a separate agent who never saw the originals, each with `PROVENANCE.md` | each spec's test vectors pass |
| 6 | SPL and package (**built, and the package proven in scribbler 2026-12-05**, docs/test-plan.md; the SPL has run nowhere, boot/spl/README.md) | `build.sh boot package`: SPL from the SDK's U-Boot with the Creator 5's partition table; `OCFS-creator5-<version>.ingenic`, and `OCFS-creator5-<version>-keep-spl.ingenic`, which leaves the boot area alone | `pack.py apply` image boots in scribbler end to end (test plan below); SPL checked as far as an emulator can (Q2) |
| 7 | Hardware | the owner flashes a printer with Ingenic's cloner (or nocry) | boots, prints, updates |
| 8 | Upstream | proposals to OpenCreator (Q8) and, if the owner wants, scribbler/nocry support for X2600 packages (Q15, Q16) | merged or declined |

## Open questions and what settles each

| # | Question | Settled by |
|---|---|---|
| Q1 | How does first boot know Creator 5 vs Pro (`MACHINE=`, `PID=`)? FlashForge fixes it per model package. | Decided (2026-12-12): two packages, the model in the `ota` partition after the flag; no question (see Decisions). |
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
| Q21 | The root login on a kept printer. The old `/etc` (with the login OpenCreator's installer added, and a password the user may have changed) is set aside, and OpenCreator's `enable-root.sh` adds its standard login to the new one. A changed password therefore goes back to OpenCreator's published default. | Owner: accept that (OCFS handles no account file itself), or let first boot carry the old `opencreator` line over into the new file (OCFS then copies a password entry, on the printer only). | **Closed (2026-12-05, the owner): the step stays; README and the release notes say what login it adds, whose step it is and how to change the password.**
| Q22 | Phase 4b, a printer with no network yet (an erased eMMC has no saved Wi-Fi): Entware, Moonraker's Python packages and OpenCreator's git checkouts all come from the network in OpenCreator's installer. | Seed what can be seeded (opencreator-fs and Kalico checkouts, python-hf, GrumpyScreen, the web UI, built or pinned by `build.sh`), start the screen from the seed so the user can join Wi-Fi, and run the network steps (Entware, pip) when the network is up. Owner: whether Moonraker's packages are seeded as wheels built by `build.sh` (more to build, no network needed) or fetched as OpenCreator does. |
| Q23 | On a kept printer, userdata keeps what OpenCreator's installer fetched as binaries: python-hf, GrumpyScreen, ustreamer (OpenCreator's camera script fetches it again when its checksum differs from the one it names). They are the modding group's builds, not FlashForge's, and not built by OCFS. | Owner: leave kept installs alone (now), or have first boot replace them with OCFS's builds once phase 4b has them (for ustreamer that needs Q8's change 4). |
| Q24 | A printer with no model known (no `MACHINE=`, no `/usr/data/ocfs-machine`) is asked on the touchscreen during first boot, before anything else starts. In scribbler the prompt has only been seen with synthetic touch events. | Withdrawn (2026-12-12): nothing is asked any more (Q1). |
| Q25 | The printer's own SPL holds code that Ingenic's SDK v5.0 source does not have (its messages speak of a serial pin and of a test), and says it was built from a changed tree. OCFS's SPL is the SDK's source with the console, command line and partition table set (boot/spl/README.md). | Dirty room: what that code does and when it runs (a factory test? a pin that turns the console off?), and whether clocks, DDR settings or pin groups differ from Ingenic's board; then a behaviour note, and a change to OCFS's SPL only if a printer needs it. |
| Q26 | The SPL is built with GCC 12.1 (OCFS's one toolchain); the printer's was built with Ingenic's GCC 7.2.0 release. A 2013 U-Boot under a 2022 compiler is untested. | Owner: pin Ingenic's older toolchain for the SPL alone (one more download, the compiler Ingenic builds this U-Boot with), or keep one toolchain and let the hardware test decide. |
| Q27 | Which package the first hardware flash uses. `build.sh package` writes both: the full one (MBR, GPT, OCFS's SPL) and `-keep-spl` (the boot area untouched: the printer boots OCFS's kernel with the SPL it has). | Mine, for now: both are built and neither is the default. Owner: the first flash with `-keep-spl` (a bad kernel or root file system is then recoverable by the same route, the SPL is not at risk), OCFS's SPL later with the cloner and a serial console at hand. |
| Q28 | (4b, mine) What comes from the network. Now: Entware, Moonraker with its Python packages, the timelapse component, Fluidd and Mainsail are fetched by OpenCreator's own steps once the printer has a network (`firstboot/steps/network.sh`, at every boot until done); Moonraker's two packages with C code are cross-built into the seed. Until then the printer has no Moonraker: the screen says "Waiting for Moonraker to start", and Klipper stops in its start-up (the filament changer's `PREP` needs Moonraker's database). The network steps start Klipper again when they finish. | Owner (this answers Q22 for now): keep it, or seed Moonraker and a web interface too (every Python package of Moonraker's as a wheel built by `build.sh`), so that an erased printer is ready with no network at all. |
| Q29 | (4b, mine) GrumpyScreen is built by OCFS against the root file system's glibc, with libstdc++ linked in; the modding group's release is a static musl program. | Owner: fine, or build it their way (one more toolchain). |
| Q30 | (4b, mine) First boot has no compiler (Entware's comes later). OpenCreator's `install-stack.sh` compiles Kalico's `c_helper.so`; OCFS hands it the one built with python-hf (`firstboot/steps/prebuilt-gcc`), and only when the seed's Kalico has the very `klippy/chelper` folder that one was built from. | Kept unless a Kalico update changes that folder without a new python-hf: then first boot says so and stops there. |
| Q31 | (4b, mine) FlashForge's Moonraker on usershare, on a printer without OpenCreator: moved into `before-ocfs` with the rest (OpenCreator's installer deletes it). | As Q20. |
| Q32 | Withdrawn 2026-12-05 (it was: first boot leaves the chips to OpenCreator's updater). The owner's decision under Decisions, "Chips". | - |
| Q33 | (chips, mine) Two Kalico commits. The chips are built from the commit OpenCreator's files name for them (`mcu-firmware/VERSION` in the pinned opencreator-fs, d949eb53; `build.sh` checks it), so they report the version OpenCreator's updater expects. The host side (Klippy) is the branch head of the day the opencreator-fs commit was pinned (f5241ebb): the configuration in that opencreator-fs needs it. `src/` and `lib/` do not differ between the two. | Owner: fine, or one commit for both (then OpenCreator's updater sees chips with a version it does not expect, and flashes its own builds over OCFS's unless Q35 is settled the other way). |
| Q34 | (chips, mine) The chips' compiler: Arm's GNU toolchain 13.2.Rel1 as a pinned download (the GCC release the modding group's builds name). OCFS's images are the same bytes on every build (built twice in two folders) and are not the modding group's bytes (theirs come from a distribution's build of that GCC). | Kept unless the owner wants byte-identity with the modding group's files (their exact compiler package would have to be pinned). |
| Q35 | (chips, mine) Who owns the chips after OCFS's first flash. OCFS flashes a chip only when its own image for it is new to that chip (first boot, or an OCFS update that changes the image), or when Klipper cannot reach it. OpenCreator's updater stays as it is: when the user later updates opencreator-fs to a commit with newer chip firmware, the updater flashes the modding group's builds, and OCFS reports the other version and leaves it. One thing OCFS does to the updater's own records (SEEN to be needed, docs/test-plan.md): the updater flashes every chip it has no record for unless the chip reports its files' version at that moment, and it asks before Klipper has reached the three Nations boards, so on a new install it put the modding group's build of the same version over OCFS's. For the chips OCFS flashed, and only while the updater's `mcu-firmware/VERSION` is the version of OCFS's images, `mcu.sh` writes the updater's record (`.opencreator-updater/mcu-flashed.json`, the checksum of the updater's own file). For the same reason first boot writes the updater's baseline of a `printer.cfg` it has just made. | Owner: keep (the printer follows OpenCreator's updates, chips included), or have OCFS hold the chips on its own builds (the updater's chip step switched off, an OpenCreator change or a wrapper). |
| Q36 | (chips, mine) OCFS's first boot flashes all four chips, also on a printer whose chips already run the same Kalico version: before Klipper is up nothing can ask a chip what it runs, and "the same version" built by someone else is not OCFS's build. About two minutes, once. | Owner: fine, or skip chips that an earlier OpenCreator install recorded at this version. |
| Q37 | (real printer) What FlashForge's boot stage does at power-on when the application is broken: wait for ever, or start it after a time. OCFS's recovery (chips.md) counts on the wait. | One printer on stock firmware: the serial line of one Nations board watched at power-on with nothing sent to it. Nothing is written. |
| Q38 | (real printer) Whether the boot stage checks the application (length, checksum) before it starts it. | As Q37, with a broken upload on a spare board, or the dirty room reading a boot stage if one is ever read out. |
| Q39 | (real printer) Whether the boot stage erases the whole application area at the first frame or page by page. | As Q38. |
| Q40 | (real printer) Debug pads and read protection on the three Nations boards (the only way back if a boot stage were lost). | Looking at the boards; a debug probe's read of the protection state, which writes nothing. |
| Q41 | (real printer) Whether the mainboard's ROM loader on real silicon accepts exactly what the emulator's does (which erase command it lists, its page size), and which parity each Nations boot stage wants (the flasher opens every board with no parity, `cleanroom/CR4-iap.md` A1; OpenCreator's notes say even, and its wake tries both). | The first real flash, with `-keep-spl` and a serial console at hand. |
| Q42 | (real printer) A stock printer's own userdata and usershare: the emulated proof started from an assembly of public parts with FlashForge's chip firmware, not from a real stock eMMC. Also whether a power loss in the middle of a page erase on a Nations board can touch the boot stage's pages. | The first real printer; an eMMC dump taken before it. |
| Q43 | (4b, mine) `wget` for OpenCreator's network steps is a small wrapper around curl (`firstboot/steps/shims/wget`). In December 2026 bin.entware.net left the last kilobyte of larger files unsent to clients that ask the server to close the connection, as BusyBox's wget does (seen from the build machine too), and answered 503 now and then; curl gets the whole file and tries again. Entware's own installer script still uses the system's wget and stalls there for about a minute a file. | Kept while the server behaves so; to propose to OpenCreator with Q8. |
| Q44 | (4b, mine) The network steps start Klipper again when they finish (Q28). | Goes with Q28. |
| Q45 | (chips, mine) A chip flash that fails is tried again at every power-on, with no limit (OpenCreator's own power-on flash gives up after three boots). A printer cannot print with a chip missing anyway, each try ends by itself, and the boot goes on. | Owner: fine, or a limit. |
| Q46 | (withdrawn: it repeated Q42) | |
| Q47 | (4b, mine) The network steps run at the lowest priority, and Entware's install (minutes of unpacking a compiler) waits while a print runs. SEEN to be needed in the emulator: a print started during that install stopped with "Stepper too far in past". Whether a real X2600 would have kept up is not known; a print started just before the step begins is still not protected. | Owner: fine, or the steps only on an idle printer with a word on the screen. |
| Q48 | (4b, mine) The network steps' order is OCFS's own: Moonraker and the web interface first (they need nothing of Entware's, and the screen waits for Moonraker), then Entware, the timelapse, SFTP. OpenCreator's installer does Entware first. | Kept; to propose with Q8. |
| Q49 | (mine) The screen program is told `/dev/input/event2` for the touch panel: OpenCreator's look-up in `40-grumpyscreen.sh` never matches (the handlers line is one word, `Handlers=event1`) and its fallback is the panel's place under FlashForge's kernel, which has a second key device (`keyboard_gpio_add`, not in OCFS). On OCFS the panel is `event1`: GrumpyScreen took no touches (seen). | Mine, for now: `S97ocfstouch` loads the driver as `driver.sh` does and links `event2` to the panel; nothing of OpenCreator's changes. Upstream: the look-up fixed (docs/upstream-proposals.md, 12). Hardware: the real panel's device number under OCFS's kernel. |
| Q50 | (chips, mine) A chip that needs flashing is flashed as early in the boot as the flashers and the notes can be reached (`S22ocfsmcu`; in the first boot before the model question and the install; with the root file system's own copy of the flashers when usershare has none). Reason: if a real Nations boot stage leaves for the application after some seconds (not known, Q37), a board with a broken application can only be caught early. Seen: due 33 s after the emulated printer's start, all four flashed before the question. | Hardware: how many seconds after power-on that is on a printer, and what the boot stage does (docs/chips.md, "How soon"). |
| Q51 | (mine) The model question loaded the touch driver without parameters. It is now loaded with the parameters OpenCreator's `driver.sh` gives it (bus, reset and interrupt pins, ranges): without them a real panel would most likely not be found. | Hardware: the question seen on a real panel. |
| Q52 | The model question depended on where the screen is touched, and any second touch confirmed. In the emulator taps meant for "Pro" chose the Creator 5 (the emulated panel reports in the panel's portrait frame; the program expected landscape), and the real panel's frame is not known. | Decided (2026-12-05): a question that needs no coordinates: the models are offered in turn, a touch anywhere chooses the one on show, a second touch within 10 s confirms, waiting chooses again. CR1 amendment A1, implemented by the clean room; seen in the emulator on an empty printer (2026-12-05: offering, a tap, confirm, a tap, chosen Creator5Pro). Hardware: seen on a real panel. Withdrawn (2026-12-12): the question is gone (Q1). |
| Q53 | (4b, mine) After the network steps OCFS restarts Klipper with `FIRMWARE_RESTART` over Klipper's own socket, not by killing it: a killed Klipper leaves the chips shut down and the new one cannot configure them ("Can not update MCU 'mcu' config as it is shutdown"). | Mine. To see once on hardware. |
| Q54 | (mine, 2026-12-05) The seed's `opencreator-fs.git` is the modding group's pinned commit without the objects of its prebuilt files (twelve kernel modules for FlashForge's kernels, the group's chip firmware builds, test byte code): OCFS builds its own and should not carry others' binaries (docs/provenance-audit.md, g). First boot clones it as a partial clone with those paths left out of the work tree; the checkout is still at the group's commit and clean. | Built and tried on the build machine only. To see in the emulator: the install, and OpenCreator's updater and Moonraker's update manager on such a checkout (an update from GitHub may bring the files to the printer: the user's download then). Upstream: proposal 13. | **Superseded by Q55** (seen working once, 2026-12-05, then removed).
| Q55 | The installed third-party stack that the package carried as its seed was compared with the original firmware (docs/provenance-audit.md, section 5; result withheld until upstream has been told). | Decided (2026-12-05): **fetch, don't ship.** The package no longer carries the seed's two repositories; first boot fetches the pinned commits from their upstream once the printer has a network, then installs as now. A printer with no network yet has its chips flashed, its model chosen, and waits, saying so on the screen. `firstboot/steps/fetch.sh`; the commit ids are checked (docs/first-network.md). Built 2026-12-05. |
| Q56 | How an erased real printer gets its first network: GrumpyScreen's Wi-Fi page exists only once OpenCreator is installed. | Decided (2026-12-05): a file on a USB stick with the Wi-Fi name and password, read by first boot, written where OpenCreator keeps the Wi-Fi configuration (mode 0600), never shown on the console or in a log; documented with the advice to wipe the stick (docs/first-network.md). A USB Ethernet adapter works already. Built 2026-12-05 (`fetch.sh`); the file's handling tested on the build machine only. |
| Q57 | The C library and the compiler's run-time libraries in the image are copied from Ingenic's prebuilt toolchain (audit point b), and Ingenic has not published the source of that toolchain (GCC 12.1 with `-march=xburst2`); the Python OCFS ships is compiled with `-march=xburst2`. | Decided (2026-12-05): OCFS builds its own toolchain: Buildroot's internal one (GCC 14.3.0, current glibc, kernel headers 5.10) with Ingenic's XBurst2 tuning carried over from its published GCC 7.2 sources as a patch (toolchain/README.md names each part's origin), `xburst2` as the default architecture, the same compiler for the stages outside Buildroot; the SPL with U-Boot's own shift routines; the kernel stays on Ingenic's compiler, which links nothing of it into the kernel; the chips' firmware with an Arm GCC and newlib built from source. Ingenic's vector extension MXA is not part of this. No release before it. Patch written; to build. |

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
