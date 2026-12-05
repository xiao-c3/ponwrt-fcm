#!/usr/bin/env bash
# 从 fork 的默认包表里删掉「家庭存储/NAS/离线下载」和 FanchmWrt fwx 套件。
# 为什么必须改源码：PonWrt-fcm 的 per-device rootfs 会用 MODULE_DEFAULT_* select 这些包，
# 在 .config 里写 "is not set" 也会被强制成 =m；设备级 DEVICE_PACKAGES 里还写死了
# $(AIROHA_USB_STORAGE_PACKAGES)。所以从 include/target.mk 与 image/an7583.mk 移除。
# 可重复执行（幂等）。
set -eu
TREE="${1:-.}"
[ -f "$TREE/include/target.mk" ] || { echo "patch-defaults: 找不到 $TREE/include/target.mk" >&2; exit 1; }

python3 - "$TREE" <<'PY'
import sys, re
tree = sys.argv[1]
PKGS = """fwxd kmod-fwx libfwx_common luci-theme-fanchmwrt
luci-app-fwx-app-center luci-app-fwx-appfilter luci-app-fwx-dashboard luci-app-fwx-dashboard-setting
luci-app-fwx-fastnat luci-app-fwx-feature luci-app-fwx-firewall luci-app-fwx-mac-blacklist luci-app-fwx-macfilter
luci-app-fwx-network luci-app-fwx-record luci-app-fwx-record-whitelist luci-app-fwx-resources luci-app-fwx-session-stat
luci-app-fwx-system luci-app-fwx-traffic-stat luci-app-fwx-user luci-app-fwx-user-record luci-app-fwx-wireless
kmod-usb-storage kmod-usb-storage-uas kmod-usb-storage-extras kmod-fs-vfat kmod-fs-ext4 kmod-fs-ksmbd block-mount""".split()
names = set(PKGS)

def repair(lines):
    # 删除行后修复断行：以 \ 结尾却接 endef/空行/注释 的，去掉尾部 \
    out = []
    for i, ln in enumerate(lines):
        nxt = lines[i+1].strip() if i+1 < len(lines) else ""
        if ln.rstrip("\n").endswith("\\") and (nxt == "" or nxt.startswith("endef") or nxt.startswith("#")):
            ln = ln.rstrip("\n").rstrip("\\").rstrip() + "\n"
        out.append(ln)
    return out

tm = tree + "/include/target.mk"
lines = open(tm).readlines()
new, removed = [], 0
for ln in lines:
    body = ln.strip().rstrip("\\").strip()
    if body in names:
        removed += 1
        continue
    new.append(ln)
open(tm, "w").write("".join(repair(new)))
print(f"patch-defaults: include/target.mk 移除 {removed} 行（fwx 套件 + NAS/存储类）")

dm = tree + "/target/linux/airoha/image/an7583.mk"
try:
    lines = open(dm).readlines()
except FileNotFoundError:
    lines = None
if lines is not None:
    new = [ln for ln in lines if "AIROHA_USB_STORAGE_PACKAGES" not in ln]
    if len(new) != len(lines):
        open(dm, "w").write("".join(repair(new)))
        print("patch-defaults: an7583.mk 已移除 $(AIROHA_USB_STORAGE_PACKAGES)")

for f in ("tmp/.config-target.in", "tmp/.config-package.in", "tmp/.config.in"):
    p = tree + "/" + f
    try:
        import os; os.remove(p)
    except FileNotFoundError:
        pass
print("patch-defaults: 已清理 kconfig 旧索引（下次 make defconfig 会重建）")
PY
