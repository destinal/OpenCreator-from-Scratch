# CR4: `IAPCommand`, the board flasher for the eBoard, heaterBoard and levelBoard

**Status: interface complete, wire protocol partly specified.** The protocol facts below
come from OpenCreator's documentation (MIT); the frame layout still has to be settled by the
dirty room (method at the end) before an implementation can be finished.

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

## Still to specify (dirty room, phase 2)

1. The frame layout: header bytes (XMODEM-1K uses `STX`, block number, its complement), whether
   the payload is the raw binary image from the HEX file's lowest address or carries an
   address field, padding of the last frame (0xFF or 0x1A), the CRC-16 variant (XMODEM
   CRC-16/CCITT, polynomial 0x1021, initial 0, is the expectation) and its byte order.
2. Acknowledgements and retries: `ACK` 0x06 / `NAK` 0x15 / `CAN`, timeouts, retry count.
3. What happens after `EOT`: whether the boot stage starts the new application by itself.
4. Whether any GPIO is touched (the original carries sysfs GPIO code; OpenCreator resets the
   boards through Kalico instead).

Method: run FlashForge's `IAPCommand` inside the emulated Creator 5 (scribbler), never on a
host, against the emulated N32 boot stage, tap the UART (scribbler `tools/serial-tap.py`) and
record the exchange as test vectors (`vectors/iap-*.json`: bytes each way with timing). The
clean implementation must reproduce those exchanges.
