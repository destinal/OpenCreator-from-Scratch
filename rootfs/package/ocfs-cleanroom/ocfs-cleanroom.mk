################################################################################
#
# ocfs-cleanroom: the clean-room parts of OCFS (cleanroom/CR*/), see rootfs/README.md
#
################################################################################

OCFS_CLEANROOM_VERSION = local
OCFS_CLEANROOM_SITE = $(BR2_EXTERNAL_OCFS_PATH)/../cleanroom
OCFS_CLEANROOM_SITE_METHOD = local
OCFS_CLEANROOM_LICENSE = MIT
OCFS_CLEANROOM_DEPENDENCIES = jpeg

# What every part's Makefile gets: the target's CC, CFLAGS, LDFLAGS... on the command line
# (so they override the Makefile's own), and for `install` these places in the root file
# system. Files meant for usershare (/usr/prog) or userdata (/usr/data) go under the seed
# folders; first boot copies them there.
OCFS_CLEANROOM_INSTALL_VARS = \
	DESTDIR=$(TARGET_DIR) \
	PREFIX=/usr \
	BINDIR=/usr/bin \
	OCFS_SEED=/usr/share/ocfs/seed \
	OCFS_USERSHARE=/usr/share/ocfs/seed/usershare \
	OCFS_USERDATA=/usr/share/ocfs/seed/userdata

# Parts with a Makefile and no Kbuild (a Kbuild is a kernel module: build.sh modules)
OCFS_CLEANROOM_PARTS = \
	for m in $(@D)/CR*/Makefile; do \
		[ -f "$$m" ] || continue; d=$${m%/Makefile}; \
		[ -f "$$d/Kbuild" ] && continue; \
		echo "$$d"; \
	done

# A part that does not build or install is reported, not fatal: the clean room works in
# parallel, and the rest of the system must still build. What happened to each part is in
# /usr/share/ocfs/cleanroom.txt on the target (build.sh prints it).
OCFS_CLEANROOM_STATUS = $(@D)/.ocfs-status
OCFS_CLEANROOM_REPORT = $(TARGET_DIR)/usr/share/ocfs/cleanroom.txt

define OCFS_CLEANROOM_BUILD_CMDS
	: > $(OCFS_CLEANROOM_STATUS); \
	for d in $$($(OCFS_CLEANROOM_PARTS)); do \
		echo "ocfs-cleanroom: building $${d##*/}"; \
		if $(TARGET_MAKE_ENV) $(MAKE) -C $$d $(TARGET_CONFIGURE_OPTS); then \
			echo "$${d##*/} built" >> $(OCFS_CLEANROOM_STATUS); \
		else \
			echo "$${d##*/} FAILED" >> $(OCFS_CLEANROOM_STATUS); \
		fi; \
	done
endef

# `make install` where the part has one; otherwise CR8's two programs by name (its
# Makefile builds them in place).
define OCFS_CLEANROOM_INSTALL_TARGET_CMDS
	mkdir -p $(TARGET_DIR)/usr/share/ocfs; \
	: > $(OCFS_CLEANROOM_REPORT); \
	for d in $$($(OCFS_CLEANROOM_PARTS)); do \
		p=$${d##*/}; \
		if grep -qx "$$p FAILED" $(OCFS_CLEANROOM_STATUS); then \
			echo "$$p: did not build" >> $(OCFS_CLEANROOM_REPORT); continue; \
		fi; \
		if $(MAKE) -s -n -C $$d $(OCFS_CLEANROOM_INSTALL_VARS) install >/dev/null 2>&1; then \
			if $(TARGET_MAKE_ENV) $(MAKE) -C $$d $(TARGET_CONFIGURE_OPTS) \
				$(OCFS_CLEANROOM_INSTALL_VARS) install; then \
				echo "$$p: installed" >> $(OCFS_CLEANROOM_REPORT); \
			else \
				echo "$$p: install failed" >> $(OCFS_CLEANROOM_REPORT); \
			fi; \
		else \
			n=0; \
			for x in cmd_pwm cmd_jpeg_display; do \
				[ -f $$d/$$x ] && $(INSTALL) -D -m 0755 $$d/$$x $(TARGET_DIR)/usr/bin/$$x && n=$$((n + 1)); \
			done; \
			echo "$$p: built, no install target ($$n programs copied)" >> $(OCFS_CLEANROOM_REPORT); \
		fi; \
	done; \
	cat $(OCFS_CLEANROOM_REPORT)
endef

$(eval $(generic-package))
