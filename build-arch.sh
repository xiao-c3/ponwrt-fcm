#!/usr/bin/env bash
# Arch Linux 本地编译脚本（PonWrt-fcm / ponwrt26.10 分支，磁盘至少 60 GB）
# 用法：把本目录内容覆盖到 ponwrt-fcm 源码根目录后执行  bash build-arch.sh
#   SKIP_DEPS=1 bash build-arch.sh   # 依赖已经装过，跳过 pacman
#   JOBS=8 bash build-arch.sh        # 指定并发线程数（默认 nproc）
#   FXW=1 bash build-arch.sh         # 同时编译 FanchmWrt fwx 套件（行为管理/审计/流量统计/终端列表）
#
# Arch 上的已知坑（脚本处理不了的，脚本末尾和 README 4.7 有说明）：
#   1) Arch 的 Python / GCC 比 Ubuntu 新，个别包可能报语法或警告错误 → 退回 Docker 方案（README 4.8）。
#   2) 一定要装 GNU time（包名 time），否则 make 里的计时脚本会报错。
#   3) 源码目录别放在 NTFS/exFAT 分区上，权限和大小写会坑死编译。
set -euo pipefail

JOBS="${JOBS:-$(nproc)}"
CONFIG="configs/nokia_xg-040g-mf-ubi.config"

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
blue()  { printf '\033[36m%s\033[0m\n' "$*"; }

[ -f rules.mk ] && [ -f scripts/feeds ] || {
    red "请在 PonWrt-fcm 源码根目录运行（能看到 rules.mk 和 scripts/feeds 的地方）"; exit 1; }
[ -f "$CONFIG" ] || { red "找不到 $CONFIG"; exit 1; }
[ -f feeds.conf ] || { red "找不到 feeds.conf：请把本目录的 feeds.conf 复制到源码根目录（否则 turboacc/bypass/istore 拉不下来）"; exit 1; }
command -v pacman >/dev/null 2>&1 || {
    red "这个脚本是给 Arch Linux 用的（找不到 pacman）。Debian/Ubuntu/WSL 请用 build-local.sh"; exit 1; }

# ---------------------------------------------------------------------------
# 1. 依赖
# ---------------------------------------------------------------------------
# OpenWrt 官方在 Arch 上没有现成命令，这是按 buildroot 实际调用整理的集合：
#   base-devel 提供 gcc/make/patch/libtool/pkgconf/fakeroot 等
#   bc 内核构建要；time 必须是 GNU time；dtc 编 DTS；elfutils 提供 libelf
#   python-pyelftools/python-ply/python-docutils/python-yaml 给内核与工具脚本用
PKGS=(
    base-devel
    asciidoc bc bzip2 ccache cmake cpio curl dtc elfutils file findutils flex
    gawk gettext git help2man intltool libtool libxslt make ncurses openssl
    patch pkgconf python python-docutils python-ply python-pyelftools
    python-setuptools python-yaml rsync scons swig tar texinfo time unzip
    util-linux wget which xz zip zlib zstd
)

blue "==> 1/7 安装编译依赖（需要 sudo；已装过可跳过：SKIP_DEPS=1）"
if [ "${SKIP_DEPS:-0}" != "1" ]; then
    sudo pacman -S --needed --noconfirm "${PKGS[@]}"
else
    echo "    已跳过"
fi

# Arch 的 python / gcc 通常比 OpenWrt 认可的版本新，先提醒一下（不阻止编译）
PYVER="$(python3 -c 'import sys;print("%d.%d"%sys.version_info[:2])' 2>/dev/null || echo unknown)"
GCCVER="$(gcc -dumpversion 2>/dev/null | cut -d. -f1)"
case "$PYVER" in
    3.1[2-9]|3.[2-9][0-9]) : ;;
    *) echo "    [提示] 当前 python3 是 $PYVER（Arch 很激进）；若编译中报 Python 错误，见 README 4.6/4.8" ;;
esac
if [ -n "$GCCVER" ] && [ "$GCCVER" -ge 16 ] 2>/dev/null; then
    echo "    [提示] 当前 gcc 是 $GCCVER；个别包可能被新版警告卡住，排查看 README 4.6 第 2 条"
fi

# ---------------------------------------------------------------------------
# 2. feeds
# ---------------------------------------------------------------------------
blue "==> 2/7 整理默认包表（去掉 fwx / NAS / 离线下载）"
bash scripts/patch-defaults.sh .

