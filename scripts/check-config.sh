#!/usr/bin/env bash
# 编译前的“体检”脚本（PonWrt-fcm / ponwrt26.10 分支）：确认 .config 里该有的包都在、不该有的包都没被带进来。
# 用法：在 PonWrt-fcm 源码根目录（make defconfig 之后）执行  bash scripts/check-config.sh
set -u

CONFIG="${1:-.config}"
fail=0

green() { printf '\033[32m%s\033[0m\n' "$*"; }
red()   { printf '\033[31m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }

has_y() { grep -qx "CONFIG_$1=y" "$CONFIG"; }
has_n() {
    grep -qx "CONFIG_$1=n" "$CONFIG" || grep -qx "# CONFIG_$1 is not set" "$CONFIG"
}

echo "== 检查设备选择 =="
if has_y "TARGET_DEVICE_airoha_an7583_DEVICE_nokia_xg-040g-mf-ubi"; then
    green "  [OK] 目标是 Nokia XG-040G-MF (UBI)"
else
    red   "  [FAIL] 没有选中 nokia_xg-040g-mf-ubi"
    fail=1
fi
if has_n "TARGET_DEVICE_airoha_an7583_DEVICE_nokia_xg-040g-mf"; then
    green "  [OK] 已排除非 UBI 版本"
else
    red   "  [FAIL] 非 UBI 版本仍被选中（会多编一个无用固件）"
    fail=1
fi

echo
echo "== 检查你点名的 7 个插件 =="
for p in luci-app-openclash luci-app-bypass luci-app-smartdns luci-app-adguardhome \
         luci-app-turboacc luci-app-sqm luci-app-store; do
    case "$p" in
    luci-app-store) name="iStore 应用商店" ;;
    *)              name="$p" ;;
    esac
    if has_y "PACKAGE_$p"; then
        green "  [OK] $name"
    else
        red   "  [FAIL] $name 不在 .config 里（feeds 没装好，或该包依赖缺失被丢弃）"
        if [ "$p" = "luci-app-store" ]; then
            echo "         排查：① 必须是新版 kit（配置里要有 CONFIG_PACKAGE_xz-utils=y；tar 开了 TAR_XZ 时缺 xz-utils，store 符号会被静默丢弃）"
            echo "               ② feeds/istore/luci/luci-app-store/Makefile 是否存在，没有就 ./scripts/feeds update istore && ./scripts/feeds install -p istore luci-app-store"
        fi
        fail=1
    fi
done

echo
echo "== 检查插件运行期依赖（已显式写进配置；缺失一般由依赖自动补上）=="
for p in smartdns adguardhome sqm-scripts dnsmasq-full ppp ppp-mod-pppoe \
         bash curl unzip tar ruby ruby-yaml lua lua-neturl ipset iptables-mod-tproxy \
         luci-compat luci-lua-runtime coreutils tcping resolveip chinadns-ng; do
    if has_y "PACKAGE_$p"; then
        green "  [OK] $p"
    else
        yellow "  [WARN] $p 未显式选中（一般会作为依赖自动编入，可忽略）"
    fi
done

echo
echo "== 检查“家庭存储 / 离线下载”已排除 =="
nas=0
for p in luci-app-samba4 luci-app-ksmbd luci-app-nfs luci-app-diskman \
         luci-app-filebrowser luci-app-aria2 luci-app-transmission \
         luci-app-qbittorrent luci-app-minidlna block-mount kmod-usb-storage; do
    if has_y "PACKAGE_$p"; then
        red   "  [FAIL] $p 仍被启用"
        nas=1; fail=1
    fi
done
[ "$nas" -eq 0 ] && green "  [OK] 未发现 NAS / 下载类插件"

echo
echo "== 检查 PON 相关组件（光猫能不能上网全靠它）=="
for p in kmod-airoha-xpon airoha-ponctl airoha-pond luci-app-pon; do
    if has_y "PACKAGE_$p"; then
        green "  [OK] $p"
    else
        red   "  [FAIL] $p 缺失"
        fail=1
    fi
done
# kmod-airoha-en7572 / fitblk 是通过 image Makefile 的 DEVICE_PACKAGES 进镜像的，不在 .config 里
IMG="target/linux/airoha/image/an7583.mk"
if [ -f "$IMG" ]; then
    for p in kmod-airoha-en7572 fitblk; do
        if grep -q "$p" "$IMG"; then
            green "  [OK] $p（image Makefile DEVICE_PACKAGES）"
        else
            red   "  [FAIL] $p 不在 $IMG 的 DEVICE_PACKAGES 里"
            fail=1
        fi
    done
else
    yellow "  [WARN] 找不到 $IMG，跳过设备包检查（请确认在 PonWrt 源码根目录运行）"
fi

if has_y "PACKAGE_luci-theme-bootstrap" || has_y "PACKAGE_luci-theme-fanchmwrt"; then
    green "  [OK] LuCI 主题（bootstrap 或 fanchmwrt）"
else
    red   "  [FAIL] 一个 LuCI 主题都没有，刷进去会白屏"
    fail=1
fi

echo
echo "== 检查 FanchmWrt fwx 套件（可选，默认不启用）=="
if has_y "PACKAGE_luci-app-fwx-dashboard"; then
    for p in fwxd kmod-fwx libfwx_common luci-app-fwx-resources luci-theme-fanchmwrt; do
        if has_y "PACKAGE_$p"; then
            green "  [OK] $p"
        else
            red   "  [FAIL] 已启用 fwx 套件但缺少 $p"
            fail=1
        fi
    done
else
    yellow "  [SKIP] 未启用 fwx 套件（需要的话见 README 8.9）"
fi

if grep -qx 'CONFIG_PACKAGE_luci-app-bypass_INCLUDE_Xray=y' "$CONFIG"; then
    green "  [OK] Bypass 编译了 Xray 内核"
else
    yellow "  [WARN] Bypass 没有包含 Xray，Bypass 可能没有可用的代理内核"
fi

echo
if [ "$fail" -ne 0 ]; then
    red "体检未通过：请把上面的 [FAIL] 抄给 AI。"
    exit 1
fi
green "体检通过，可以开始 make -j\$(nproc) 了。"
