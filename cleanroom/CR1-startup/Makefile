# SPDX-License-Identifier: MIT
# CR1: the start-up script's template and its installer (shell scripts: nothing to build).
# Installed by build.sh's rootfs stage (Buildroot package ocfs-cleanroom) with the install
# variables below.
# First boot runs: sh $(OCFS_SEED)/install-app-startup.sh $(OCFS_SEED)/app_startup.sh.in
DESTDIR ?=
OCFS_SEED ?= /usr/share/ocfs/seed

all:

install:
	install -d $(DESTDIR)$(OCFS_SEED)
	install -m 0644 app_startup.sh.in $(DESTDIR)$(OCFS_SEED)/app_startup.sh.in
	install -m 0755 install-app-startup.sh $(DESTDIR)$(OCFS_SEED)/install-app-startup.sh

test:
	python3 -m unittest discover -s host-tests

clean:

.PHONY: all install test clean
