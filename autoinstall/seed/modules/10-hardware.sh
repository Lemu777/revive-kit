#!/bin/sh
# 模块10：CPU 微码 + 独显驱动分支（原则：保底亮屏，失败回退开源驱动）
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[10-hardware] $*"; }

# ---- CPU 微码（老本稳定性有提升） ----
if grep -qm1 GenuineIntel /proc/cpuinfo 2>/dev/null; then
  apt-get install -y intel-microcode >/dev/null 2>&1 || true
elif grep -qm1 AuthenticAMD /proc/cpuinfo 2>/dev/null; then
  apt-get install -y amd64-microcode >/dev/null 2>&1 || true
fi

# ---- 显卡分支 ----
GPU=$(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display' || true)
log "检测到显卡: ${GPU:-未知}"

if echo "$GPU" | grep -q '10de:'; then
  # NVIDIA：ubuntu-drivers 按卡代际自动选（550/470…）；不支持的卡不装，留在 nouveau
  apt-get install -y ubuntu-drivers-common >/dev/null 2>&1 || true
  if command -v ubuntu-drivers >/dev/null 2>&1; then
    log "ubuntu-drivers 自动选择驱动…"
    ubuntu-drivers install 2>&1 | tail -3 || ubuntu-drivers autoinstall 2>&1 | tail -3 || true
  fi
  sleep 2
  # 驱动没真正装上（DKMS 失败/卡太老）→ 彻底回退，保证能开机
  if ! modinfo nvidia >/dev/null 2>&1; then
    log "nvidia 内核模块不可用 → 回退 nouveau 开源驱动"
    apt-get purge -y 'nvidia-*' >/dev/null 2>&1 || true
    apt-get autoremove -y >/dev/null 2>&1 || true
  else
    log "nvidia 模块就绪（下次开机生效）"
  fi
elif echo "$GPU" | grep -qi 'intel\|amd\|ati\|radeon'; then
  log "Intel/AMD 显卡：内核自带驱动，无需额外动作"
else
  log "未识别到独显或无显卡信息，保持默认驱动"
fi

# ---- 老笔记本附加件（尽力而为） ----
# thermald 保留：它是"性能拉满"时的温度安全阀（见 11-performance.sh）
# 不装 TLP 等省电工具：与"频率拉满、不在乎续航"的需求冲突（见 11-performance.sh）
apt-get install -y thermald >/dev/null 2>&1 || true       # Intel 温控
apt-get install -y firmware-linux-nonfree >/dev/null 2>&1 ||
  apt-get install -y linux-firmware >/dev/null 2>&1 || true  # 固件兜底

log "done"
exit 0
