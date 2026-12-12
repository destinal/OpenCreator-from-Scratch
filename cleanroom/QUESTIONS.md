# Clean-room questions

Questions the clean-room implementer asked while working from the specifications, and the
answers. Main relays them to the dirty room. An answer here amends the specification it names.

## Answered (2026-12-04, by main)

**Q1 (CR1): the model prompt.** The specification does not describe the touchscreen prompt.
- (a) No touch at all (an emulator without touch, a broken screen): wait with no timeout.
  Before asking, check the override file `/usr/data/ocfs-machine` (one word, `Creator5` or
  `Creator5Pro`).
- (b) After the user answers, write the answer to `/usr/data/ocfs-machine`. A reflash keeps
  userdata (Q12), so the printer keeps its model.
- Order: the `MACHINE=` line of an existing `/usr/prog/app_startup.sh`, then
  `/usr/data/ocfs-machine`, then the prompt (which also writes the file).
- scribbler writes `MACHINE=` into `app_startup.sh` itself, so an emulated printer does not
  reach the prompt unless main starts one without it.
*The prompt itself is specified by CR1 amendment A1 (dirty room, 2026-12-05). The models
are offered one after the other, and a touch anywhere chooses the one on show. A second
touch confirms within 10 s; doing nothing returns to the question. A1 replaces the
touch-position prompt. The order and rules above stand.*
*Superseded (2026-12-12) by CR1 amendment A2: each package names its model, first boot
writes it to `/usr/data/ocfs-machine`, and nothing is asked. The prompt is withdrawn.*

**Q2 (CR8): `cmd_pwm enable_channels` / `disable_channels`.** Kalico's `creator5_beeper.py`
(d949eb53) calls `cmd_pwm enable_channels <pin>` and `cmd_pwm disable_channels <pin>`, which
CR8 does not list. Confirmed: they turn the output on and off, and the channel stays claimed.
The tick clock is 384 MHz / prescale, worked out from Kalico's own figures (64 MHz at prescale
6, 8 MHz at prescale 48). It is UNVERIFIED: main will check the pitch on scribbler's emulated
X2600 PWM. *Verified by CR8 amendment A1 (commit 99d9404). A1 also specifies `config`'s
`freq` as the output frequency, `set_level` switching the output on, and `config` failing
only while the output is on. The implementation follows A1.*

**Q3 (CR8): libjpeg.** `cmd_jpeg_display` needs libjpeg (turbo or 9). The r6.0.0 toolchain's
sysroot has none. The rootfs stage adds libjpeg-turbo to Buildroot and builds
`cleanroom/CR8-cmd-tools/` with its Makefile. The clean room does not hook into Buildroot.

**Q4 (CR4): frame layout.** Implement XMODEM-1K: `STX`, block number, its complement, 1024
bytes, CRC-16/XMODEM big-endian. The payload is the raw image from the HEX file's lowest
address, with the last frame padded with 0xFF. `ACK`/`NAK` with 10 retries; `CAN` aborts. It
stays UNVERIFIED until the dirty room's recorded vectors arrive.

**Q5 (CR5): erase.** A mass erase (`0x44` with `0xFFFF`, or `0x43` with `0xFF`) is fine: OCFS
always writes whole images.

**Q6 (CR1 step 6): the `Update` flag after `run.sh`.** Answer (main, 2026-12-04): leave it
to `run.sh`, as implemented, unless a spec amendment says otherwise.

Original question: CR1 says to run `run.sh`, sync and
reboot. It does not say who removes `Update`. If `run.sh` leaves it in place, every boot
flashes and reboots again. The implementation follows the specification: it does not remove
the flag, and leaves that to `run.sh`. Should `app_startup.sh` rename `Update` before
rebooting?

**Q7 (CR5): the pins after a failed flash, and the entry timing.** The main text says to
leave BOOT0 high after a failure and to wait about 100 ms; amendment A1 found that the
original sets BOOT0 low and resets the chip after a failure too, and holds every step
500 ms. **Answer (the owner, 2026-12-04, relayed by main): match the original.** After a
failed flash BOOT0 is left low and the chip is reset, so it restarts what its flash holds;
the entry steps use the original's 500 ms. Where the main text says otherwise, A1 as
decided here wins. *Implemented: into the bootloader BOOT0 high, 500 ms, reset low, 500 ms,
reset high, 500 ms; out of it, after a success and after a failure, BOOT0 low, 500 ms,
reset low, 500 ms, reset high, 500 ms; both GPIOs unexported.*

