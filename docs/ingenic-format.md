# The `.ingenic` package and the Creator 5's eMMC

How Ingenic's USB cloner packages work (as Creality ships them for the X2000E), what an X2600
package for the Creator 5 needs, and how OCFS writes one (`ingenic/pack.py`).

Each statement is marked **fact** (read from a file named here), **Ingenic** (read in Ingenic's
public cloner or SDK) or **inference** (our conclusion, not yet confirmed on hardware).

## 1. The container

**Fact** (Creality's `Ender-3_V3_KE_1.1.0.12.ingenic` and `CR4CU220812S11_1.3.3.5.ingenic`,
both from Creality's GitHub releases; nocry's `docs/ingenic-package.md`):

- A `.ingenic` file is a plain zip (deflate). It holds the Ingenic cloner's own tree as the
  packer had it: `configs/` (one folder per SoC family with burn configurations, plus
  `platforms.cfg`, `rules.cfg`, `nandinfo.cfg`, `spiflashinfo.cfg`, `mac_device.cfg`,
  `sn_device.cfg`), `firmwares/<soc>/` (`spl.bin`, `uboot.bin` and `config.cfg`: the cloner's
  USB-boot burner and the SoC definition), `ddrs/` (DDR part parameters by type, `ddr.cfg`),
  `security/<soc>/` — and `images/` with the files to write. Creality's packages carry every
  SoC family's files (277 members); only the X2000's are used.
- `configs/platforms.cfg`, section `[current]`, says which burn configuration the package is
  for: `board=x2000e_mmc0_lpddr2_linux.cfg` and `platform="9,x2000"` (index into its
  `[platforms]` list, then the family folder). It also records the cloner version that wrote
  it (`[version] value=2.5.18`) and the packer's own path.
