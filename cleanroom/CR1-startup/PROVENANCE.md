# Provenance: CR1 start-up script and model prompt

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR1-startup.md` at OCFS commit af2ab17, and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (Q1, Q6 open).

## Other material read

- OpenCreator (MIT), `FlashForge-C5-Modding-Group/opencreator-fs` at 9e4954a3:
  `fs/usr/data/opencreator/firmware/driver.sh`, `firmware/firmwareExe` and `firmware/bootlogo.sh`
  (the interface: the module parameters, the library list, the `/etc` wait and the boot
  lock); `startup/opencreator_updater.py` (`detect_machine`, `BOOT_FLASH_SH`);
  `tools/gen-bootlogo.py` (the frames are drawn at 800x480 and stored a quarter turn
  counter-clockwise); `fs/usr/data/config/grumpyscreen.cfg` (`display_rotate`).
- `docs/plan.md` in OCFS (the owner's decision on Q1).
- General Linux documentation: the frame buffer (`linux/fb.h`) and evdev (`linux/input.h`).
- The 5x7 bitmap font in `ask-model/ocfs-ask-model.c` was drawn by me.

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.