## Open (2026-12-04, from the clean room's work on amendments CR4 A2, CR5 A1 and CR8 A2)

Each is implemented as stated under "Now"; none blocks a vector.

**Q8 (CR5): GPIOs that were exported before the run.** A1's point 1 says to unexport GPIO 49
and 50 "at the end of every run that exported them"; vector 11 says that after any run
neither exists, and the original unexports both. Now: both are unexported after every run
that drove the pins, also when something else had exported them before. Is that right, or
should a GPIO found exported be left exported?

**Q9 (CR5): how far "match the original" goes.** Q7's decision names the pins after a
failure and the 500 ms steps. Now: also A1's 1 s between attempts. Not taken from the
original, because the specification calls the replacement's behaviour safer on purpose: a
bad HEX file is refused (the original flashes what it read); a silent chip is given up on
after three attempts of two `0x7F` with 1 s waits, about 15 s in all (the original: four
entries of four `0x7F` with 20 s waits, minutes); `STM32Write: success` is not printed
(the original prints it before the read-back); exit status 1, not 255. Should any of these
follow the original too? One value A1 does not state and that was not needed: whether the
original waits between closing the port and setting BOOT0 low.

**Q10 (CR4, CR5): what else the HEX reader refuses.** A2 says to refuse "only" a file with
no data record, a data record below the first one's address, and an image over 512 KiB
(with A1's bad checksum). Now the shared reader (`common/ihex.c`) also refuses, before the
port is touched: a line that is not a record, a record type above 05, a file without an end
record (cut short), data after the end record, and two records giving different values for
one address. It honours a type 02 record (segment address) where A1 says the original
ignores every type but 00, 01 and 04. All of these are malformed or unusual files that no
OpenCreator build is; is refusing them wanted, or should they be read as the original does?

**Q11 (CR8, `cmd_jpeg_display`): the pan position.** The main section says "the visible
area"; A2 item 2 says only the first 480 x 800 of `/dev/fb0` is written and the pan position
is not touched. Now: the picture is drawn (centred) in the visible area, which is the first
480 x 800 whenever the pan offset is 0, as in the differential test. If the display is ever
panned to the second frame, should the picture go to the first frame (as stock, unseen) or
to the visible one (as now)?

**Q12 (CR8, `cmd_pwm`): three things the host cannot show.**
- `active_level=0` (vector 12, optional) is made as A2 says, from the counts and the hold
  level: the pin's high and low times change places and the channel holds the pin high
  when off. The start level stays the kernel driver's (0), so within a period the high part
  may come at the other end than on stock (start level 0 there too, per A2 item 4, so
  probably the same). Not checkable without the pin or the start-level register.
- Between Kalico's `set_wc pc12 1 0` and its `disable_channels` (two processes, some
  milliseconds) the pin is high, because the channel is still on and A2 item 2 allows
  `set_wc H 0` to hold the active level while on, as stock does. If the buzzer should not
  see even that, `set_wc H 0` could hold the idle level instead; say so.
- `disable` and `disable_channels` now exit non-zero if the kernel refuses the idle duty or
  the switch-off (they report "done" only when the pin is idle). Before, `disable` ignored
  kernel errors.

**Q13 (CR2, for the spec side): the mode of a kept `wifi/wpa_supplicant.conf`.** CR2 says
"OCFS makes everything root-owned, scripts 0755, data 0644", and the on-target test asked
0644 of `wifi/wpa_supplicant.conf`. On a kept usershare that file has mode 0600 (it was
written by the Wi-Fi page and holds a password), and the test failed. **Ruling (main,
2026-12-04): a kept file keeps its mode; 0600 is right for a file holding a Wi-Fi password;
the set-up must not chmod kept files.** The set-up already left a kept file alone (it
writes the file, with 0644, only when it is missing or empty); the test now accepts 0644 or
0600 for it, and a host test checks that a kept 0600 file keeps mode and content. The
specification's sentence still reads as if 0644 held for every data file: it should say
that it holds for the files OCFS creates and that kept user files keep their modes. Not
decided, and left as it was: whether the empty file the set-up creates at first boot should
itself be 0600 (it holds no password yet, but will), and that the set-up's `chown -R 0:0`
still makes a kept file root-owned.

