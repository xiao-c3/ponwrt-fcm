#!/usr/bin/env bash
# 本地编译脚本（PonWrt-fcm / ponwrt26.10 分支，Ubuntu 22.04/24.04 或 WSL2，磁盘至少 60 GB）
# 用法：把本目录内容覆盖到 ponwrt-fcm 源码根目录后执行  bash build-local.sh
#   FXW=1 bash build-local.sh   # 同时编译 FanchmWrt fwx 套件（行为管理/审计/流量统计/终端列表）
set -euo pipefail

JOBS="${JOBS:-$(nproc)}"
CONFIG="configs/nokia_xg-040g-mf-ubi.config"

[ -f rules.mk ] && [ -f scripts/feeds ] || {
    echo "请在 PonWrt-fcm 源码根目录运行（能看到 rules.mk 和 scripts/feeds 的地方）"; exit 1; }
[ -f "$CONFIG" ] || { echo "找不到 $CONFIG"; exit 1; }
[ -f feeds.conf ] || { echo "找不到 feeds.conf：请把本目录的 feeds.conf 复制到源码根目录（否则 turboacc/bypass/istore 拉不下来）"; exit 1; }

echo "==> 1/7 安装编译依赖（需要 sudo，已装过可跳过：SKIP_DEPS=1）"
if [ "${SKIP_DEPS:-0}" != "1" ]; then
    sudo apt update -y
    sudo apt install -y ack antlr3 asciidoc autoconf automake autopoint binutils bison \
      build-essential bzip2 ccache clang cmake cpio curl device-tree-compiler ecj fastjar \
      flex gawk gettext gcc-multilib g++-multilib git gnutls-dev gperf haveged help2man \
      intltool lib32gcc-s1 libc6-dev-i386 libelf-dev libglib2.0-dev libgmp3-dev libltdl-dev \
      libmpc-dev libmpfr-dev libncurses-dev libpython3-dev libreadline-dev libssl-dev \
      libtool libyaml-dev libz-dev lld llvm lrzsz mkisofs msmtp nano ninja-build p7zip \
      p7zip-full patch pkgconf python3 python3-pip python3-ply python3-docutils \
      python3-pyelftools qemu-utils re2c rsync scons squashfs-tools subversion swig \
      texinfo uglifyjs upx-ucl unzip vim wget xmlto xxd zlib1g-dev zstd
fi

echo "==> 2/7 整理默认包表（去掉 fwx / NAS / 离线下载）"
bash scripts/patch-defaults.sh .
echo
echo "==> 3/7 更新 feeds（第一次要下载很久，国内建议先配置好 git 代理）"
./scripts/feeds update -a
./scripts/feeds install -a

echo "==> 4/7 载入 XG-040G-MF (UBI) 配置"
cp "$CONFIG" .config
if [ "${FXW:-0}" = "1" ] && [ -f configs/fwx-extras.config ]; then
    echo "==> 合并 FanchmWrt fwx 套件（可选）"
    ./scripts/kconfig.pl + .config configs/fwx-extras.config > .config.new
    mv .config.new .config
fi
make defconfig

echo "==> 5/7 体检配置"
bash scripts/check-config.sh .config

echo "==> 6/7 预下载源码"
make download -j"$JOBS" || echo "（部分源码下载失败不致命，继续编译时还会重试）"

echo "==> 7/7 开始编译，用 $JOBS 个线程，第一次大约 1.5~4 小时"
make -j"$JOBS"

echo
echo "编译完成！固件在： bin/targets/airoha/an7583/"
ls -lh bin/targets/airoha/an7583/ | grep -Ei 'itb|preloader|fip|sums'
