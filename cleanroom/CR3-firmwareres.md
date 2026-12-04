# CR3: default calibration files in `/usr/data/firmwareRes/config/`

On a FlashForge printer the factory writes three JSON files of per-printer measurements under
`/usr/data/firmwareRes/config/`. Kalico's `creator5_toolchanger` (OpenCreator's Klipper) reads
and writes them; OpenCreator's macros import them. OCFS cannot ship a printer's own data, so
first boot writes **defaults** when a file is missing, and the printer's calibration
(`C5_TOOL_OFFSET_CALIBRATE` and OpenCreator's offset macros) replaces them. A file that exists
(a printer re-flashed with OCFS keeping its userdata) is never overwritten.

Everything here comes from open sources: the key names from Kalico's
`klippy/extras/creator5_toolchanger.py` (GPL-3.0; the reader and writer), the values from
OpenCreator's `fs/usr/data/config/printer.creator5.cfg` (MIT; "factory initial calibration
measurements" and the station defaults). Nothing is taken from a printer.

## Files and keys

All numbers are JSON numbers (floats), millimetres unless said. Files are UTF-8 JSON objects,
mode 0644, owner root.

### `extruder.json`

| Key | Meaning (as Kalico uses it) | Default (OpenCreator's config) |
|---|---|---|
| `t0_offset_x`, `t0_offset_y`, `t0_offset_z` ... `t3_offset_*` | each head's measured position at the levelBoard target | `t<n>_measure_x/y/z`: t0 15.800/215.280/1.460, t1 15.820/215.280/1.467, t2 15.550/216.085/1.406, t3 15.864/215.340/1.437 |
| `x_check_pos`, `y_check_pos`, `x_check_pos1`..`3`, `y_check_pos1`..`3` | each dock's position (suffix none = head 0) | `t<n>_dock_x/y`: 298.219/56.472, 298.605/107.100, 298.200/156.920, 298.238/207.140 |
| `x_station_pos`, `y_station_pos`, `z_station_pos` | the bare carriage's measurement of the target | `station_x/y/z`: 28.815, 215.097, -1.078 |

### `zoffset.json`

| Key | Meaning | Default |
|---|---|---|
| `z_offset_t1` .. `z_offset_t4` | each head's Z adjustment (head 0 = t1); Kalico adds baby-stepping to it | 0.0 |

### `test.json`

| Key | Meaning | Default |
|---|---|---|
| `cylinder_x`, `cylinder_y` | the levelBoard target's centre, where the plate check and the offset calibration start | the station position: 28.815, 215.097 |
| `tempOffset` | the nozzle Z temperature coefficient Kalico's automatic nozzle Z calibration uses | 0.0 (no correction) |

FlashForge's own `test.json` has further keys used only by its screen program; Kalico reads
none of them, so OCFS writes none.

## Behaviour of the first-boot step

1. `mkdir -p /usr/data/firmwareRes/config`.
2. For each of the three files: if it is missing or empty, write the default object above
   (write to a temporary file in the same folder, `fsync`, rename).
3. Never touch an existing non-empty file, even an invalid one (log a warning instead).

## Test vectors

| # | Before | After |
|---|---|---|
| 1 | folder absent | three files with exactly the keys above and the default values |
| 2 | `zoffset.json` present with `z_offset_t1: 0.12` | unchanged; the other two written |
| 3 | `test.json` present but empty (0 bytes) | rewritten with defaults |
| 4 | Kalico started with OpenCreator's config | `creator5_toolchanger` loads without "Missing factory test config" or a JSON error |