**Q14 (CR8, `cmd_jpeg_display`): the fourth byte without an alpha field.** The main section
says "32 bpp B,G,R,A" and "alpha 0xFF", and A2 item 2 "Alpha is 0xFF". OCFS's kernel
reports the frame buffer without an alpha field (`rgba 8/16,8/8,8/0,0/0`), and the
replacement wrote 0x00 there, since it took the alpha bits from that field. The
specification is clear enough: **now the fourth byte of a 32-bit pixel is always 0xFF**
(every bit that is not red, green or blue is set). Noted here because the specification
does not say what a frame buffer without an alpha field should get; confirm if stock
differs on such a kernel.

## Open (2026-12-05, from the clean room's work on CR1 amendment A1)

**Q15 (CR1 A1, `ocfs-ask-model`): three cases A1 does not state.** None blocks a vector;
each is implemented as stated under "Now", the reading that lets no model be chosen by
accident.
- **The last touch device goes away while touched.** A1 says the touched state changes only
  on a press or a release report, and that the program looks for devices again when none is
  left. A touch on a device that is gone can never be released, so read literally a
  counting press would hold its page for ever (no timeout), and the first release from a
  device found later would act on it. Now: when no device is left, the program forgets the
  touch (not touched, no counting press): the page changes on time again, and a device found
  later needs a fresh press and release on the page on show. While at least one device is
  left, the state is kept as A1 says. Is that right?
- **A malformed `OCFS_FB_GEOM` with a real frame buffer**, and **a plain frame-buffer file
  smaller than its geometry.** Now: both end the program with one stderr line and exit 2
  (A1 lists a malformed `OCFS_FB_GEOM` without a condition; a short file cannot be mapped
  whole, and writing past its end would kill the program).
- **A panel that sends neither `BTN_TOUCH` nor `ABS_MT_TRACKING_ID`** (multi-touch protocol A
  without tracking ids) gives no press under A1, so nobody can answer and the question runs
  until it is killed. Now: as A1 says. For main: please confirm that the GT9xx driver as
  OpenCreator loads it and scribbler's emulated panel both send one of the two.

## CR9 (asked 2026-12-05 by the clean room on the four SPL files; answered the same day)

Each was first implemented as stated under "Now" (the most literal reading). The dirty room's
answers are in [CR9-answers.md](CR9-answers.md); the code's comments now cite them.

**CR9-0 (all four): the headers the specification says "may be read".** The clean room did not
fetch them; it wrote stand-ins from the specification's words (`CR9-spl/host-tests/stubs/`),
with invented values where none is given. For main: please pass, as facts, (a) the prototype
in `common/spl/spl_gpt_partition.h` and the record type and the end of the generated
`partition_tab` (a count, an end record, or neither?); (b) whether `asm/arch/cpm.h` defines
`cpm_inl`/`cpm_outl` itself or another header must be included, and whether `get_ddr_size` is
declared in a header the SPL file should include; (c) whether the generated
`generated/pll_reg_values.h` values are field values (to be shifted into place) or whole,
already positioned register values, and whether `_EN_VALUE` is 0/1; (d) whether
`DDR_CHIP_ID` takes `TYPE_DDR2`/`TYPE_DDR3` as its type argument or the bit (0/1) itself.
Now: field values shifted into place and not masked; `TYPE_DDR3`/`TYPE_DDR2` passed;
`get_ddr_size` declared in the file with the specification's prototype; the four files
include `<common.h>` (and `<asm/io.h>`, `<asm/arch/cpm.h>`, `<ddr/ddr_common.h>`,
`<generated/pll_reg_values.h>`, `"spl_gpt_partition.h"`, `"spl_gpt_tab_data.h"` as
named).
*Answered (2026-12-05, dirty room via main): (a) the prototype is as the specification gives it; the
generated table is `static struct mmc_partition_data partition_tab[]` (not const), one record
per partition and nothing else, length by `sizeof`. (b) `asm/arch/cpm.h` defines
`cpm_inl`/`cpm_outl` over `readl`/`writel` but does not include `<asm/io.h>` (the file must);
`get_ddr_size` is declared in no header, so the file declares it. (c) field values, shifted
and not masked; `_EN_VALUE` is 0 or 1. (d) `TYPE_DDR3`/`TYPE_DDR2` (enum values 2 and 3);
type at bit 6, vendor at bit 3 (not masked), capacity at bit 0. **The real `DDR_CHIP_ID` does
not parenthesise its arguments, so `check_socid.c`'s expression arguments gave wrong ids
(0x2 for 0x89):** fixed, the three fields are now plain variables, and the stand-in macro is
unparenthesised like the real one; a test checks the answers' 0x89 (DDR3) and 0xc9 (DDR2).*

