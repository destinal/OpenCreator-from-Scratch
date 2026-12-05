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
| The model question is on the touchscreen | `ocfs first boot: the printer's model is not known: it is asked on the touchscreen` |
| The model was chosen | `ocfs first boot: model Creator5 chosen on the touchscreen` or `ocfs first boot: model Creator5Pro chosen on the touchscreen` |
| The install from the seed starts | `ocfs first boot: installing OpenCreator from the seed (a few minutes; no network needed)` |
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

The model question: an 800 by 480 landscape picture; a touch in the left half chooses the
Creator 5, in the right half the Creator 5 Pro; touches in the top 140 rows (the title) are
ignored; a second touch anywhere within the time shown confirms, otherwise the question
comes back. The program takes the touch device's coordinates scaled to that picture.
