# Provenance: CR4 IAPCommand

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR4-iap.md` at OCFS commit af2ab17, amended at 99d9404 (A1), and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (Q4).

## Other material read

- OpenCreator (MIT), opencreator-fs at 9e4954a3: `mcu-flash/oc-mcu-flash` (the command line and
  the success strings), `config-docs/CREATOR5_LIVE_MCU_FLASH.md` and
  `config-docs/CREATOR5_MCU_WAKE.md` (the boot stage, the `A` release, the link settings).
- Kalico (GPL-3.0) at d949eb53: `klippy/extras/c5_mcu_flash.py` (listed only; it puts the boards
  in their boot stage and does not touch the upload).
- General knowledge of CRC-16/XMODEM (poly 0x1021, init 0).

The first version followed Q4 (XMODEM-1K). It was replaced as described below.

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.

## Amendment A1 (2026-12-04)

- I reimplemented CR4 from `cleanroom/CR4-iap.md` amendment A1 at OCFS commit 99d9404: the link,
  the session, the frame layout, the image rules and the vectors (frames and exchanges A-E,
  in `host-tests/`). The XMODEM-1K version (from Q4) is gone. I read nothing else for it.