**CR9-1 (`spl_gpt_partition.c`).** Not stated: a null `name`, the table's length, duplicate
names. Now: a null name returns -1 and stores nothing; the length is the array's own
(`sizeof`); a record whose name is null is passed over (in case the generator ends the table
with one); the first record of a name wins.
*Answered (2026-12-05, dirty room via main): today's file has no null check and no end record to skip;
first match wins, -1 when none. No change; the null checks stay as harmless extras.*

**CR9-2 (`spl_auto_args_mem.c`).**
- No placeholder, only one of its markers, or the end marker before the start marker: the
  line is returned unchanged (a null `cmdargs` returns null). Only the first placeholder is
  replaced.
- Regions larger than the low part (more than 256 MB together, or more than a smaller RAM):
  "what is left" is taken as nothing (no wrap-around), Linux's `mem=` is then left out as
  any size of 0, and the regions are stacked from address 0. A configuration error either
  way; should it be refused or should it wrap as unsigned arithmetic would?
- Rounding up to a multiple of 4 in kilobyte mode is applied to the four regions only (the
  `_MB` times 1024 values already are); Linux's part and the high part are then multiples of
  4 anyway, so the question only matters if a later rule changes that.
- The high-memory `mem=` is always placed at 0x30000000 (768 MB) and sized RAM minus 256 MB,
  whatever the RAM size: 1024 MB of RAM gives `mem=768M@0x30000000`, reaching up to 1.5 GB.
  Confirm that the RAM above 256 MB really appears at 0x30000000 for every size.
- New text longer than the placeholder (never in the configurations used, per the
  specification): the rest of the line is moved down and the line grows; the caller's buffer
  must have the room. A RAM size of 0 with no regions leaves an empty replacement (two spaces where the
  placeholder was).
*Answered (2026-12-05, dirty room via main): all four readings confirmed or kept. Today's file assumes the
placeholder is there (the board's line always has it); regions over the low part would wrap
today but cannot occur (the Creator 5 reserves 16 MB rmem and 4 MB rtos); rounding applies to
the four regions only; the high part is always at 0x30000000; a longer replacement would
corrupt the line today, moved correctly here. The dirty room's differential check gave
byte-identical lines for 64-1024 MB with the Creator 5's constants; its 256 MB result
`mem=236M@0x0 rmem=16M@0xec00000 rtos_size=4M@0xfc00000` is now a host test.*

**CR9-3 (`pllsetting.c`).**
- Only the wait for a PLL's lock is bounded (65 000 polls, then on without a message; no
  `serial_debug`). The three waits on CPCSR have no limit, as the specification gives none:
  should they be bounded too?
- "Clear the enable bit, keeping the rest" is done as a read of the control register and a
  write of that value with bit 0 cleared. The new value's enable bit is always 1, since only
  PLLs with a non-zero `_EN_VALUE` are written.
