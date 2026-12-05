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
