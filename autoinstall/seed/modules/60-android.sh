#!/bin/sh
# 模块60：Waydroid 安卓容器（无需 VT-x，老 CPU 可跑）
# 国内网络策略：客户端走 Ubuntu 官方源（apt 可达）；安卓镜像在 GitHub（需梯子），
# 下载失败则"推迟"并提示配好梯子后一键补装（olp-retry-deferred）。
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[60-android] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

# ---- 1. 内核 binder 检查（详细诊断打到串口，供无头验收） ----
KCFG="/boot/config-$(uname -r)"
log "binder诊断: /dev/binder=[$(ls /dev/binder* 2>/dev/null | tr '\n' ' ')]"
log "binder诊断: modprobe=[$(modprobe binder_linux 2>&1 | head -1)] 设备=[$(ls /dev/binder* 2>/dev/null | tr '\n' ' ')]"
if [ -r "$KCFG" ]; then
  log "binder诊断: 内核配置=[$(grep -E 'ANDROID_BINDER|BINDERFS' "$KCFG" | tr '\n' ' ')]"
elif [ -r /proc/config.gz ]; then
  log "binder诊断: /proc/config.gz=[$(zcat /proc/config.gz 2>/dev/null | grep -E 'ANDROID_BINDER|BINDERFS' | tr '\n' ' ')]"
else
  log "binder诊断: 找不到内核配置文件"
fi

binder_ok=0
{ [ -e /dev/binder ] || [ -e /dev/binderfs ]; } && binder_ok=1
grep -qE 'CONFIG_ANDROID_BINDER_IPC=[ym]' "$KCFG" 2>/dev/null && binder_ok=1
[ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -q 'CONFIG_ANDROID_BINDER_IPC=[ym]' && binder_ok=1
if [ "$binder_ok" = 0 ]; then
  log "内核无 binder 支持 → Waydroid 跳过（安卓需求暂无法满足，详见 docs/故障排查.md）"
  exit 0
fi
# binder 以模块(=m)编译时需手动加载；设备节点靠 binderfs 动态挂载提供
modprobe binder_linux 2>/dev/null || true
if [ ! -e /dev/binder ] && [ ! -e /dev/binderfs ]; then
  mkdir -p /dev/binderfs
  if mount -t binder binder /dev/binderfs 2>/dev/null; then
    log "binderfs 已挂载（内核=模块态，动态提供 /dev/binder*）"
    # 开机自动挂载
    grep -q binderfs /etc/fstab 2>/dev/null ||
      echo "binder  /dev/binderfs  binder  defaults  0  0" >> /etc/fstab
  else
    log "binderfs 挂载失败 → Waydroid 跳过（modprobe: $(modprobe binder_linux 2>&1 | head -1)）"
    exit 0
  fi
fi
# 重新判定（挂载后 /dev/binderfs/binder 出现）
ls /dev/binder* /dev/binderfs/binder* >/dev/null 2>&1 || { log "挂载后仍无 binder 设备 → 跳过"; exit 0; }
log "binder OK"

# ---- 2. 安装 Waydroid 客户端（离线优先：构建时打进 ISO 的 deb；Ubuntu 源兜底） ----
if ! command -v waydroid >/dev/null 2>&1; then
  log "安装 waydroid 客户端…"
  for deb in /root/olp/assets/waydroid/waydroid*.deb; do
    if [ -s "$deb" ]; then
      log "从离线资产安装 waydroid…"
      dpkg -i "$deb" >/dev/null 2>&1 && break
      apt-get install -f -y >/dev/null 2>&1 || true
      dpkg -i "$deb" >/dev/null 2>&1 && break
    fi
  done
  if ! command -v waydroid >/dev/null 2>&1; then
    apt-get update >/dev/null 2>&1 || true
    apt-get install -y waydroid >/dev/null 2>&1 || true
  fi
fi
if ! command -v waydroid >/dev/null 2>&1; then
  log "waydroid 客户端安装失败（离线资产缺失+网络失败）→ 运行 olp-retry-deferred"
  exit 0
fi
log "waydroid 客户端: $(waydroid --version 2>/dev/null | head -1)"

# ---- 3. 会话依赖（weston 提供 X11 下的嵌套 Wayland 窗口；apt 源国内可达） ----
apt-get install -y weston lxc python3-requests 2>/dev/null || true
systemctl enable --now waydroid-container 2>/dev/null || true

# ---- 4. 初始化安卓镜像（离线优先：ISO 内置镜像 → 免网络 init） ----
mkdir -p /var/lib/waydroid/images
seeded=0
for img in system vendor; do
  if [ -s "/root/olp/assets/waydroid/${img}.img" ]; then
    cp -f "/root/olp/assets/waydroid/${img}.img" "/var/lib/waydroid/images/${img}.img" && seeded=$((seeded + 1))
  fi
done
if [ "$seeded" -gt 0 ]; then
  log "离线安卓镜像就位（${seeded}/2 个卷）→ init 免网络"
fi
if [ ! -f /var/lib/waydroid/waydroid.cfg ]; then
  log "waydroid init…"
  if ! waydroid init 2>&1 | tail -3; then
    log "init 失败 → 运行 olp-retry-deferred（缺镜像时需网络）"
    exit 0
  fi
fi
if [ ! -f /var/lib/waydroid/waydroid.cfg ]; then
  log "init 未生成配置 → 推迟，待梯子就绪后补装"
  exit 0
fi

# ---- 5. 桌面启动器 + APK 安装助手 ----
U="${OLP_USER:-olp}"
cat > /usr/local/bin/olp-waydroid <<'EOF'
#!/bin/sh
# 启动安卓窗口（weston 嵌套模式，适用于 Xfce/X11）
SOCK=wayland-olp
if ! pgrep -f "weston.*$SOCK" >/dev/null 2>&1; then
  weston --width=720 --height=1280 --socket="$SOCK" --idle-time=0 >/dev/null 2>&1 &
  sleep 2
fi
export WAYLAND_DISPLAY="$SOCK"
if ! waydroid status 2>/dev/null | grep -q 'Session.*RUNNING'; then
  waydroid session start >/dev/null 2>&1 &
  sleep 5
fi
exec waydroid show full UI
EOF
chmod +x /usr/local/bin/olp-waydroid

cat > /usr/local/bin/olp-apk <<'EOF'
#!/bin/sh
# 用法: olp-apk 某个.apk
[ -f "${1:-}" ] || { echo "用法: olp-apk 应用.apk"; exit 1; }
waydroid app install "$1"
EOF
chmod +x /usr/local/bin/olp-apk

cat > /usr/share/applications/waydroid-full.desktop <<EOF
[Desktop Entry]
Type=Application
Name=安卓应用
Comment=Waydroid 安卓窗口（olp-kit 预装）
Exec=/usr/local/bin/olp-waydroid
Terminal=false
Categories=System;
EOF

log "完成（APK 安装: olp-apk xxx.apk）"
exit 0