- The burn configuration (`configs/x2000/x2000e_mmc0_lpddr2_linux.cfg`) is an INI file:
  - `[ddr]`: the DDR part (`current_ddr`, a file in `ddrs/<type>/`), `current_type`
    (`"2,LPDDR2"`: index into `ddrs/ddr.cfg` and type), `creator_version`, chip selects and
    width;
  - `[debug]`: transfer size, CRC checks (`transfer_data_chk`), read-back check;
  - `[efuse]`: segments, and `security_burnkey=0`, `security_enable=0` (never burn keys);
  - `[gpio] config=`: which pin group each boot medium uses (index into
    `firmwares/<soc>/config.cfg`'s `[gpio]` list; -1 unused);
  - `[info]`: crystal (24 MHz), CPU and DDR clocks, console UART (`uart_gpio`, index into
    `config.cfg`'s `[uart_gpio]` list) and baud rate, reset after burning;
  - `[mmc]`: `force_erase=2` with `erase_list="0x0,0x1fffff;0x300000,0xffffffff;"` (erase
    byte ranges, inclusive; Creality's spares `sn_mac` at 0x200000-0x2fffff);
  - `[policy]` `policy_count=N` and `[policy0]`..: `label`, `offset` (bytes from the start of
    the eMMC), `enabled`, `attribute` (the image), `ops="6,2,0"`, `type=0` (raw write).
    Creality's attributes are absolute paths on its build machine
    (`Z:/gerrit/.../xImage`); the cloner finds the image by its file name in `images/`.
- Creality's KE package: uboot at 0 (`u-boot-with-spl-mbr-gpt.bin`, 212296 bytes: MBR + GPT +
  SPL + U-Boot), rtos at 0x300000 (`zero.bin`), kernel at 0xB00000 (`xImage`), rootfs at
  0x1B00000 (`rootfs.squashfs`); ota, sn_mac, rtos2, kernel2, rootfs2 present but disabled.

**Ingenic** (cloner 2.5.80.4 for Linux, `scripts/generate_ingenic_package.py`, from Ingenic's
public FTP `DevSupport/Tools/USBBurner/`): Ingenic's own packer writes exactly this form. It
sets `platforms.cfg` `[current] board=` and `platform="<index>,<family>"` (X2600 boards map to
the family `x2600`, index 13 in this cloner's list), sets each policy `enabled=1` and
`attribute="<package file>|<image file name>"`, and zips `configs`, `firmwares`, `ddrs`,
`securitytool`, `security` plus `images/<file>`.

## 2. The X2600 in Ingenic's cloner

**Ingenic** (cloner 2.5.80.4):

- `firmwares/x2600/`: `spl.bin` (14156 bytes), `spl_burner_mmc.bin`, `spl_burner_sfc.bin`,
  `uboot.bin` (the burner), and `config.cfg`, the SoC definition: load addresses
  (`ginfo=0x8001c000`, `spl=0x80001800`, `uboot=0x80100000`, `d2i_len=0x7000`), allowed
  crystals (12/24/26/48 MHz), CPU/DDR limit 800/400 MHz, pin groups for each boot medium
  (`msc0` on PD0-5 at 3.3 V or 1.8 V, `msc1`, `sfc`, `spi`) and 14 console UART pin choices
  (index 0 = `uart0_pe09`).
- `configs/x2600/`: eMMC (`x26xx_mmc0_linux.cfg`, `x26xx_mmc0_ota_linux.cfg`), SFC NAND/NOR
  and factory-test configurations. The eMMC one: DDR3 template (`creator_version=3`; Ingenic's
  `cloner-update-history.md` says that for the X2600 the configuration was slimmed down and the
  burner firmware adapts the DDR parameters itself), `[gpio] config="-1,0,-1,-1,"` (msc0, first pin
  group), `[info]` 24 MHz / 800 MHz / 400 MHz / `uart_gpio=0`, `[mmc] force_erase=1`, transfer
  size 1 MiB, and policies `uboot` at 0.
- USB IDs the cloner listens for include `a108:eaef` (X2000/X2600 boot ROM).

There is no Creality or FlashForge X2600 `.ingenic` known to us. (Creality's newer K1-family
boards use the X2600E, see nocry `docs/x2000-usbboot-findings.md`; no package of theirs was
at hand.)

## 3. The Creator 5's eMMC

**Fact** (a Creator 5 Pro's eMMC, read in the dirty room; layout also in opencreator-os
`docs/printer-facts.md`):

| Name | GPT # | First sector | Sectors | Size | Contents |
|---|---|---|---|---|---|
| (boot area) | - | 0 | 2048 | 1 MiB | protective MBR, GPT (8 entries), SPL from 0x4400 |
| `kernel` | 1 | 2048 | 16384 | 8 MiB | slot 1 kernel, legacy uImage, load/entry 0x80F00000 |
| `rootfs` | 2 | 18432 | 204800 | 100 MiB | slot 1 root, squashfs (lzo, 128 KiB blocks) |
| `kernel2` | 3 | 223232 | 16384 | 8 MiB | slot 2 kernel |
| `rootfs2` | 4 | 239616 | 204800 | 100 MiB | slot 2 root |
| `ota` | 5 | 444416 | 2048 | 1 MiB | boot flag text `ota:kernel` or `ota:kernel2` |
| `usershare` | 6 | 446464 | 2097152 | 1 GiB | ext4, `/usr/prog` |
| `userdata` | 7 | 2543616 | 11935744 | 5.7 GiB | ext4, `/usr/data` |
| (free) | - | 14479360 | 585728 | 286 MiB | unused to the end |

- The disk is 15065088 sectors. The GPT header says first usable 34 and last usable 15065087,
  the same as its backup header LBA (Ingenic's GPT creator does this; the UEFI rule would be
  15065054). All partitions have type EBD0A0A2-B9E5-4433-87C0-68B6B72699C7 and GUIDs unique
  to the printer. No `sn_mac` or `rtos` partition.
- The boot area: a 512-byte header at 0x4400, then the SPL's code at 0x4C00, about 200 KiB:
  "U-Boot SPL 2013.07" built by FlashForge in Nov 2025. The SPL boots Linux directly (no
  U-Boot proper): it reads the `ota` partition and starts `kernel2` with
  `root=/dev/mmcblk0p4` for `ota:kernel2`, otherwise `kernel` with `root=/dev/mmcblk0p2`, with
  a built-in command line (console ttyS0 115200, `loglevel=8`, memory arguments, `init=/linuxrc`,
  `rootfstype=squashfs ro`).
- **Ingenic**: this is Ingenic's U-Boot configuration `x2600e_base_ota_xImage_msc0`
  (`SPL_OS_BOOT`, `SPL_OS_OTA_BOOT`, `GPT_TAB_BUILT_IN`, `GPT_CREATOR`), whose built-in
  partition table (`board/ingenic/x2600_base/partitions.tab`) is the same layout up to `ota`
  (Ingenic's then puts `userdata` where FlashForge put `usershare`). The source is public:
  Ingenic's X2600 SDK v5.0 `u-boot/` and k1-debian/u-boot (both GPL-2.0). The make target
  writes `u-boot-with-spl-mbr-gpt.bin` (MBR + GPT + SPL), the file name Creality's packages use.
- **Inference**: with `GPT_TAB_BUILT_IN` the SPL takes partition places from its own table,
  not from the eMMC's GPT, so the table OCFS builds into its SPL and the GPT it writes must
  agree. The `ota` flag is the only thing the SPL reads at boot; FlashForge's OTA scripts write
  the other slot and flip the flag.

## 4. An OCFS package for the Creator 5

`ingenic/creator5-layout.json` (our own) records the layout above and OCFS's burn policy;
`ingenic/pack.py` (our own, MIT, standard-library Python) writes the package:

- `configs/platforms.cfg`: `[current] board=ocfs_creator5_mmc0_linux.cfg`,
  `platform="13,x2600"`.
- `configs/x2600/ocfs_creator5_mmc0_linux.cfg`, written by pack.py:
  - `[ddr]`, `[gpio]`, `[info]`: Ingenic's X2600 eMMC template values (24 MHz crystal, CPU
    800 MHz as the printer's device tree says, DDR 400 MHz, console `uart_gpio=0` = UART0 on
    PE09, which is the printer's console UART, `[gpio] config="-1,0,-1,-1,"`). **Inference /
    to confirm on a printer**: the Creator 5's DDR part (the burner auto-adapts) and whether
    msc0 should use the 1.8 V pin group (index 1): its eMMC runs HS200 at 1.8 V.
  - `[mmc] force_erase=2`, `erase_list` = the boot area, both slots and `ota`
    (0x0-0xD9FFFFF) by default ("keep-data"): usershare and userdata stay for first boot to
    inspect (to keep a printer's calibration and Wi-Fi). `--erase all` erases everything.
  - Policies: `uboot` at 0 (`u-boot-with-spl-mbr-gpt.bin`), `kernel` 0x100000 and `kernel2`
    0x6D00000 (`xImage`), `rootfs` 0x900000 and `rootfs2` 0x7500000 (`rootfs.squashfs`), `ota`
    0xD900000 (`ota.bin`, `ota:kernel` padded to 512 bytes); `usershare` 0xDA00000 and
    `userdata` 0x4DA00000 disabled unless images are given (tests only: on a printer first boot
    makes them). Both slots get the same system, so the printer boots whichever the flag names.
  - `attribute="<package name>|<file>"` as Ingenic's packer writes it.
- `images/u-boot-with-spl-mbr-gpt.bin`: a protective MBR, a GPT of our own (8 entries, the
  layout above, GUIDs derived from fixed names so builds are reproducible, last usable LBA per
  UEFI), padded to 0x4400, then the SPL when one is given (`--spl`): `./build.sh boot` builds it
  (boot/spl/README.md).
- `--cloner DIR` adds Ingenic's X2600 files from a cloner folder (`configs/x2600/`,
  `firmwares/x2600/`, `ddrs/`, `security*`) so the package opens in Ingenic's cloner as
  Creality's do. Without it the package holds only OCFS's own files (enough for nocry and
  scribbler, and for a cloner that supplies its own `firmwares/x2600`). **To decide**
  (docs/plan.md): ship Ingenic's burner binaries in the package, or build the burner from the
  SDK's U-Boot (`burner_x2600`), as nocry did for the X2000.

Commands:

    python3 ingenic/pack.py pack --out OCFS-creator5.ingenic \
        --image xImage=out/xImage --image rootfs.squashfs=out/rootfs.squashfs \
        --spl out/u-boot-with-spl.bin [--cloner ~/cloner-2.5.80.4-ubuntu_alpha]
    python3 ingenic/pack.py show OCFS-creator5.ingenic        # also reads Creality's packages
    python3 ingenic/pack.py apply OCFS-creator5.ingenic --out emmc.img --layout ingenic/creator5-layout.json
    python3 ingenic/pack.py apply OCFS-creator5.ingenic --onto --out emmc.img   # an existing eMMC image, user data kept

`apply` writes what the enabled policies say into an eMMC image as the cloner would (erased =
zeros, sparse), plus the backup GPT the cloner does not write. scribbler makes a Creator 5
from such an image today.

## 5. Checked so far (phase 1)

- `pack.py show` reads both Creality packages and lists the same policies, offsets and
  erase ranges as nocry's notes.
- `ingenic/make-placeholder.sh` writes a placeholder package (a uImage header over a text as
  the kernel, a small squashfs as the root) and an eMMC image from it with small test
  usershare/userdata file systems. `sfdisk -V` finds the GPT valid. scribbler (installed CLI)
  accepted the image: `scribbler create "test - ocfs placeholder" flashforge-creator5-pro IMAGE
  chips=<OpenCreator's Kalico builds>` made the printer (it read OpenCreator's Klipper
  configuration from userdata and the `MACHINE=` line from usershare). It was not started: the
  placeholder kernel does not boot. The printer was deleted afterwards.
- Not yet: Ingenic's cloner opening an OCFS package (needs a Linux or Windows machine with the
  cloner and, for a real write, a printer in USB boot mode); nocry reading it (nocry's reader
  accepts the X2000E K1 family's partition names only; see docs/plan.md).
