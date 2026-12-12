#!/bin/sh
# SPDX-License-Identifier: MIT
# The pictures first boot shows while a printer without OpenCreator waits for its first
# network and fetches (firstboot/steps/fetch.sh). Drawn with ImageMagick in DejaVu Sans;
# the results are kept in the repository so that a build needs neither. The panel's frame
# buffer is 480x800, seen turned: the pictures are drawn 800x480 and turned a quarter.
#   sh firstboot/pictures/make-pictures.sh
set -eu
cd "$(dirname "$0")"
FONT=${FONT:-DejaVu-Sans}
draw() {  # OUT TITLE TEXT
    magick -size 800x480 xc:'#101418' -font "$FONT" -fill '#ffffff' \
        -pointsize 34 -annotate +40+70 "$2" \
        -fill '#c8d0d8' -pointsize 24 -interline-spacing 10 -annotate +40+130 "$3" \
        -rotate -90 -strip -interlace none -sampling-factor 2x2 -quality 88 "$1"
}
draw wait-network.jpeg "OpenCreator from Scratch: no network yet" \
"This printer has no OpenCreator yet. To fetch it, the printer
needs the internet once. Either
  -  plug in a USB Ethernet adapter, or
  -  plug in a USB stick with a file named  ocfs-wifi.txt
     holding two lines:
         ssid=the name of your Wi-Fi network
         password=its password

Nothing else is needed: the printer goes on by itself."
draw fetching.jpeg "OpenCreator from Scratch: fetching" \
"The printer has a network and is fetching OpenCreator
and Kalico from their repositories.

This takes a few minutes. The printer then restarts by
itself and installs them (a few minutes more).

Please leave it switched on."
draw fetch-failed.jpeg "OpenCreator from Scratch: the fetch failed" \
"The printer has a network, but fetching OpenCreator
did not work. It is tried again every few minutes.

The reason is on the printer's serial console and in
/usr/data/ocfs/fetch.log"
# a package for the other model than the printer's FlashForge firmware named
# (firstboot/steps/model.sh): one picture for each model the printer can be
draw wrong-package-creator5.jpeg "OpenCreator from Scratch: wrong model" \
"This package is for the Creator 5 Pro, but this printer's
FlashForge firmware says it is a Creator 5.

Nothing was set up. Write the Creator 5 package onto it:
    OCFS-creator5-<version>.ingenic

The printer starts this way until the right package is written."
draw wrong-package-creator5pro.jpeg "OpenCreator from Scratch: wrong model" \
"This package is for the Creator 5, but this printer's
FlashForge firmware says it is a Creator 5 Pro.

Nothing was set up. Write the Creator 5 Pro package onto it:
    OCFS-creator5pro-<version>.ingenic

The printer starts this way until the right package is written."
