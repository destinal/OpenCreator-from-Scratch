# Console lines: OCFS's first boot as a machine can follow it

OCFS writes these lines to the kernel console (the serial console; in scribbler the printer's
console log). They are a **stable interface**: scribbler's recipes and OCFS's own tests wait
for them. A change to one of them is a breaking change and is listed in the release notes.
Each line starts at the beginning of a console line with the prefix shown. `<...>` is variable.

| Event | Line |
|---|---|
| First boot starts on a printer OCFS has not set up | `ocfs first boot: OCFS <version>: setting up usershare (was: <state>)` |
| A chip flash is due at this power-on | `ocfs chips: to flash at this power-on (Kalico <8 hex>): <file> ...` |
| One chip's flash starts | `ocfs chips: <chip>: flashing <file> (try <n> of 3)` |
| One chip flashed | `ocfs chips: <chip>: flashed` |
| All four chips hold OCFS's Kalico | `ocfs chips: all chips are on OCFS's Kalico <8 hex>` |
| Some chips could not be flashed (tried again at every power-on) | `ocfs chips: NOT flashed: <chip> ...` followed by what to do |
| The printer's model is set from the package (the model the package was built for; "it was" when the printer had the other one) | `ocfs first boot: model Creator5, from the package` or `ocfs first boot: model Creator5Pro, from the package (it was Creator5)` |
| The package is for the other model than FlashForge's firmware on the printer named: nothing is set up, at every start until the right package is written | `ocfs first boot: WRONG PACKAGE: this package is for the <model name>, but this printer's FlashForge firmware says it is a <model name>`, then `ocfs first boot: nothing was set up: write OCFS-<creator5 or creator5pro>-<version>.ingenic onto this printer instead` and `ocfs first boot: not set up: the package is for the other model` |
| The other model's package of the same version was written over this one: first boot runs again | `ocfs first boot: this package is for the model <model>: the printer is set up again for it` |
| OpenCreator is not on the printer and not fetched yet: first boot stops here and the fetch runs in the background | `ocfs first boot: OpenCreator is fetched once the printer has a network (a USB Ethernet adapter, or a USB stick with the file ocfs-wifi.txt); then the printer restarts and installs it`, then `ocfs first boot: waiting for the fetch: it goes on at the next start` |
| The fetch step is started (at every start until both are fetched) | `ocfs: this printer has no OpenCreator yet: the fetch is started in the background` |
| The fetch waits for a network (the screen says so too) | `ocfs fetch: waiting for a network: plug in a USB Ethernet adapter, or a USB stick with the file ocfs-wifi.txt (the screen says so too)` |
| The fetch has a network | `ocfs fetch: the network is up` (only after a wait) |
| One repository is fetched | `ocfs fetch: fetching <name> at <8 hex> from <url>` (`<name>`: `opencreator-fs`, `kalico`) |
| What arrived is not the pinned commit | `ocfs fetch: REFUSED: <name>: ...` |
| The fetch failed (tried again in two minutes) | `ocfs fetch: not finished (try <n>): tried again in two minutes` |
| Both are fetched; the printer restarts by itself | `ocfs fetch: done: OpenCreator's files and Kalico are on the printer at the pinned commits; the printer restarts and installs them` |
| The second start begins (after the fetch's restart) | `ocfs first boot: OCFS <version>: setting up usershare (was: not set up by OCFS)` again, then `ocfs first boot: usershare was cleared by OCFS at an earlier start: nothing to move aside` |
| A saved Wi-Fi network from the stick file (never the name or the password) | `ocfs fetch: Wi-Fi: a USB stick with ocfs-wifi.txt`, then `ocfs fetch: Wi-Fi: the network named in ocfs-wifi.txt is saved (the password is not shown). Wipe the stick or delete the file: it holds your password` |
| The install starts (in the boot after the fetch) | `ocfs first boot: installing OpenCreator from the fetched commits (a few minutes; no network needed)` |
| The install is done | `ocfs install: done; Moonraker, the web interface and Entware follow once the printer has a network` |
| First boot is done | `ocfs first boot: done` |
| First boot did not finish (it runs again at the next boot) | `ocfs first boot: not finished (failed:<steps>): it runs again at the next boot` |
| Klipper reached the four chips, at a power-on that flashed them (once OpenCreator is installed) | `ocfs chips: Klipper connected to the four chips (its state: <state>); all report <8 hex>` (wait for the part up to `(its state: ready)`). Not printed on an empty printer today: there the chips are flashed at the first power-on, before OpenCreator is fetched; wait for Klipper's own state instead |
| The network steps are done | `ocfs network steps: done: Moonraker, the web interface, the timelapse and Entware are installed` |
| The network steps did not finish (tried again at the next boot) | `ocfs network steps: not finished: tried again at the next boot` |

`<chip>` is one of `eboard`, `eheaterboard`, `levelboard`, `mcu`, in that order.

Order on an empty printer: the model, usershare set up, the chips flashed, the fetch, the
install, first boot done, and, once the printer has a network, the network steps; then
Klipper's own state (Moonraker or Klipper's socket) says when it is ready. A chip that is already on
OCFS's Kalico is not flashed and has no line; "all chips are on" is then not printed either:
wait for "Klipper connected".

**Changed on 2026-12-12 (breaking):** there is one package per model and no model
question (clean room CR1, amendment A2). The lines `the printer's model is not known: it is
asked on the touchscreen`, `ocfs-ask-model: ...` and `model ... chosen on the touchscreen` are
gone; the line `model <model>, from the package` comes in their place, before usershare is
set up. A recipe for a model uses that model's package and taps nothing.

**Changed on 2026-12-05 (breaking):** the package no longer carries OpenCreator's files and
Kalico (docs/plan.md Q55). The line `installing OpenCreator from the seed` is gone; a first
boot on a printer without OpenCreator now has two starts with the fetch between them, as
the table says, and needs a network before the install (docs/first-network.md).
