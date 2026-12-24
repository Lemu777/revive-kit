#!/bin/sh
# 模块50：Wine 12（WineHQ 官方源 devel 12.0-rc3，已拍板"最新最强"）
# 离线优先：构建时已抓 WineHQ deb 进 ISO；兜底走 WineHQ 官方源在线装。
# 图形加速：DXVK(D3D9/10/11→Vulkan) / vkd3d(D3D12→Vulkan)，需显卡有 Vulkan；
#   NVIDIA 470+(含 Kepler) ✅ / AMD GCN(HD7000+)✅ / Intel Broadwell+ ✅ / 无 Vulkan 自动跳过
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[50-wine] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

dpkg --add-architecture i386
apt-get update >/dev/null 2>&1 || true

# ---- Vulkan 图形栈（DXVK/vkd3d 的硬前提） ----
apt-get install -y libvulkan1 mesa-vulkan-drivers vulkan-tools vkd3d >/dev/null 2>&1 || true
VULKAN_OK=0
if command -v vulkaninfo >/dev/null 2>&1 && timeout 15 vulkaninfo >/dev/null 2>&1; then
  VULKAN_OK=1
  log "Vulkan 可用 → 将安装 DXVK/vkd3d 加速"
else
  log "本机无可用 Vulkan → 跳过 DXVK（Wine 内置 d3d 转换兜底）"
fi

# ---- 1. 卸载发行版旧 wine（避免与 /opt/wine-devel 的 PATH 冲突） ----
apt-get purge -y wine wine64 wine32 winetricks >/dev/null 2>&1 || true

# ---- 2. 离线优先：ISO 内置的 WineHQ deb（顺序：i386 → amd64 → 主包 → 元包） ----
installed=0
DEBS=$(ls /root/olp/assets/wine/*.deb 2>/dev/null)
if [ -n "$DEBS" ]; then
  log "从离线资产安装 Wine 12 devel…"
  order=""
  for stem in wine-devel-i386 wine-devel-amd64 wine-devel winehq-devel; do
    d=$(ls /root/olp/assets/wine/${stem}_*.deb 2>/dev/null | head -1)
    [ -n "$d" ] && order="$order $d"
  done
  if [ -n "$order" ]; then
    dpkg -i $order >/dev/null 2>&1 && installed=1 ||
      { apt-get install -f -y --allow-unauthenticated >/dev/null 2>&1 || true;
        dpkg -i $order >/dev/null 2>&1 && installed=1; }
  fi
fi

# ---- 3. 在线兜底：WineHQ 官方 APT 源（dl.winehq.org 可直连） ----
if [ "$installed" = 0 ]; then
  log "离线资产缺失，走 WineHQ 官方源…"
  mkdir -p /etc/apt/keyrings
  curl -fsSL --max-time 60 https://dl.winehq.org/wine-builds/winehq.key \
    | gpg --dearmor -o /etc/apt/keyrings/winehq.gpg 2>/dev/null || true
  echo "deb [signed-by=/etc/apt/keyrings/winehq.gpg] https://dl.winehq.org/wine-builds/ubuntu/ noble main" \
    > /etc/apt/sources.list.d/winehq.list
  apt-get update >/dev/null 2>&1 || true
  apt-get install -y --install-recommends winehq-devel >/dev/null 2>&1 && installed=1
fi

# ---- 4. 验证 + 命令路径 ----
WINE_BIN=/opt/wine-devel/bin/wine
if [ "$installed" = 1 ] && [ -x "$WINE_BIN" ]; then
  ln -sf /opt/wine-devel/bin/wine /usr/local/bin/wine
  ln -sf /opt/wine-devel/bin/wineserver /usr/local/bin/wineserver 2>/dev/null || true
  ln -sf /opt/wine-devel/bin/winecfg /usr/local/bin/winecfg 2>/dev/null || true
  ln -sf /opt/wine-devel/bin/wineboot /usr/local/bin/wineboot 2>/dev/null || true
  log "Wine: $($WINE_BIN --version 2>/dev/null || echo 已安装)"
else
  log "Wine 12 安装失败（离线+在线均失败）→ 运行 olp-retry-deferred"
  exit 0
fi

# ---- 5. 性能组件：winetricks + DXVK + vkd3d ----
apt-get install -y winetricks cabextract >/dev/null 2>&1 || true
if [ "$VULKAN_OK" = 1 ] && command -v winetricks >/dev/null 2>&1; then
  log "winetricks: corefonts + dxvk + vkd3d…"
  if ! winetricks -q corefonts dxvk vkd3d >/tmp/winetricks.log 2>&1; then
    log "DXVK/vkd3d 下载未完成（GitHub 源）→ 运行 olp-retry-deferred 补装"
  else
    log "DXVK + vkd3d 安装完成（D3D→Vulkan 加速就绪）"
  fi
else
  winetricks -q corefonts >/dev/null 2>&1 || true
fi

# ---- 6. NTSync 状态（需 6.14+ 内核；6.8 自动用 esync 兜底） ----
if [ -e /dev/ntsync ]; then
  log "NTSync: 内核支持 ✅（多线程/加载更快）"
else
  log "NTSync: 当前内核无 /dev/ntsync（需6.14+；wine 自动用 esync 兜底）"
fi

# 一键测试脚本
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
