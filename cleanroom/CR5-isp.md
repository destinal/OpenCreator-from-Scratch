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
