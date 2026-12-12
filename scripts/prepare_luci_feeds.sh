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
# Third-party feeds declared in configs/feeds.conf next to the official ones.
./scripts/feeds update lucky vantage
cp "$P/port/host-patches/190-ttyd-foreign-uv-loop.patch" feeds/packages/utils/ttyd/patches/
ttyd_defaults="$P/port/host-patches/191-ttyd-package-defaults.patch"
git -C feeds/packages apply --reverse --check "$ttyd_defaults" 2>/dev/null || git -C feeds/packages apply "$ttyd_defaults"
sh "$P/port/scripts/apply-luci-patches.sh" "$TREE"
# luci-app-zerotier is absent from the pinned OpenWrt LuCI feed, so take the
# upstream-style app from ImmortalWrt's LuCI tree and build it from package/.
# TYFZA1_SKIP_APP_SOURCES disables the network fetch (unit tests use it).
if [ -z "${TYFZA1_SKIP_APP_SOURCES:-}" ]; then
    ZEROTIER_APP=luci-app-zerotier
    ZEROTIER_REPO=https://github.com/immortalwrt/luci.git
    ZEROTIER_PIN=f510ed8fb75c05df11f00b660bf8a45364b56ac6
    ZT_DIR="$TREE/package/$ZEROTIER_APP"
    if [ ! -d "$ZT_DIR" ]; then
        ZT_SRC="$TREE/.zerotier-app-src"
        rm -rf "$ZT_SRC"
        git init "$ZT_SRC"
        git -C "$ZT_SRC" remote add origin "$ZEROTIER_REPO"
        git -C "$ZT_SRC" fetch --depth=1 origin "$ZEROTIER_PIN"
        git -C "$ZT_SRC" checkout --detach FETCH_HEAD
        cp -a "$ZT_SRC/applications/$ZEROTIER_APP" "$ZT_DIR"
        rm -rf "$ZT_SRC"
    fi
    # The upstream Makefile includes ../../luci.mk, which only resolves inside the
    # LuCI feed; point it at the installed luci feed instead.
    test -f "$ZT_DIR/Makefile" || { echo "missing package/$ZEROTIER_APP/Makefile" >&2; exit 1; }
    sed -i 's#^include \.\./\.\./luci\.mk#include $(TOPDIR)/feeds/luci/luci.mk#' "$ZT_DIR/Makefile"
    grep -qx 'include $(TOPDIR)/feeds/luci/luci.mk' "$ZT_DIR/Makefile" || {
        echo "package/$ZEROTIER_APP/Makefile does not include feeds/luci/luci.mk" >&2
        exit 1
    }
fi
# Packages that live in package/ are invisible to the feed index, so keeping them
# in the .config-derived list only prints "No feed for package ... found" noise.
FEED_LIST=$(printf '%s\n' "$PACKAGES" | grep -vxE 'luci-app-zerotier|luci-i18n-zerotier-zh-cn' || true)
printf '%s\n' "$FEED_LIST" | xargs ./scripts/feeds install cgi-io luasrcdiet luci lucky luci-app-lucky luci-theme-vantage luci-app-vantage
# Existing build trees retain .config; select the new default there as well.
sed -i '/^CONFIG_PACKAGE_luci-theme-argon=/d; /^# CONFIG_PACKAGE_luci-theme-argon is not set$/d; /^CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=/d; /^# CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn is not set$/d' .config
printf '%s\n' 'CONFIG_PACKAGE_luci-theme-argon=y' 'CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=y' >> .config
# Vantage theme and its companion app (third-party feed pinned in feeds.conf).
for pkg in luci-theme-vantage luci-app-vantage luci-i18n-vantage-theme-zh-cn luci-i18n-vantage-zh-cn; do
    sed -i "/^CONFIG_PACKAGE_$pkg=/d; /^# CONFIG_PACKAGE_$pkg is not set\$/d" .config
    printf 'CONFIG_PACKAGE_%s=y\n' "$pkg" >> .config
done
# Each LuCI app owns its translation catalog; base and theme catalogs do not cover it.
sed -i '/^CONFIG_LUCI_LANG_zh_Hans=/d; /^# CONFIG_LUCI_LANG_zh_Hans is not set$/d' .config
printf '%s\n' 'CONFIG_LUCI_LANG_zh_Hans=y' >> .config
