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

## Amendment A1: `ocfs-ask-model` (2026-12-05)

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-05.
Nothing from FlashForge was read for this work either: A1 is a design of OCFS's own, and
FlashForge's printer asks no such question.

- Read: `cleanroom/CR1-startup.md` at OCFS commit 9e75464 (amendment A1), and
  `cleanroom/README.md` and `cleanroom/QUESTIONS.md` at the same commit; my own earlier
  `ask-model/ocfs-ask-model.c`, host tests, `tests/run.sh` and `Makefile`; to see how the
  part is built, the lines of OCFS's top `README.md` and `build.sh` that name `cleanroom/`.
- General Linux documentation: the input event interface (`linux/input.h`: `struct
  input_event`, `EV_KEY`/`BTN_TOUCH`, `EV_ABS`/`ABS_MT_TRACKING_ID`, `EVIOCGBIT`) and the
  frame buffer (`linux/fb.h`), as before.
- Not read: the sources A1 cites for its reasons (opencreator-fs's `driver.sh` beyond what
  I had read on 2026-12-04, GrumpyScreen, scribbler's touch emulation). A1's rules did not
  need them, and the implementation reads no touch position at all.
- Written: `ask-model/ocfs-ask-model.c` changed to A1 (the pictures' wording and layout,
  the colours and the 5x7 font are mine); `host-tests/test_cr1_ask_model.py` (vectors
  M1-M17, side by side in real time) replaces the old prompt tests in `test_cr1.py`;
  `tests/run.sh`'s `model-prompt` follows A1 (taps paced by the program's stderr lines).
- Questions: Q15 in `cleanroom/QUESTIONS.md` (three cases A1 does not state, with what the
  implementation does meanwhile).

## Amendment A2: no model question (2026-12-12)

Written by the OCFS agent that made the two-package change (an AI model working for the
project), as OCFS's own logic: the owner asked for one package per model and no prompt.
Nothing from FlashForge was read.

- Read: `cleanroom/CR1-startup.md` (to A1), `QUESTIONS.md` Q1, this part's
  `install-app-startup.sh`, `host-tests/test_cr1.py` and `tests/run.sh`, CR2's
  `usershare-setup.sh` (the caller).
- Written: amendment A2 in `CR1-startup.md`; `install-app-startup.sh` to A2 (the file first,
  then an existing `MACHINE=`, no question); the installer's host tests (A2-1 to A2-6) and
  `tests/run.sh`'s `model-*` vectors; the `Makefile` installs the two scripts only.
- Removed: `ask-model/ocfs-ask-model.c` and `host-tests/test_cr1_ask_model.py` (in the
  repository's history up to the commit before A2).
