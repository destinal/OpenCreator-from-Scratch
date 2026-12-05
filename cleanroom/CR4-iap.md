# CR4: `IAPCommand`, the board flasher for the eBoard, heaterBoard and levelBoard

**Status: complete (amendments A1 and A2, 2026-12-04).** The wire protocol is settled by the dirty
room (amendment A1 at the end). A1 **replaces** the provisional answer to clean-room question
Q4 (XMODEM-1K). Where A1 and the earlier sections disagree (the link's parity, the frame), A1
holds.

## Where it is used

OpenCreator flashes the Creator 5's three Nations boards (N32G455 eBoard and heaterBoard,
N32G430 levelBoard) through the small boot stage FlashForge keeps at the start of each chip's
flash (it stays in the chip; OCFS never touches it). Callers, all MIT, opencreator-fs:
`mcu-flash/oc-mcu-flash`, `startup/opencreator_updater.py` (`stage_boot_flash`, its
`BOOT_FLASH_SH`), and the installer's `flash-mcu-firmware.sh`. They find the program as
`/usr/prog/PROGRAM/control/<newest version>/IAPCommand` (CR2).

## Command line

    IAPCommand [-verbose] HEXFILE TTY [BAUD]

- `HEXFILE`: an Intel HEX file (OpenCreator's Kalico builds `eBoard.hex`, `heaterBoard.hex`,
  `levelBoard.hex`; record types 00 data, 01 end, 04 extended linear address; the data starts
  at 0x08010000 for the N32G455 boards and 0x08004000 for the N32G430, see scribbler's
  `docs/creator5-provenance.md` B1).
- `TTY`: `/dev/ttyS5` (eBoard), `/dev/ttyS4` (heaterBoard), `/dev/ttyS7` (levelBoard).
- `BAUD`: optional; the callers leave it out. The link runs at 115200 baud, 8 data bits,
  even parity, 1 stop bit, no flow control (OpenCreator `config-docs/CREATOR5_LIVE_MCU_FLASH.md`).
- `-verbose`: more output; never used by the callers.

## Output and exit status the callers rely on

- The callers decide success by searching the output (stdout and stderr together) for one of
  the strings `STM32Write: success`, `sendFileSuccessful`, `finished successfully`
  (`oc-mcu-flash` and the updater's `BOOT_FLASH_SH`, MIT). The replacement must print a line
  containing `STM32Write: success` after a verified upload, and must print none of the three
  strings otherwise.
- Exit status 0 on success, non-zero on failure (the callers also retry up to 3 times).
- A run must give up within about 60 s when the board does not answer.

## What the board's boot stage does (facts from OpenCreator, MIT)

- The board is in its boot stage after power-on, or after Kalico's `C5_MCU_BOOTLOADER` (which
  resets it without the backup-register flag 0x1234). OpenCreator pauses its wake script first,
  because that script would release the board into its application.
- The boot stage announces itself with a "Ready" banner and is released into the application by
  `A`, answered 0x06 (`startup/scripts/08-mcu-wake.sh`, `config-docs/CREATOR5_MCU_WAKE.md`).
  The flasher must not send `A`.
- The upload is XMODEM-like: the board sends `C` to ask for a transfer with CRC-16; the file
  goes in 1 KiB frames each protected by a CRC-16; `EOT` ends it
  (`config-docs/CREATOR5_LIVE_MCU_FLASH.md`).

## Amendment A1 (dirty room, 2026-12-04): the protocol as FlashForge's flasher speaks it

