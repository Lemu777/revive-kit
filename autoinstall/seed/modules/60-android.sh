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
grep -q 'CONFIG_ANDROID_BINDER_IPC=y' "$KCFG" 2>/dev/null && binder_ok=1
[ -r /proc/config.gz ] && zcat /proc/config.gz 2>/dev/null | grep -q 'CONFIG_ANDROID_BINDER_IPC=y' && binder_ok=1
if [ "$binder_ok" = 0 ]; then
  log "内核无 binder 支持 → Waydroid 跳过（安卓需求暂无法满足，详见 docs/故障排查.md）"
  exit 0
fi
log "binder OK"

# ---- 2. 安装 Waydroid 客户端（Ubuntu 官方源，国内可达） ----
if ! command -v waydroid >/dev/null 2>&1; then
  log "apt 安装 waydroid（Ubuntu 源）…"
  apt-get update >/dev/null 2>&1 || true
  apt-get install -y waydroid >/dev/null 2>&1 || {
    # 兜底：清华 Debian 池的独立 deb（纯 Python 包，架构无关）
    log "apt 失败，尝试 Debian 池 deb…"
    DEB_URL="https://mirrors.tuna.tsinghua.edu.cn/debian/pool/main/w/waydroid/waydroid_1.6.3%2Bds-3_all.deb"
    curl -fL --max-time 60 -o /tmp/waydroid.deb "$DEB_URL" 2>/dev/null &&
      apt-get install -y /tmp/waydroid.deb >/dev/null 2>&1 || true
    rm -f /tmp/waydroid.deb
  }
fi
if ! command -v waydroid >/dev/null 2>&1; then
  log "waydroid 客户端安装失败（网络原因，配好梯子后运行 olp-retry-deferred 补装）"
  exit 0
fi
log "waydroid 客户端: $(waydroid --version 2>/dev/null | head -1)"

# ---- 3. 会话依赖（weston 提供 X11 下的嵌套 Wayland 窗口） ----
apt-get install -y weston lxc python3-requests 2>/dev/null || true
systemctl enable --now waydroid-container 2>/dev/null || true

# ---- 4. 初始化安卓镜像（镜像在 GitHub，国内需梯子；失败则推迟） ----
if [ ! -f /var/lib/waydroid/waydroid.cfg ]; then
  log "waydroid init（下载安卓镜像，可能需要梯子）…"
  if ! waydroid init 2>&1 | tail -3; then
    log "镜像下载失败 → 推迟。配好梯子后运行: olp-retry-deferred（或 sudo sh /root/olp/modules/60-android.sh）"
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
