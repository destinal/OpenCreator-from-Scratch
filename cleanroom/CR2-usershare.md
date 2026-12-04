# CR2: `/usr/prog` (usershare) as OpenCreator expects it

usershare is the 1 GiB ext4 partition mounted on `/usr/prog` by the root file system (S09,
`mount_mmc_ext4.sh usershare /usr/prog/`, mounted with `-o sync`). On FlashForge's firmware it
holds FlashForge's programs; OpenCreator uses some of them and installs some of its own there.
In OCFS it is made at first boot (the mount script formats an empty partition by itself) and
filled with OCFS's own files. This lists every path OpenCreator, its installer, its updater or
Kalico touch, and what OCFS puts there.

Sources for "who uses it": opencreator-fs (MIT) at the commit in `sources.lock`;
touchscreen-installer `payload-template/` (LGPL-3.0); Kalico (GPL-3.0).

| Path | Used by | OCFS content |
|---|---|---|
| `app_startup.sh` | rootfs S99; OpenCreator reads `MACHINE=` | CR1 |
| `etc/` | CR1 copies the rootfs `/etc` here at first boot and binds it on `/etc`; OpenCreator writes `/etc/profile.d/opencreator.sh`, the installer enables root login and SFTP under `/etc` | made by CR1 from OCFS's own rootfs `/etc` |
| `module/driver.sh` | rootfs S11 runs it if present; OpenCreator's early hook | OpenCreator's `firmware/driver.sh`, put there by first boot as OpenCreator's installer/updater does |
| `modules/soc_mcu.ko`, `modules/8821cu.ko`, `modules/gt9xx_touch.ko` | CR1 and driver.sh `insmod` them with the parameters in CR1 | built from source for OCFS's kernel (CR6; an open RTL8821CU driver with a `power_on=<pin>` parameter; the SDK's gt9xx driver) |
| `PROGRAM/software/firmwareExe` | CR1 and driver.sh start it; must not be an ELF (driver.sh refuses an ELF) and must contain the text `opencreator.boot` | OpenCreator's `firmware/firmwareExe` script |
| `PROGRAM/control/<version>/{IAPCommand,ISPCommand}` | `oc-mcu-flash`, the updater's staged power-on flash, `flash-mcu-firmware.sh` (installer); version folder names are numbers sorted as versions | CR4 and CR5 in a folder whose name starts with a digit (the callers glob `[0-9]*`): OCFS uses `0.0.1` |
| `PROGRAM/control/<version>/Update`, `run.sh` | CR1 step 6 | absent unless staged |
| `PROGRAM/kernel/<version>/` | OpenCreator's `kernel-package.sh` falls back to the newest name here when the kernel banner is unknown (only for the legacy-NaN patch, which OCFS's kernel does not need: it has `/proc/config.gz`) | absent |
| `PROGRAM/runFirmwareExe.sh` | OpenCreator reads `MACHINE=` from it as a second place | absent |
| `wifi/wpa_supplicant.conf` | OpenCreator's firmwareExe joins the networks saved in it (`network=` blocks) with `wpa_supplicant -Dnl80211 -iwlan0`; GrumpyScreen's Wi-Fi page writes it | created at first boot: `ctrl_interface=/var/run/wpa_supplicant`, `update_config=1`, no networks |
| `logo.jpeg` | rootfs S10 shows it at power-on (else `/etc/logo.jpeg`); OpenCreator's boot logo frames are drawn to match its position | OCFS's own picture, 480x800 portrait JPEG |
| `moonraker/moonraker` (a git checkout), `moonraker/moonraker-env` (a venv on python-hf) | `20-msmr.sh`, `25-fluidd-macros.sh`, `moonraker-repo.sh`, the plugin manager | installed at first boot as OpenCreator's `install-moonraker.sh` does |
| `nginx/sbin/nginx`, `nginx/conf/nginx.conf`, `nginx/conf/mime.types`, `nginx/{logs,client_body_temp,proxy_temp,fastcgi_temp,uwsgi_temp,scgi_temp}` | `20-msmr.sh` runs `nginx -p /usr/prog/nginx -c /usr/prog/nginx/conf/nginx.conf`; OpenCreator's sites are in `/usr/data/nginx/sites-enabled/*`, its extras in `/usr/data/nginx/conf.d/*` | nginx built from source; an `nginx.conf` of OCFS's own that includes `/usr/data/nginx/conf.d/*.conf` and `/usr/data/nginx/sites-enabled/*`, `mime.types` from nginx's source |
| `mjpg-streamer/` | `30-camera.sh` changes into it and runs `mjpg_streamer` with `input_uvc.so`/`output_http.so` from it when camera.conf chooses mjpg_streamer; `LD_LIBRARY_PATH` includes it | mjpg-streamer built from source, or empty with camera.conf set to ustreamer (decision in docs/plan.md) |
| `Python-3.8.2/` with `openssl-1.0.2d/lib`, `libffi-3.4.4/lib` | `09-emmc-clock.sh` runs `emmc_clock.py` with it; `oc-plugin`, `oc-tunneled`, `tunneled.sh` prefer it | not shipped; a compatibility link or wrapper to python-hf (decision in docs/plan.md: an OpenCreator change is cleaner) |
| `ffmpeg-402/`, `x264/` | the timelapse installer uses them if present, else installs Entware's ffmpeg | not shipped (Entware's ffmpeg is used, as OpenCreator does without them) |
| `c5-tunnel-socat/` | tunneled mode only | not shipped |

Owner and modes: FlashForge's files there belong to uid 1000; OpenCreator's installer does not
depend on that. OCFS makes everything root-owned, scripts 0755, data 0644.

## Test vectors

| # | Check | Expected |
|---|---|---|
| 1 | `head -c 4 /usr/prog/PROGRAM/software/firmwareExe \| tail -c 3` | not `ELF` |
| 2 | `grep -q opencreator.boot /usr/prog/PROGRAM/software/firmwareExe` | true |
| 3 | `ls -d /usr/prog/PROGRAM/control/[0-9]* \| sort -V \| tail -n 1` | a folder holding executable `IAPCommand` and `ISPCommand` |
| 4 | `insmod` of each of the three modules with CR1's parameters on OCFS's kernel | succeeds (or "File exists") |
| 5 | after first boot | `/etc` is a bind mount of `/usr/prog/etc` |
