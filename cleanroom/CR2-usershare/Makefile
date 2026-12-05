# SPDX-License-Identifier: MIT
# CR2: the first-boot step that fills /usr/prog. Nothing to compile; build.sh's rootfs stage
# installs the script into the seed. First boot runs: sh $(OCFS_SEED)/usershare-setup.sh $(OCFS_SEED)
DESTDIR ?=
OCFS_SEED ?= /usr/share/ocfs/seed

all:

install:
	install -d $(DESTDIR)$(OCFS_SEED)
	install -m 0755 usershare-setup.sh $(DESTDIR)$(OCFS_SEED)/usershare-setup.sh

test:
	python3 -m unittest discover -s host-tests

clean:

.PHONY: all install test clean
