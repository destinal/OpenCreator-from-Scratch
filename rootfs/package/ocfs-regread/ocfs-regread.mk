################################################################################
#
# ocfs-regread: a read-only register reader for the on-target tests
#
################################################################################

OCFS_REGREAD_VERSION = local
OCFS_REGREAD_SITE = $(BR2_EXTERNAL_OCFS_PATH)/package/ocfs-regread
OCFS_REGREAD_SITE_METHOD = local
OCFS_REGREAD_LICENSE = MIT

define OCFS_REGREAD_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Wall -Wextra $(TARGET_LDFLAGS) \
		-o $(@D)/ocfs-regread $(@D)/regread.c
endef

define OCFS_REGREAD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/ocfs-regread $(TARGET_DIR)/usr/libexec/ocfs-tests/devmem
endef

$(eval $(generic-package))
