#!/bin/sh
# 模块50：Wine（i386 多架构 + wine + winetricks + 图形加速栈）
# 预期管理：适合老式 Win32 小工具/单机小游戏；国民级应用请用 PWA 或 Waydroid（见 docs）
# 图形加速：DXVK(D3D9/10/11→Vulkan) / vkd3d(D3D12→Vulkan) 需要显卡有 Vulkan 支持：
#   NVIDIA 470+（含 Kepler）✅ / AMD GCN(HD7000+)✅ / Intel Broadwell+ ✅ / 无 Vulkan(老集显/nouveau) 自动跳过
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[50-wine] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

dpkg --add-architecture i386
apt-get update >/dev/null 2>&1 || true

# ---- Vulkan 图形栈（DXVK/vkd3d 的硬前提） ----
apt-get install -y libvulkan1 mesa-vulkan-drivers vulkan-tools vkd3d >/dev/null 2>&1 ||
  log "Vulkan 栈部分安装失败（无 Vulkan 的机器属正常）"
VULKAN_OK=0
if command -v vulkaninfo >/dev/null 2>&1 && timeout 15 vulkaninfo >/dev/null 2>&1; then
  VULKAN_OK=1
  log "Vulkan 可用 → 将安装 DXVK/vkd3d 加速"
else
  log "本机无可用 Vulkan（老集显/nouveau）→ 跳过 DXVK，Wine 用内置 d3d 转换（慢但能用）"
fi

if apt-get install -y wine winetricks cabextract >/dev/null 2>&1; then
  log "wine: $(wine --version 2>/dev/null || echo OK)"
else
  log "wine 主包失败，尝试 wine64…"
  apt-get install -y wine64 cabextract >/dev/null 2>&1 || log "wine 安装失败（跳过）"
fi

# ---- 性能组件：winetricks 任务（DXVK 需网络，失败推迟到 olp-retry-deferred） ----
if [ "$VULKAN_OK" = 1 ] && command -v winetricks >/dev/null 2>&1; then
  log "winetricks: corefonts + dxvk + vkd3d…"
  if ! winetricks -q corefonts dxvk vkd3d >/tmp/winetricks.log 2>&1; then
    log "DXVK/vkd3d 组件下载未完成（GitHub 源需网络）→ 运行 olp-retry-deferred 补装"
  else
    log "DXVK + vkd3d 安装完成（D3D→Vulkan 加速就绪）"
  fi
else
  winetricks -q corefonts >/dev/null 2>&1 || true
fi

# ---- NTSync 状态（同步原语；需 Linux 6.14+ 内核，6.8 内核自动用 esync 兜底） ----
if [ -e /dev/ntsync ]; then
  log "NTSync: 内核支持 ✅（多线程/加载更快）"
else
  log "NTSync: 当前内核无 /dev/ntsync（需6.14+；wine 自动用 esync 兜底）"
fi

# 一键测试脚本：给用户一个"这软件能不能跑"的自检工具
cat > /usr/local/bin/olp-wine-test <<'EOF'
#!/bin/sh
# 用法: olp-wine-test 某个.exe
if [ -z "$1" ]; then echo "用法: olp-wine-test 程序.exe"; exit 1; fi
[ -f "$1" ] || { echo "文件不存在: $1"; exit 1; }
command -v wine >/dev/null 2>&1 || { echo "wine 未安装"; exit 1; }
echo "启动中…（首次运行会初始化 Wine 环境，较慢）"
wine "$1"
EOF
chmod +x /usr/local/bin/olp-wine-test

log "done"
exit 0
