# The first network: how a printer without OpenCreator gets it

The OCFS package does not carry OpenCreator's file tree or its Kalico (docs/plan.md Q55).
A printer that has none on its user data (an erased printer, or one that ran FlashForge's
firmware until now) fetches both from their own repositories at first boot, at the commits
the OCFS version was built and tested with. For that it needs the internet once. A printer
that already has OpenCreator installed keeps it and needs nothing of this.

**Not yet tested on a physical printer.** Seen in the scribbler emulator: the wired way.

## What the printer does

After the chips are flashed and the model is chosen, the console says

    ocfs first boot: OpenCreator is fetched once the printer has a network (a USB Ethernet adapter, or a USB stick with the file ocfs-wifi.txt); then the printer restarts and installs it

and the screen shows the same in words. The printer then waits, for as long as it takes;
switching it off and on again is harmless. When it has a network it fetches (the screen
says so; a few minutes), restarts by itself, installs (a few minutes, no network needed),
and goes on as described in docs/console-lines.md.

## Way 1: a USB Ethernet adapter

Plug a USB Ethernet adapter into the printer's USB socket and a cable from it to your
router. The printer asks for an address by DHCP. The kernel has the drivers for the common
adapters built in (ASIX AX88xxx, Realtek RTL8152/8153, CDC Ethernet, CDC NCM).

## Way 2: a file on a USB stick, for Wi-Fi

On a FAT32 USB stick, make a plain text file named `ocfs-wifi.txt` in the stick's top
folder with two lines:

    ssid=the name of your Wi-Fi network
    password=its password

- The name and the password are taken as written after the `=`, to the end of the line.
  Capital and small letters matter.
- A network without a password: leave the `password=` line out.
- WPA/WPA2 with a password of 8 to 63 characters. The name may not hold a `"` or a `\`.

Plug the stick into the printer. The printer reads the file, writes the network into its
Wi-Fi configuration (`/usr/prog/wifi/wpa_supplicant.conf`, where OpenCreator keeps the
saved networks; readable by root only; the password is stored there as it is, as the
screen's Wi-Fi page stores one)
and joins. Networks the printer had saved before stay.

**The password is not shown anywhere**: not on the console, not in a log. The console says
only `ocfs fetch: Wi-Fi: the network named in ocfs-wifi.txt is saved`.

**Afterwards wipe the stick, or delete the file from it: it holds your password in plain
text.** The printer does not change the stick.

OCFS never writes a Wi-Fi name, password or key into an image when it is built.

## What is checked

Each repository is fetched as one commit, asked for by the commit's own id (the ids are in
the package, from `sources.lock`). git checks what arrives against that id; the fetch step
compares the id again and runs `git fsck`. Anything else is removed and said:

    ocfs fetch: REFUSED: <name>: asked for commit <id>, got '<id>': removed

A fetch that fails (no route, GitHub not answering) is tried again every two minutes, and
the screen says that it failed. The log is `/usr/data/ocfs/fetch.log`.

## After the install

OpenCreator joins the saved Wi-Fi networks itself from then on, and its screen has a Wi-Fi
page. One thing to know (upstream proposal 15): OpenCreator starts the Wi-Fi service only
when a network is already saved. A printer that got its first network over a cable has
none saved, so its Wi-Fi page may find nothing; the stick file is then also the way to give
such a printer its first Wi-Fi network. (To do: OCFS reads the file at later boots too.)