Settled by static analysis of FlashForge's `IAPCommand`. The protocol was then checked by
running it inside scribbler's emulated Creator 5 against a stand-in board on a pseudo-terminal
(scribbler's boot stage does not model the upload). The vectors below were recorded that way.
Facts only; the earlier "XMODEM-1K" answer (QUESTIONS.md Q4) is withdrawn.

### Link

- Raw mode, **8 data bits, no parity, 1 stop bit**, no flow control, for every board. The
  flasher sets this itself whatever the port was set to before. (OpenCreator's notes say 8E1
  for the link; the original opens 8N1, and that is what flashes boards.)
- Baud: the third argument (decimal) if given, else 115200. The callers always use 115200.
- Port: the second argument, else `/dev/ttyS5`.

### Session

1. Wait 1 s after start.
2. **Drain:** read and show whatever the board sends (its "Ready" banner). Wait up to 3 s for
   the first byte. After data has come, stop at the first 20 ms without data.
3. **Connect:** send `C` (0x43). Discard anything already received. Wait up to 5 s for one
   byte:
   - `0x06`: the board takes an upload. Go on.
   - `0x07`: the board declines the upload. Print a message saying so, write nothing, and
     exit with status 0. None of the three success strings is printed, so the callers count
     the run as failed.
   - anything else, or nothing: try again. There are 4 attempts in all, then print that the
     board did not answer and exit non-zero.
4. **Frames:** one frame per 1 KiB block of the image, in order, each **1030 bytes**:

   | Offset | Size | Content |
   |---|---|---|
   | 0 | 1 | 0x01 |
   | 1 | 1 | block number, from 0, low 8 bits (wraps after 255) |
   | 2 | 2 | number of valid bytes in this block, little-endian (1024 except in the last block) |
   | 4 | 1024 | the block's data; bytes after the valid ones are 0xFF |
   | 1028 | 2 | CRC-16/XMODEM (polynomial 0x1021, initial 0, no reflection, no final XOR) of the 1024 data bytes, padding included, **little-endian** |

   No address is sent and there is no complemented block number. The board places block n
   at its application start + n x 1024.
5. **Acknowledgement:** after each frame, wait up to 5 s for one byte. `0x06` moves on to the
   next frame. Anything else (`0x15` included) or nothing sends the same frame again. After
   the third failed wait, give up: print a line saying so and exit non-zero. (The original
   sends the frame a fourth time before giving up; a replacement need not.) There is no `CAN`
   handling.
6. **End:** when every frame has been acknowledged, print a line containing
   `sendFileSuccessful`. Then send `EOT` (0x04) and wait up to 5 s for one byte. If it is
   `0x06`, also print a line containing `STM32Write: success`. **Exit status 0 once every
   frame has been acknowledged**, whatever the answer to `EOT`.
7. Afterwards the original creates the empty file `/root/N32` and syncs. A replacement may
   do the same; nothing in OpenCreator reads it.

Nothing else is sent. No GPIO is touched: the board is put into its boot stage by Kalico's
`C5_MCU_BOOTLOADER` or by power-on, and the board starts the new application by itself after
`EOT`.

Worst cases: no board answers, about 24 s (1 + 3 + 4 x 5); a board that stops answering,
15 s per frame. Both are within the 60 s the callers allow.

### The image

- Intel HEX records 00 (data), 04 (upper 16 address bits) and 01 (end). Others are ignored.
- The image is the data from the first data record's address onwards. It must be
  **contiguous**: the frame carries no address. The original starts a new block at the next
  address it has not seen, so a gap would silently move every later byte down. **A
  replacement must refuse an image with a gap**, with a message and non-zero exit, before it
  sends anything. OpenCreator's Kalico builds have none.
- A record with a bad checksum: the original stops reading at it and flashes what it read up
  to there. **A replacement must refuse the file** with a message and non-zero exit, before
  touching the port. This is deliberately safer than the original.
- A file that cannot be opened: message, non-zero exit.

### Test vectors

Images used (we made them; they are not FlashForge's):

- `iap-16`: 16 bytes 00 01 ... 0F at 0x08010000. HEX:

      :020000040801F1
      :10000000000102030405060708090A0B0C0D0E0F78
      :00000001FF

- `iap-1500`: 1500 bytes at 0x08010000, byte i = (7 i + 3) mod 256, in 16-byte data records.
- `iap-2048`: 2048 bytes at 0x08004000 (the N32G430's application start), byte i = i mod 256.

| Image | Frame | Bytes 0-3 | CRC (bytes 1028-1029) | Last 6 bytes |
|---|---|---|---|---|
| iap-16 | 0 | `01 00 10 00` | `8e 7e` (0x7E8E) | `ff ff ff ff 8e 7e` |
| iap-1500 | 0 | `01 00 00 04` | `e2 7b` (0x7BE2) | `e7 ee f5 fc e2 7b` |
| iap-1500 | 1 | `01 01 dc 01` (476 bytes) | `61 46` (0x4661) | `ff ff ff ff 61 46` |
| iap-2048 | 0 | `01 00 00 04` | `e0 c2` (0xC2E0) | `fc fd fe ff e0 c2` |
| iap-2048 | 1 | `01 01 00 04` | `e0 c2` (0xC2E0) | `fc fd fe ff e0 c2` |

The CRC routine's check value: CRC-16/XMODEM("123456789") = 0x31C3.

Exchanges (board -> flasher shown as "B:", flasher -> board as "H:"):

| # | Board behaviour | Expected from the flasher |
|---|---|---|
| A | B: `Ready\r\n`, then answers `C` with 0x06, every frame with 0x06, `EOT` with 0x06 | H: `C`, the frames above in order, 0x04; prints `sendFileSuccessful` and `STM32Write: success`; exit 0 |
| B | as A, but answers the first frame with 0x15 once | frame 0 sent twice, then the rest as A; exit 0 |
| C | answers `C` with 0x07 | says the board declined; no frame; none of the success strings; exit 0 |
| D | never answers | `C` 4 times, about 5 s apart; says the board did not answer; exit non-zero; no success string; done within 30 s |
| E | as A, but no answer to `EOT` | prints `sendFileSuccessful`, not `STM32Write: success`; exit 0 |

A differential test runs FlashForge's original and the replacement against the same stand-in
board inside the emulator; main reports only pass or fail.

## Amendment A2 (dirty room, 2026-12-04): gaps in the image, and the differential test's result

From the differential test: FlashForge's flasher and the clean-room one (commit 96fa982) run
inside the emulated Creator 5 against the same stand-in board. Facts only. Where A2 and A1
disagree, A2 holds.

### Correction to A1's "The image": gaps are filled, not refused

A1 said OpenCreator's Kalico builds have no gap and that a replacement must refuse an image
with one. **That was wrong.** OpenCreator's `mcu-firmware/eBoard.hex` (opencreator-fs
9e4954a) has a 2-byte gap at 0x08019B5E (alignment padding between two sections). The
original flashes that file, and so must the replacement. All four builds also carry a
type 05 record (start address), which is ignored.

What the original does with a gap:

- It lays the data into 1 KiB blocks counted from the first data address. Data that falls
  inside a block already begun goes to its own offset in that block. Bytes no record wrote
  stay 0xFF. So **a gap that lies inside one block is sent as 0xFF**, and the frames are the
  same as for a contiguous image with 0xFF in the gap. The valid-byte count of such a block
  runs through the gap (it is the end of the block's data minus the block's start).
- It goes wrong when the data resumes beyond the block it was filling, at an address that is
  not a block's start: it begins the next block at that address. Since the frame carries
  no address, every later byte lands too low in the flash. No OpenCreator build has such a
  gap.

**The replacement:** take the image as the address range from the first data record's
address to the end of the highest data, with **every byte no record wrote set to 0xFF**, and
cut that range into frames as A1 says. This gives the original's frames wherever the
original is right, and right frames where it is not. Refuse, before touching the port, only:
a file with no data record; a data record below the first data record's address; an image
longer than 512 KiB (more than any of the three chips holds).

### Small points

- **Discard, then send.** A1's step 3 has the original's order: send `C`, then discard
  what was received. That is safe only because a UART cannot answer that fast. A replacement
  should discard first and then send, so that an answer is never thrown away. Do not discard
  after sending a frame or `EOT` either.
- **The banner need not be waited for.** A replacement that waits 3 s for a first byte
  after opening the port, and one that sees the banner at once, are both right.

### Test vectors (added)

Images (we made them): all at 0x08010000, in 16-byte data records.

- `iap-gap-in-block`: bytes 0-1007 are (3 i + 5) mod 256; addresses +1008 and +1009 have no
  record; bytes 1010-1499 are (11 j + 5) mod 256 with j counted from 0 at +1010.
- `iap-gap-across`: the same first 1008 bytes; nothing from +1008 to +1039; the same
  490 bytes at +1040.
- `iap-wrap`: 300 x 1024 + 100 bytes, byte i = (29 i + 5) mod 256 (a type 04 record at each
  64 KiB).

| Image | Frame | Bytes 0-3 | CRC (bytes 1028-1029) | Note |
|---|---|---|---|---|
| iap-gap-in-block | 0 | `01 00 00 04` | `8f 0d` | data bytes 1008 and 1009 are `ff ff` |
| iap-gap-in-block | 1 | `01 01 dc 01` (476 bytes) | `c1 58` | |
| iap-gap-across | 0 | `01 00 00 04` | `96 e0` | data bytes 1008-1023 are 0xFF |
| iap-gap-across | 1 | `01 01 fa 01` (506 bytes) | `22 20` | starts with 16 bytes 0xFF, then the 490 |
| iap-wrap | 256 | `01 00 00 04` | | the block number has wrapped |
| iap-wrap | 300 (last) | `01 2c 64 00` (100 bytes) | `d9 5f` | 301 frames in all |

| # | Exchange | Expected from the flasher |
|---|---|---|
| F | board as in A, image `iap-gap-in-block` | the two frames above, `EOT`; both success lines; exit 0 |
| G | board as in A, image `iap-gap-across` | the two frames above (the gap filled), `EOT`; exit 0 |
| H | board as in A, image `iap-wrap` | 301 frames, numbers 0-255 then 0-44; exit 0 |
| I | board as in A, OpenCreator's `eBoard.hex`, `heaterBoard.hex`, `levelBoard.hex` (9e4954a) | 40, 32 and 30 frames; both success lines; exit 0 |

### Differential test, 2026-12-04 (clean room at 96fa982)

| Test | Result |
|---|---|
| frame vectors `iap-16`, `iap-1500`, `iap-2048` | pass |
| exchanges A, B, C, D, E | pass |
| H (`iap-wrap`) | pass |
| I, `heaterBoard.hex` and `levelBoard.hex` | pass: the same bytes from both flashers |
| I, `eBoard.hex` | **fail**: refused for its gap (A1's rule, withdrawn above) |
| F, G | **fail**: refused (the same rule) |

The original passes A-F, H and I, and fails G in the way described above.
