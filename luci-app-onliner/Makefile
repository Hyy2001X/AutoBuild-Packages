# Copyright (C) 2016 OpenWrt.org
#
# This is free software, licensed under the Apache License, Version 2.0 .

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI support for online users
LUCI_DESCRIPTION:=Display currently online IPv4/IPv6 clients discovered through the ARP/NDP neighbour tables.
LUCI_DEPENDS:=+luci-base
LUCI_PKGARCH:=all

PKG_NAME:=luci-app-onliner
PKG_VERSION:=2.0.0
PKG_RELEASE:=2
PKG_LICENSE:=Apache-2.0
PKG_MAINTAINER:=LuCI community

# luci.mk installs the script with the mode from the source tree.  Force the
# executable bit at install time as well, since the package may be built from
# an archive which does not preserve Unix permissions.
define Package/luci-app-onliner/postinst
#!/bin/sh
if [ -n "$${IPKG_INSTROOT}" ]; then
	chmod 0755 "$${IPKG_INSTROOT}/usr/share/onliner/onliner.sh"
else
	chmod 0755 /usr/share/onliner/onliner.sh
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	/etc/init.d/rpcd reload 2>/dev/null
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# luci.mk has no compilation step for pure JS/ucode packages.  Use it to
# normalize the helper script mode in the build directory, so the mode is
# preserved by the subsequent `cp -pR` install step.
define Build/Compile
	chmod 0755 $(PKG_BUILD_DIR)/root/usr/share/onliner/onliner.sh
endef

# call BuildPackage - OpenWrt buildroot signature
