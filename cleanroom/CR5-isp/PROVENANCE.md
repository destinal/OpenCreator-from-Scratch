# Provenance: CR5 ISPCommand

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR5-isp.md` at OCFS commit af2ab17, and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (Q5).

## Other material read

- ST application note AN3155, "USART protocol used in the STM32 bootloader" (public). I used it
  from my knowledge of the published document: sync 0x7F, ACK 0x79 / NACK 0x1F, the commands
  Get, Get Version, Get ID, Erase, Extended Erase, Write Memory, Read Memory and Go, and their
  framing and checksums.
- OpenCreator (MIT), opencreator-fs at 9e4954a3: `mcu-flash/oc-mcu-flash` and
  `config-docs/CREATOR5_LIVE_MCU_FLASH.md` (the command line, BOOT0 on GPIO 50, reset on
  GPIO 49, the success string).
- The Linux sysfs GPIO interface (kernel documentation).

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.

## Amendment A1 and the owner's decision (2026-12-04)

- `cleanroom/CR5-isp.md` amendment A1 at OCFS commit cde5ed0 (the original's steps and
  timing as the dirty room states them, vectors 5-11, the differential results), with
  `cleanroom/README.md`, `cleanroom/QUESTIONS.md`, `docs/test-plan.md` and `rootfs/README.md`
  (the tests' read-only `devmem`) at the same commit. I read nothing else for it.
- **The owner's decision, 2026-12-04, relayed by main** (`QUESTIONS.md` Q7): match the
  original's pins. After a failed flash BOOT0 is left low and the chip is reset, so it
  restarts what its flash holds; the entry steps are held 500 ms each. Where the main text
  of the specification says otherwise (BOOT0 high after a failure, about 100 ms), A1 as
  decided wins.
- What changed: into the bootloader with BOOT0 high, 500 ms, reset low, 500 ms, reset high,
  500 ms, at the start of each attempt, with 1 s between attempts (A1's figure); out of it
  after a success and after a failure with BOOT0 low, 500 ms, reset low, 500 ms, reset
  high, 500 ms; then GPIO 49 and 50 are unexported (vector 11). Kept from the specification
  where it is deliberately safer than the original: a bad HEX file is refused, a silent
  chip is given up on within 30 s (about 15 s now), no success string unless the read-back
  passed (`QUESTIONS.md` Q9 asks whether the decision meant these too).
- Port B's register offsets in `tests/run.sh` are from Ingenic's public X2600 SDK v5.0
  kernel (the pinctrl driver's header) and CR6's test.
- Tests: vectors 5-11 in `host-tests/` (the stand-in bootloader is from AN3155; the fake
  GPIO class is mine); vector 11 also in `tests/run.sh`.
