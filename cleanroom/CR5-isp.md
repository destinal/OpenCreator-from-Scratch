# CR5: `ISPCommand`, the mainboard flasher

The Creator 5's mainboard chip (GigaDevice GD32H737) is flashed through its ROM bootloader on
its USART, which speaks ST's USART bootloader protocol. That protocol is public (ST
application note **AN3155**, "USART protocol used in the STM32 bootloader"; GigaDevice's
GD32 ISP follows it). The open tool `stm32flash` implements it. CR5 is therefore mostly an
interface specification: a program with the command line, GPIO handling and output
OpenCreator's callers expect.

## Callers and command line (opencreator-fs, MIT)

    ISPCommand HEXFILE /dev/ttyS2 115200

`oc-mcu-flash` and the updater's power-on flash call it exactly so, from
`/usr/prog/PROGRAM/control/<newest version>/` (CR2). FlashForge's own update script calls it
with the HEX file alone; the replacement takes the port and baud as optional, defaulting to
`/dev/ttyS2` and 115200. An optional `-verbose` gives more output.

## Into and out of the ROM bootloader (OpenCreator `config-docs/CREATOR5_LIVE_MCU_FLASH.md`)

- BOOT0 is GPIO 50 of the X2600 (Linux GPIO number; PB18), reset is GPIO 49 (PB17).
- Enter: BOOT0 high, pulse reset (low, then high), wait for the chip to start its ROM
  bootloader (about 100 ms), then the AN3155 sync byte 0x7F, expect `ACK` 0x79.
- Leave: BOOT0 low, pulse reset: the new firmware starts.
- On failure leave BOOT0 high (the next attempt, or a USB update, recovers); never leave the
  chip half-written without saying so.
- GPIOs through `/sys/class/gpio` (export, direction out, value) or the GPIO character device.

## Protocol (AN3155)

8 data bits, even parity, 1 stop bit. Commands used, in order: Get (0x00), Get Version
(0x01), Get ID (0x02), Erase (0x43) or Extended Erase (0x44) as Get reports, Write Memory
(0x31) in blocks of at most 256 bytes, length a multiple of 4, Read Memory (0x11) to verify,
and optionally Go (0x21). Every command byte is followed by its complement; every
address/length block by an XOR checksum. The data comes from the Intel HEX file (types
00/01/04); the mainboard's image starts at the chip's flash base 0x08000000.

## Output and exit status

- After write and verify succeeded, print a line containing `finished successfully` (one of
  the patterns the callers search for, with `STM32Write: success`), exit 0.
- Otherwise print the reason (no answer, erase failed, write failed at an address, verify
  failed) and exit non-zero; up to 3 attempts inside the program are fine.

## Test vectors

Against an STM32 or GD32 dev board, or scribbler's emulated GD32H737 once it models the ROM
bootloader (not checked whether it does today):

| # | Case | Expected |
|---|---|---|
| 1 | valid `mainBoardGD.hex` from OpenCreator's Kalico build | `finished successfully`, exit 0; the chip runs Kalico (Klipper connects at 460800 on ttyS2) |
| 2 | chip does not answer the sync byte | non-zero exit within 30 s, none of the success strings |
| 3 | HEX file with a bad checksum | refused before touching the chip |
| 4 | the byte stream for a 16-byte HEX file | Get, Get Version, Get ID, Erase, one Write Memory of 16 bytes at 0x08000000, one Read Memory of 16 bytes |

## Amendment A1 (dirty room, 2026-12-04): what FlashForge's flasher does, and the differential test

From static analysis of FlashForge's `ISPCommand` and from running it and the clean-room one
(commit 96fa982) inside the emulated Creator 5 against the same stand-in bootloader: an
AN3155 responder on a pseudo-terminal, written from the application note. The emulated
GD32H737 has no ROM bootloader yet. Facts only.

### The original, step by step

- **Command line:** `HEXFILE [TTY [BAUD]]`, with `-verbose` anywhere. `TTY` defaults to
  `/dev/ttyS2`, `BAUD` (decimal) to 115200. The port is opened raw, 8 data bits, even
  parity, 1 stop bit.
- **Attempts:** up to 3, with 1 s between. An attempt is: enter the bootloader, Get, erase,
  write everything, read everything back.
- **Entering the bootloader:** BOOT0 (GPIO 50) made an output and set high; 500 ms; reset
  (GPIO 49) made an output and set low; 500 ms; reset high; 500 ms. Then the byte `0x7F`,
  waiting up to 20 s for an answer, up to 4 times. Both `0x79` and `0x1F` count as
  connected (`0x1F` is what a bootloader that is already in step answers). If none of the
  4 is answered, the whole entry (the pin sequence included) is repeated, up to 4 times.
  The pins are driven through `/sys/class/gpio` (exported when needed).
