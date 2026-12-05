# Clean-room questions

Questions the clean-room implementer asked while working from the specifications, and the
answers. Main relays them to the dirty room. An answer here amends the specification it names.

## Answered (2026-12-04, by main)

**Q1 (CR1): the model prompt.** The specification does not describe the touchscreen prompt.
- (a) No touch at all (an emulator without touch, a broken screen): wait with no timeout.
  Before asking, check the override file `/usr/data/ocfs-machine` (one word, `Creator5` or
  `Creator5Pro`).
- (b) After the user answers, write the answer to `/usr/data/ocfs-machine`. A reflash keeps
  userdata (Q12), so the printer keeps its model.
- Order: the `MACHINE=` line of an existing `/usr/prog/app_startup.sh`, then
  `/usr/data/ocfs-machine`, then the prompt (which also writes the file).
- scribbler writes `MACHINE=` into `app_startup.sh` itself, so an emulated printer does not
  reach the prompt unless main starts one without it.

**Q2 (CR8): `cmd_pwm enable_channels` / `disable_channels`.** Kalico's `creator5_beeper.py`
(d949eb53) calls `cmd_pwm enable_channels <pin>` and `cmd_pwm disable_channels <pin>`, which
CR8 does not list. Confirmed: they turn the output on and off, and the channel stays claimed.
The tick clock is 384 MHz / prescale, worked out from Kalico's own figures (64 MHz at prescale
6, 8 MHz at prescale 48). It is UNVERIFIED: main will check the pitch on scribbler's emulated
X2600 PWM. *Verified by CR8 amendment A1 (commit 99d9404). A1 also specifies `config`'s
`freq` as the output frequency, `set_level` switching the output on, and `config` failing
only while the output is on. The implementation follows A1.*

**Q3 (CR8): libjpeg.** `cmd_jpeg_display` needs libjpeg (turbo or 9). The r6.0.0 toolchain's
sysroot has none. The rootfs stage adds libjpeg-turbo to Buildroot and builds
`cleanroom/CR8-cmd-tools/` with its Makefile. The clean room does not hook into Buildroot.

**Q4 (CR4): frame layout.** Implement XMODEM-1K: `STX`, block number, its complement, 1024
bytes, CRC-16/XMODEM big-endian. The payload is the raw image from the HEX file's lowest
address, with the last frame padded with 0xFF. `ACK`/`NAK` with 10 retries; `CAN` aborts. It
stays UNVERIFIED until the dirty room's recorded vectors arrive.

**Q5 (CR5): erase.** A mass erase (`0x44` with `0xFFFF`, or `0x43` with `0xFF`) is fine: OCFS
always writes whole images.

**Q6 (CR1 step 6): the `Update` flag after `run.sh`.** Answer (main, 2026-12-04): leave it
to `run.sh`, as implemented, unless a spec amendment says otherwise.

Original question: CR1 says to run `run.sh`, sync and
reboot. It does not say who removes `Update`. If `run.sh` leaves it in place, every boot
flashes and reboots again. The implementation follows the specification: it does not remove
the flag, and leaves that to `run.sh`. Should `app_startup.sh` rename `Update` before
rebooting?
