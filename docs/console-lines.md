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
| The model question starts | `ocfs first boot: the printer's model is not known: it is asked on the touchscreen` |
| A model is offered on the screen (the question program's own line, no other prefix) | `ocfs-ask-model: offering Creator5Pro` or `ocfs-ask-model: offering Creator5` |
| A touch chose the model on offer; the confirmation page is shown | `ocfs-ask-model: confirm Creator5Pro` or `ocfs-ask-model: confirm Creator5` |
| A second touch confirmed | `ocfs-ask-model: chosen Creator5Pro` or `ocfs-ask-model: chosen Creator5` |
| The question program has no touch device yet | `ocfs-ask-model: no touch device yet; waiting` |
| The model is kept | `ocfs first boot: model Creator5 chosen on the touchscreen` or `ocfs first boot: model Creator5Pro chosen on the touchscreen` |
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
| Klipper reached the four chips | `ocfs chips: Klipper connected to the four chips (its state: <state>); all report <8 hex>` (wait for the part up to `(its state: ready)`) |
| The network steps are done | `ocfs network steps: done: Moonraker, the web interface, the timelapse and Entware are installed` |
| The network steps did not finish (tried again at the next boot) | `ocfs network steps: not finished: tried again at the next boot` |

`<chip>` is one of `eboard`, `eheaterboard`, `levelboard`, `mcu`, in that order.

Order on an empty printer: usershare set up, the chips flashed, the model question, the install,
first boot done, Klipper connected, and, once the printer has a network, the network steps. On
a printer whose usershare names the model there is no question. A chip that is already on
OCFS's Kalico is not flashed and has no line; "all chips are on" is then not printed either:
wait for "Klipper connected".

The model question needs no coordinates (clean room CR1, amendment A1). The two models are
offered in turn, the Creator 5 Pro first, 8 seconds each, without end. A touch anywhere
(press and release) while a model is on offer chooses it and shows the confirmation page; a
second touch within 10 seconds confirms, no touch returns to the offers, starting again
with the Pro. A recipe waits for the `offering` line of the model it wants, taps anywhere,
waits for `confirm` with that model, taps again, and checks the `chosen on the touchscreen`
line.

**Changed on 2026-12-05 (breaking):** the package no longer carries OpenCreator's files and
Kalico (docs/plan.md Q55). The line `installing OpenCreator from the seed` is gone; a first
boot on a printer without OpenCreator now has two starts with the fetch between them, as
the table says, and needs a network before the install (docs/first-network.md).