blue "==> 3/7 更新 feeds（第一次要下载很久；国内建议先设置代理，见 README 4.6）"
# github 直连不通时，自动让 git 走 gh-proxy.org 镜像（只影响 git clone/pull）。
# 注意：这救不了 make download 里用 wget/curl 下载的源码，彻底解决还是要设系统代理：
#   export https_proxy=http://127.0.0.1:7890 http_proxy=http://127.0.0.1:7890
if [ "${GIT_MIRROR:-auto}" != "0" ] &&
   ! curl -fsI --max-time 8 https://github.com/ >/dev/null 2>&1; then
    echo "    github 直连不通，自动改用 gh-proxy.org 镜像拉 feeds"
    export GIT_CONFIG_COUNT=1
    export GIT_CONFIG_KEY_0="url.https://gh-proxy.org/https://github.com/.insteadOf"
    export GIT_CONFIG_VALUE_0="https://github.com/"
fi
./scripts/feeds update -a
./scripts/feeds install -a

# iStore 来自 istore feed，必须确认真的拉下来了（网络/镜像偶尔会漏）
if [ ! -f feeds/istore/luci/luci-app-store/Makefile ]; then
    red "!!! feeds/istore 里找不到 luci-app-store，说明 istore feed 没拉下来。"
    echo "    先单独重拉： ./scripts/feeds update istore && ./scripts/feeds install -p istore luci-app-store"
    echo "    还不行就设代理（README 4.6）： export https_proxy=http://127.0.0.1:7890 http_proxy=http://127.0.0.1:7890"
    exit 1
fi

# ---------------------------------------------------------------------------
# 3. 配置
# ---------------------------------------------------------------------------
blue "==> 4/7 载入 XG-040G-MF (UBI) 配置"
cp "$CONFIG" .config
if [ "${FXW:-0}" = "1" ] && [ -f configs/fwx-extras.config ]; then
    echo "    合并 FanchmWrt fwx 套件（可选）"
    ./scripts/kconfig.pl + .config configs/fwx-extras.config > .config.new
    mv .config.new .config
fi
make defconfig

# iStore 的符号藏在 tar+xz 依赖后面：tar 带 TAR_XZ 时必须同时启用 xz-utils，
# 否则 luci-app-store 在 kconfig 里根本不可见，会被静默丢掉。
if ! grep -q '^CONFIG_PACKAGE_luci-app-store=y' .config; then
    red "!!! iStore (luci-app-store) 没进配置，常见原因："
    echo "    1) 用的是旧版 kit：configs/nokia_xg-040g-mf-ubi.config 里缺 CONFIG_PACKAGE_xz-utils=y"
    echo "       → 用最新 kit，或手动执行： sed -i 's/^CONFIG_PACKAGE_tar=y$/CONFIG_PACKAGE_tar=y\nCONFIG_PACKAGE_xz-utils=y/' .config && make defconfig"
    echo "    2) feeds/istore 没拉下来 → ./scripts/feeds update istore && ./scripts/feeds install -p istore luci-app-store"
    echo "    3) 确认 CONFIG_PACKAGE_tar=y 与 TAR_XZ 同时存在时 xz-utils 必须为 y"
    exit 1
fi

# ---------------------------------------------------------------------------
# 4. 体检
# ---------------------------------------------------------------------------
blue "==> 5/7 体检配置"
bash scripts/check-config.sh .config

# ---------------------------------------------------------------------------
# 5. 预下载
# ---------------------------------------------------------------------------
blue "==> 6/7 预下载源码"
make download -j"$JOBS" || echo "    （部分源码下载失败不致命，继续编译时还会重试）"

# ---------------------------------------------------------------------------
# 6. 编译
# ---------------------------------------------------------------------------
blue "==> 7/7 开始编译，用 $JOBS 个线程，第一次大约 1.5~4 小时"
make -j"$JOBS"

echo
green "编译完成！固件在： bin/targets/airoha/an7583/"
ls -lh bin/targets/airoha/an7583/ | grep -Ei 'itb|preloader|fip|sums' || true

cat <<'TIP'

如果中途挂了，按这个顺序排查：
  1) 单线程看真实报错：  make -j1 V=s package/<包路径>/compile
  2) 某个包被 Arch 的新版 gcc 卡住：  make -j1 V=s package/<包路径>/compile 2>&1 | tail -40
     把报错贴给 AI；实在不行用 README 4.8 的 Docker 方案（Ubuntu 24.04 环境最稳）。
  3) 想清掉某个包重编：  make package/<包路径>/clean
TIP
