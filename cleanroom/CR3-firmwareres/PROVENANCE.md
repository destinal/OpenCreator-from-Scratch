# Provenance: CR3 default calibration files

Implementer: the OCFS clean-room agent (an AI model working for the project), 2026-12-04.

I never saw FlashForge's original of this part: no FlashForge binary, script, firmware, OTA
package, printer image or dump, and none of the dirty room's notes. I did not run any
FlashForge program. I worked only from the material below.

## Specification

- `cleanroom/CR3-firmwareres.md` at OCFS commit af2ab17, and `cleanroom/README.md` at f4033db.
- Answers to my questions, recorded in `cleanroom/QUESTIONS.md` (none).

## Other material read

- Kalico (GPL-3.0), `FlashForge-C5-Modding-Group/kalico` at d949eb53,
  `klippy/extras/creator5_toolchanger.py`. I read how it reads and writes the three files
  (key names, the JSON parser it uses, `indent=3, sort_keys=True` when it writes) and the
  `station_z` default (-1.078). No Kalico code was copied.
- OpenCreator (MIT), opencreator-fs at 9e4954a3, `fs/usr/data/config/printer.creator5.cfg`:
  the `t<n>_measure_*`, `t<n>_dock_*` and `station_*` values.

## Tests

- `host-tests/`: the specification's vectors run on the build host, with simulators, sandboxes
  and fakes that I wrote from the specification and public documents.
- `tests/run.sh`: the same behaviour checked on the target (BusyBox ash, the OCFS test
  contract main relayed from the rootfs job). The dirty room compares the results with the
  originals; I get only pass or fail.
- `tests/CR3-print/` at the top of the repository (destructive): calibration and a two-tool print.
