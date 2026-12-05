# Provenance: CR2 /usr/prog layout

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR2-usershare.md` at OCFS commit af2ab17, and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (none).

## Other material read

- OpenCreator (MIT), opencreator-fs at 9e4954a3: `firmware/driver.sh`, `firmware/firmwareExe`,
  `mcu-flash/oc-mcu-flash` (how the callers find the control folder and the flashers).
- The rootfs agent's build interface, relayed by main: the seed layout under
  `/usr/share/ocfs/seed` and the install variables.

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.
