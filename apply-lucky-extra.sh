#!/bin/sh
# apply-lucky-extra.sh  (latest 版：不锁版本，全部拉上游最新)
#
# 给 PonWRT-TYFZA1 加上：lucky、Vantage 主题+应用、OpenVPN、ZeroTier（含 LuCI）、
# Mosquitto 客户端。全部是「只在文件末尾追加」，不改上游任何已有行，
# 所以上游更新后重新跑一遍即可，已加过的部分会自动跳过（幂等）。
#
# 与旧版的区别：feeds 不再带 ^<commit> 固定版本，zerotier 不再取固定 sha，
# 每次构建都拿对方仓库的最新代码。
#
# 用法：  sh apply-lucky-extra.sh /path/to/PonWRT-TYFZA1
#         （不给参数时用当前目录）
set -eu

ROOT=${1:-$(pwd)}
cd "$ROOT"

for f in configs/feeds.conf port/configs/tyfza1-compat.config scripts/prepare_luci_feeds.sh; do
[ -f "$f" ] || {
echo "不是 PonWRT-TYFZA1 仓库根目录：$ROOT（缺少 $f）" >&2
exit 1
}
done

CHANGED=0

# 1) 第三方 feed（不锁 commit，跟默认分支最新）
if grep -q '^src-git lucky ' configs/feeds.conf; then
sed -i 's#^src-git lucky .*#src-git lucky https://github.com/gdy666/luci-app-lucky.git#' configs/feeds.conf
echo "configs/feeds.conf            : lucky 已改为跟随最新"
CHANGED=1
else
cat >> configs/feeds.conf <<'EOF'
src-git lucky https://github.com/gdy666/luci-app-lucky.git
EOF
echo "configs/feeds.conf            : 已追加 lucky（不锁版本）"
CHANGED=1
fi
if grep -q '^src-git vantage ' configs/feeds.conf; then
sed -i 's#^src-git vantage .*#src-git vantage https://github.com/anothaDev/luci-theme-vantage.git#' configs/feeds.conf
echo "configs/feeds.conf            : vantage 已改为跟随最新"
CHANGED=1
else
cat >> configs/feeds.conf <<'EOF'
src-git vantage https://github.com/anothaDev/luci-theme-vantage.git
EOF
echo "configs/feeds.conf            : 已追加 vantage（不锁版本）"
CHANGED=1
fi

# 2) 包选择（=y，会被 build.sh 严格校验）
if grep -q 'CONFIG_PACKAGE_luci-app-lucky=y' port/configs/tyfza1-compat.config; then
echo "port/configs/tyfza1-compat.config : 已存在，跳过"
else
cat >> port/configs/tyfza1-compat.config <<'EOF'

# --- tyfza1-extra BEGIN ---
# Third-party feeds follow upstream HEAD (unpinned) in configs/feeds.conf.
CONFIG_PACKAGE_lucky=y
CONFIG_PACKAGE_luci-app-lucky=y
CONFIG_PACKAGE_luci-theme-vantage=y
CONFIG_PACKAGE_luci-app-vantage=y
# OpenVPN / ZeroTier / Mosquitto client.
CONFIG_PACKAGE_openvpn-openssl=y
CONFIG_PACKAGE_zerotier=y
CONFIG_PACKAGE_mosquitto-client-ssl=y
# --- tyfza1-extra END ---
EOF
echo "port/configs/tyfza1-compat.config : 已追加 7 行包选择"
CHANGED=1
fi

# 3) feeds/应用准备（追加到脚本末尾，在 make defconfig 之前执行）
if grep -q 'tyfza1-extra BEGIN' scripts/prepare_luci_feeds.sh; then
echo "scripts/prepare_luci_feeds.sh : 已存在，跳过"
else
cat >> scripts/prepare_luci_feeds.sh <<'EOF'

#
# --- tyfza1-extra BEGIN: lucky / vantage / luci-app-zerotier ---
# Added by apply-lucky-extra.sh. The unit-test fixture copies only scripts/ and
# configs/, so an existing port/configs marks a real checkout.
if [ -f "$P/port/configs/tyfza1-compat.config" ]; then
# Third-party feeds declared in configs/feeds.conf next to the official ones.
./scripts/feeds update lucky vantage
# luci-app-zerotier is absent from the pinned OpenWrt LuCI feed: take the app
# from ImmortalWrt's LuCI tree (default branch HEAD) and build it from package/.
ZT_APP=luci-app-zerotier
ZT_DIR="$TREE/package/$ZT_APP"
if [ ! -d "$ZT_DIR" ]; then
ZT_SRC="$TREE/.zerotier-app-src"
rm -rf "$ZT_SRC"
git clone --depth=1 https://github.com/immortalwrt/luci.git "$ZT_SRC"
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
EOF
echo "scripts/prepare_luci_feeds.sh : 已追加 feeds/应用准备逻辑（zerotier 取最新）"
CHANGED=1
fi

if [ "$CHANGED" = 1 ]; then
echo ""
echo "完成。以后上游更新：git pull 之后重新执行本脚本即可。"
echo "注意：不锁版本，同一份配置不同时间可能编出不同固件。"
else
echo ""
echo "无需操作：补丁已经全部就位。"
fi