- The generated values are not masked to their field widths (M has no stated width).
*Answered (2026-12-05, dirty room via main): today also bounds only the lock wait, at most 65 535 polls:
now 65 535 here too. Enable bit, CPCCR values, masks and no masking confirmed. Known
difference kept (main's decision): today's SPL prints four console lines (the A, M, E PLL
registers and the final CPCCR); this file prints none, to save bytes; the owner may decide
later. `pll_init`'s caller ignores its return value; `int` returning 0 is fine.*

**CR9-4 (`check_socid.c`).**
- Bit order of the doubled 20-bit value: read as one little-endian bit stream from bit 24 of
  word 0, so the first copy is word 0's bits 24-31 as its bits 0-7 and word 1's bits 0-11 as
  its bits 8-19; the second copy is word 1's bits 12-31 as its bits 0-19. Confirm this
  (the other reading would put word 0's byte at the top of the first copy).
- "Sets the start bit": the control register is written with the address and length value
  just written plus bit 0; it is not read back first.
- The wait for the EFUSE done bit has no limit, as the specification gives none.
- `ddr_id` is stored before the variant is looked at (the specification's order), so an
  unknown variant returns -1 but still gives the DDR id; on mismatched copies or zero nothing
  is stored.
- `chip_name` must have room for 7 bytes ("X2600E" and its NUL); the names are written in
  the case the specification gives.
*Answered (2026-12-05, dirty room via main): bit order confirmed (copy 2 is the value used); the start bit
is set by read-modify-write today: now done the same way; done wait unbounded today too;
ddr_id stored before the variant check confirmed; the caller passes a 32-byte name buffer.*

## CR10 (asked 2026-12-05 by the clean room on `spl_ota_slot.c`; answered the same day)

Each was first implemented as stated under "Now" (the safer reading where there was a choice).
The dirty room's answers are in [CR10-answers.md](CR10-answers.md); the code's comments and
`CR10-spl/PROVENANCE.md` now cite them.

**CR10-1: what `CONFIG_SYS_SPL_ARGS_ADDR` and `..._ADDR2` are.** The specification calls them
command lines and says they differ only in the root partition. U-Boot's GPL `spl.c` assigns
`CONFIG_SYS_SPL_ARGS_ADDR` to a `char *` without a cast (as a string literal would be), while
GPL `spl_mmc.c` casts it to `void *` as a read destination (as an address would be). Now: both
are cast to `char *` and returned, which is right for either form; the host tests run both
ways. For main: which is it on this board? If they are the texts themselves, the second one
(about the length of a command line) is new in the SPL with this file, since nothing else
names it; it is NOT in the measured size. Does it count towards the 450 bytes, or was it already
in the 22 248?
*Answered (2026-12-05, dirty room via main): string literals on this board (the address form
is for NOR boards only); the cast is right and stays. Both texts were already in the SPL (and in
the stand-in the 22 248 bytes were measured with); they do not count against the 450 bytes. The
test build with the texts now uses this board's root partitions (mmcblk0p2, mmcblk0p4).*

**CR10-2: the compiler and flags behind the 450-byte budget.** The specification does not say
how the SPL is compiled. Measured here with clang 23 (and zig cc 0.17) for MIPS32r2, `-Os -G0
-fno-stack-protector`, no unwind tables: non-PIC (`-fno-pic -mno-abicalls`) 426 bytes (388 of code,
38 of strings and the flag); PIC (`-fpic -mabicalls`) 474 bytes, over the budget. Now: the
non-PIC figure is taken as the one that counts (`make size` checks it and also prints the PIC
figure). For main: please measure the object in the real tree with its own cross compiler. If it
is over, the two optional read-error stops (CR10-3) can go: that saves 24 bytes (402 non-PIC,
450 PIC here).
*Answered (2026-12-05, dirty room via main): the SPL is built non-PIC (Ingenic's GCC 12.1,
`-Os -G 0 -fno-pic -mno-abicalls`, sections garbage-collected; MIPS32r2 o32), so the non-PIC
figure is the one that counts. Built in the real tree as it is: 364 bytes of code in
`spl_ota_load_kernel`; the whole SPL 22 240 of 22 528 bytes, 288 free (8 bytes fewer than
with the stand-in). The read-error stops stay.*

**CR10-3: read errors of the kernel, and the stop line.** The specification allows a clean
version to stop on a read error of the kernel's header or image (today the boot goes on). Now:
it stops, with the same one line as for a missing partition, `<name>: cannot load` (e.g.
`kernel2: cannot load`), then `hang()`; no flush, no fall-back. Two different texts did not fit
the budget (457 bytes). Today's line names "kernel" for either slot (not required); this one
names the partition actually chosen. A failed read of the ota sector is not an error: it
chooses the first slot, as the specification asks.
*Answered (2026-12-05, dirty room via main): confirmed; nothing after this function relies on
going on after such an error, and the line naming the slot actually chosen is fine.*

**CR10-4: two declarations taken from general knowledge of U-Boot.** The file relies on
`<common.h>` declaring `hang()` as not returning (the function ends with it) and declaring
`flush_cache_all()`. The clean room did not open `common.h` (not on its list). For main: please
confirm both in the tree, or say which header to include.
*Answered (2026-12-05, dirty room via main): `hang()` is declared not returning in `<common.h>`.
`flush_cache_all()` is declared in no header the file may include (only in an Ingenic header
without licence text, not to be included); GCC 12 warned of an implicit declaration, an error
from GCC 14. The file now declares `void flush_cache_all(void);` itself, and the stand-in
`common.h` no longer declares it, so the host build fails without it.*

Readings taken straight from the specification, recorded and not asked: only the 11 bytes
`ota:kernel2` are compared, so `ota:kernel20` or `ota:kernel2` followed by anything chooses the
second slot, while `ota:kernel` alone, `ota:kernel3` and the flag in other case or with a leading
space choose the first; the comparison is a loop in the file (no `memcmp`/`strncmp`, so that it
needs nothing more from the SPL's string library); the count is `ceil(size / 512)` with 512 as
the specification says (not `mmc->read_bl_len`).
