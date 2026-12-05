# SPDX-License-Identifier: MIT
# CR3: default calibration files. Nothing to compile; build.sh's rootfs stage installs the
# script into the seed. The defaults are not installed as files under the userdata seed on
# purpose: an existing printer's own files must never be replaced, which a plain copy cannot
# promise. First boot runs: sh $(OCFS_SEED)/firmwareres-defaults.sh
DESTDIR ?=
OCFS_SEED ?= /usr/share/ocfs/seed

all:

install:
	install -d $(DESTDIR)$(OCFS_SEED)
	install -m 0755 firmwareres-defaults.sh $(DESTDIR)$(OCFS_SEED)/firmwareres-defaults.sh

test:
	python3 -m unittest discover -s host-tests

clean:

.PHONY: all install test clean