- **Commands sent:** Get (0x00) only. It does not send Get Version or Get ID. From Get's
  answer it looks at the seventh command code: if that is 0x43 it erases with Erase (0x43)
  and the global code (`FF 00`); otherwise with Extended Erase (0x44) and the global code
  (`FF FF 00`).
- **Write Memory (0x31):** the image in address order, 256 bytes a block. The last block is
  made a multiple of 4 bytes long with 0xFF. Each command is the usual AN3155 exchange
  (command and complement, address and checksum, length-minus-one, data, checksum).
- **Read Memory (0x11):** the same addresses again, up to 256 bytes a read, the last read
  as long as the data left (not rounded up). Every byte is compared.
- **Waits:** up to 20 s for every answer byte. Before each command the port's buffers are
  discarded; after sending a command it pauses 0.5 ms.
- **On success:** the port is closed, BOOT0 is set low, reset is pulsed (low 500 ms, high,
  500 ms), **both GPIOs are unexported**, a line containing `finished successfully` is
  printed, exit status 0.
- **On failure** (after the third attempt): BOOT0 is set **low** all the same, reset is
  pulsed, both GPIOs are unexported, exit status 255. So the original does not leave BOOT0
  high after a failure (OpenCreator's note says it does): the chip is restarted into
  whatever its flash then holds.
- **Output:** after the write stage, **before** the read-back, it prints a line containing
  `STM32Write: success`. A run whose read-back then fails has that string in its output and
  a non-zero exit. OpenCreator's `oc-mcu-flash` looks only for `finished successfully` here,
  so it is not misled.
- **The HEX file:** as CR4's original: a record with a bad checksum ends the reading, and
  what was read up to there is flashed and reported as a success. Record types 00 and 04
  are used, the rest ignored.
- **A silent chip:** with its waits the original needs about 5.5 minutes for one attempt
  and over 16 minutes for all three before it gives up.

### What this changes for the replacement

Nothing in the protocol. The replacement differs from the original on purpose where the
specification above is safer: it refuses a bad HEX file, gives up on a silent chip within
30 s, prints no success string unless the read-back passed, and leaves BOOT0 high after a
failure. Two points to take from the original:

1. **Release the GPIOs.** Unexport GPIO 49 and GPIO 50 at the end of every run that
   exported them, on success and on failure. The pins keep their levels. (Stock leaves
   `/sys/class/gpio` as it found it; the replacement at 96fa982 leaves both exported.)
2. **Give the chip the original's time.** Hold each step of the entry and exit sequence
   for 500 ms (BOOT0, reset low, reset high) before the first `0x7F`. The specification's
   "about 100 ms" is not proven on a printer; the original's 500 ms is.

Get Version and Get ID after Get are harmless and may stay. The last read-back may be
rounded up to the written length.

### Test vectors (added, against a stand-in bootloader)

Images (we made them), all at 0x08000000 in 16-byte records: `isp-16` (bytes 00-0F),
`isp-1501` (1501 bytes, byte i = (7 i + 3) mod 256), `isp-5000` (5000 bytes,
(13 i + 1) mod 256).

| # | Case | Expected |
|---|---|---|
| 5 | `isp-16`; the bootloader lists Extended Erase | `7F`; `00 FF`; `44 BB`, `FF FF 00`; `31 CE`, `08 00 00 00 08`, `0F` + 16 bytes + checksum; `11 EE`, `08 00 00 00 08`, `0F F0`; `finished successfully`; exit 0 (Get Version and Get ID may follow Get) |
| 6 | `isp-16`; the bootloader lists Erase (0x43) instead | as 5 with `43 BC`, `FF 00` for the erase |
| 7 | `isp-1501` | 6 writes: five of 256 bytes and one of 224 (221 bytes and three 0xFF) at 0x08000500; the chip holds the image and `FF FF FF` after it |
| 8 | `isp-5000` | 20 writes (19 of 256, one of 136); the chip holds the image |
| 9 | the first read-back returns a wrong byte, once | a second attempt (`7F` answered `1F`, Get, erase, write, read); `finished successfully`; exit 0 |
| 10 | the first write's data is answered `1F`, once | the same: a second attempt succeeds |
| 11 | after any run | `/sys/class/gpio/gpio49` and `gpio50` do not exist; after a success BOOT0 is low and reset high |

### Differential test, 2026-12-04 (clean room at 96fa982)

| Test | Result |
|---|---|
| 1, with OpenCreator's `mainBoardGD.hex` (9e4954a) against the stand-in | pass: the stand-in's flash holds the same 35 532 bytes after either flasher. The stream is the original's plus Get Version and Get ID. |
| 2 (silent chip) | pass (non-zero exit after 7 s) |
| 3 (bad checksum) | pass (refused) |
| 4, 5, 6, 7, 8 | pass (same flash contents and, apart from the two extra commands and the length of the last read, the same bytes) |
| 9, 10 | pass |
| 11 | **fail**: both GPIOs are still exported after a run (new in this amendment) |

Not tested: the real ROM bootloader, and the pin timing against a real chip (point 2).
