#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
set -eu
P=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
TREE=${1:-$P/sources/openwrt}
TREE=$(realpath "$TREE")
PACKAGES=$(sed -n 's/^CONFIG_PACKAGE_\([^=]*\)=[ym]$/\1/p' "$TREE/.config")
cp "$P/configs/feeds.conf" "$TREE/feeds.conf"
cd "$TREE"
if [ -n "${TYFZA1_PROXY:-}" ]; then
    export http_proxy=$TYFZA1_PROXY https_proxy=$TYFZA1_PROXY
fi
# Argon is a single-package repository, not a feed containing package folders.
# Its directory must also be named luci-theme-argon for luci.mk to name the package.
ARGON="$TREE/feeds/luci-theme-argon"
set -- $(python3 -c 'import json,sys; s=json.load(open(sys.argv[1]))["luci_theme_argon"]; print(s["url"],s["commit"])' "$P/port/sources.lock.json")
mkdir -p "$TREE/feeds" "$TREE/package"
if [ ! -d "$ARGON/.git" ]; then
    git init "$ARGON"
fi
if ! git -C "$ARGON" diff --quiet || ! git -C "$ARGON" diff --cached --quiet; then
    echo "Argon checkout has local changes; refusing to replace them" >&2
    exit 1
fi
if [ "$(git -C "$ARGON" rev-parse --verify HEAD 2>/dev/null || true)" != "$2" ]; then
    git -C "$ARGON" fetch --depth=1 "$1" "$2"
    git -C "$ARGON" checkout --detach "$2"
fi
if [ -e "$TREE/package/luci-theme-argon" ] && [ ! -L "$TREE/package/luci-theme-argon" ]; then
    echo "package/luci-theme-argon already exists and is not a managed symlink" >&2
    exit 1
fi
ln -sfn "$ARGON" "$TREE/package/luci-theme-argon"
./scripts/feeds update packages luci
cp "$P/port/host-patches/190-ttyd-foreign-uv-loop.patch" feeds/packages/utils/ttyd/patches/
for change in 191-ttyd-package-defaults.patch 194-samba4-share-defaults.patch \
    195-openvswitch-crc32c.patch 196-batman-native-cfg80211.patch; do
    defaults="$P/port/host-patches/$change"
    git -C feeds/packages apply --reverse --check "$defaults" 2>/dev/null || git -C feeds/packages apply "$defaults"
done
sh "$P/port/scripts/apply-luci-patches.sh" "$TREE"
printf '%s\n' "$PACKAGES" | xargs ./scripts/feeds install cgi-io luasrcdiet luci
# Existing build trees retain .config; select the new default there as well.
sed -i '/^CONFIG_PACKAGE_luci-theme-argon=/d; /^# CONFIG_PACKAGE_luci-theme-argon is not set$/d; /^CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=/d; /^# CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn is not set$/d' .config
printf '%s\n' 'CONFIG_PACKAGE_luci-theme-argon=y' 'CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=y' >> .config
# Each LuCI app owns its translation catalog; base and theme catalogs do not cover it.
sed -i '/^CONFIG_LUCI_LANG_zh_Hans=/d; /^# CONFIG_LUCI_LANG_zh_Hans is not set$/d' .config
printf '%s\n' 'CONFIG_LUCI_LANG_zh_Hans=y' >> .config

#
# --- tyfza1-extra BEGIN: lucky / vantage / luci-app-zerotier ---
# Added by apply-lucky-extra.sh. The unit-test fixture copies only scripts/ and
# configs/, so an existing port/configs marks a real checkout.
if [ -f "$P/port/configs/tyfza1-compat.config" ]; then
# Third-party feeds declared in configs/feeds.conf next to the official ones.
./scripts/feeds update lucky vantage
# luci-app-zerotier is absent from the pinned OpenWrt LuCI feed: take the app
# from ImmortalWrt's LuCI tree and build it from package/.
ZT_APP=luci-app-zerotier
ZT_DIR="$TREE/package/$ZT_APP"
if [ ! -d "$ZT_DIR" ]; then
ZT_SRC="$TREE/.zerotier-app-src"
rm -rf "$ZT_SRC"
git init -q "$ZT_SRC"
git -C "$ZT_SRC" remote add origin https://github.com/immortalwrt/luci.git
git -C "$ZT_SRC" fetch --depth=1 origin f510ed8fb75c05df11f00b660bf8a45364b56ac6
git -C "$ZT_SRC" checkout --detach FETCH_HEAD
cp -a "$ZT_SRC/applications/$ZT_APP" "$ZT_DIR"
rm -rf "$ZT_SRC"
fi
# Upstream includes ../../luci.mk, which only resolves inside the LuCI feed.
test -f "$ZT_DIR/Makefile" || { echo "missing package/$ZT_APP/Makefile" >&2; exit 1; }
sed -i 's#^include \.\./\.\./luci\.mk#include $(TOPDIR)/feeds/luci/luci.mk#' "$ZT_DIR/Makefile"
grep -qx 'include $(TOPDIR)/feeds/luci/luci.mk' "$ZT_DIR/Makefile" || {
echo "package/$ZT_APP/Makefile does not include feeds/luci/luci.mk" >&2
exit 1
}
# The install list derived from .config ran before these feeds existed.
for pkg in lucky luci-app-lucky luci-theme-vantage luci-app-vantage; do
./scripts/feeds install "$pkg"
done
# Local (package/) and translation packages are selected here instead of in
# tyfza1-compat.config, which build.sh validates strictly after defconfig.
for pkg in luci-app-zerotier luci-i18n-zerotier-zh-cn luci-i18n-vantage-theme-zh-cn luci-i18n-vantage-zh-cn; do
sed -i "/^CONFIG_PACKAGE_$pkg=/d; /^# CONFIG_PACKAGE_$pkg is not set\$/d" .config
printf 'CONFIG_PACKAGE_%s=y\n' "$pkg" >> .config
done
fi
# --- tyfza1-extra END ---
