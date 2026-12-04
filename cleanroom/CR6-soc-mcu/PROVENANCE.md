# Provenance: CR6 soc_mcu.ko

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR6-soc-mcu.md` at OCFS commit af2ab17, and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (none).

## Other material read

- The OCFS kernel tree (Ingenic X2600 SDK v5.0, Linux 5.10.186, GPL-2.0), used only to build
  the module against (`build.sh` kernel output). The module is a minimal module of my own.
