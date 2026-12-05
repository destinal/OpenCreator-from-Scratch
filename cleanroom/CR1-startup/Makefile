# SPDX-License-Identifier: MIT
# CR1: the start-up script's template and installer, and the model prompt ocfs-ask-model.
# Built by build.sh's rootfs stage (Buildroot package ocfs-cleanroom), which passes
# CC/CFLAGS/LDFLAGS and the install variables below; a plain `make` builds for the host.
# First boot runs: sh $(OCFS_SEED)/install-app-startup.sh $(OCFS_SEED)/app_startup.sh.in
CC ?= cc
CFLAGS ?= -O2
DESTDIR ?=
PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
OCFS_SEED ?= /usr/share/ocfs/seed
OCFS_CFLAGS = -Wall -Wextra

all: ocfs-ask-model

ocfs-ask-model: ask-model/ocfs-ask-model.c
	$(CC) $(CFLAGS) $(OCFS_CFLAGS) $(LDFLAGS) -o $@ ask-model/ocfs-ask-model.c

install: ocfs-ask-model
	install -d $(DESTDIR)$(BINDIR) $(DESTDIR)$(OCFS_SEED)
	install -m 0755 ocfs-ask-model $(DESTDIR)$(BINDIR)/ocfs-ask-model
	install -m 0644 app_startup.sh.in $(DESTDIR)$(OCFS_SEED)/app_startup.sh.in
	install -m 0755 install-app-startup.sh $(DESTDIR)$(OCFS_SEED)/install-app-startup.sh

test:
	python3 -m unittest discover -s host-tests

clean:
	rm -f ocfs-ask-model

.PHONY: all install test clean
