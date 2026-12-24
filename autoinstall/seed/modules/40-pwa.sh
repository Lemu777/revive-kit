#!/bin/sh
# 模块40：Google Chrome（deb，刻意避开 snap）+ PWA 桌面启动器批量生成
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[40-pwa] $*"; }

CFG=/root/olp/config.yaml
U="${OLP_USER:-olp}"
HOME_DIR=$(getent passwd "$U" | cut -d: -f6)
[ -n "$HOME_DIR" ] || HOME_DIR="/home/$U"

# ---- Chrome（带重试；dl.google.com 偶发被墙，失败则推迟） ----
say() { echo "[40-pwa] $*" > /dev/ttyS0 2>/dev/null || true; }
if ! command -v google-chrome >/dev/null 2>&1 && [ ! -x /usr/bin/google-chrome ]; then
  # 离线优先：构建时打进 ISO 的 Chrome deb（0 网络依赖）
  installed=0
  for deb in /root/olp/assets/chrome/google-chrome*.deb; do
    if [ -s "$deb" ]; then
      log "从离线资产安装 Chrome…"
      dpkg -i "$deb" >/dev/null 2>&1 && installed=1 && break
      apt-get install -f -y >/dev/null 2>&1 || true
      dpkg -i "$deb" >/dev/null 2>&1 && installed=1 && break
    fi
  done
  # 在线兜底（dl.google.com，最多3次）
  if [ "$installed" = 0 ]; then
    log "离线资产缺失，在线下载 Chrome（最多3次）…"
    for i in 1 2 3; do
      if curl -fL --retry 2 --connect-timeout 15 --max-time 300 \
           -o /tmp/chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb; then
        apt-get install -y /tmp/chrome.deb >/dev/null 2>&1 && { installed=1; break; }
        apt-get install -f -y >/dev/null 2>&1 || true
        apt-get install -y /tmp/chrome.deb >/dev/null 2>&1 && { installed=1; break; }
      fi
      log "第${i}次下载失败，10秒后重试…"
      sleep 10
    done
    rm -f /tmp/chrome.deb
  fi
  if [ "$installed" = 0 ]; then
    say "Chrome 未能安装（离线资产缺失+网络失败）→ 运行 olp-retry-deferred"
    exit 0
  fi
fi
if ! command -v google-chrome >/dev/null 2>&1 && [ ! -x /usr/bin/google-chrome ]; then
  say "Chrome 未安装 → PWA 推迟。配好梯子后运行: olp-retry-deferred"
  exit 0
fi
log "Chrome OK: $(google-chrome --version 2>/dev/null || true)"

# ---- GPU 栈：WebGPU(Vulkan ICD) + 视频硬解(VA-API) ----
# WebGPU 走 Vulkan；老 Intel(Broadwell+) 有 ANV，NVIDIA/AMD 由各自驱动提供
export DEBIAN_FRONTEND=noninteractive
apt-get install -y libvulkan1 mesa-vulkan-drivers vulkan-tools \
  i965-va-driver intel-media-va-driver vainfo >/dev/null 2>&1 || true
if command -v vulkaninfo >/dev/null 2>&1 && timeout 15 vulkaninfo >/dev/null 2>&1; then
  say "Vulkan ICD 就绪 → WebGPU 硬件后端可用"
else
  say "无硬件 Vulkan → WebGPU 自动落到软件后端（老集显正常现象）"
fi
VA=$(timeout 10 vainfo 2>/dev/null | grep -m1 'VA-API version' || true)
[ -n "$VA" ] && say "VA-API 硬解就绪（${VA##*version: }）" || say "VA-API 不可用（无硬解，纯软解）"

# ---- Chrome 统一启动器：WebGPU + GPU 调度优化参数（.desktop 全部指向它） ----
cat > /usr/local/bin/olp-chrome <<'EOF'
#!/bin/sh
# olp-kit Chrome 启动器（GPU 全开参数，普通 google-chrome 调用自动继承）
# - --enable-unsafe-webgpu: WebGPU API 全开（老版 Chrome 默认隐藏）
# - --ignore-gpu-blocklist: 不因显卡型号老而禁用硬件加速（老本核心诉求）
# - --enable-gpu-rasterization --enable-zero-copy: 光栅化/GPU上传走 GPU 调度
# - VaapiVideoDecodeLinuxGL: Linux VA-API 视频硬解（i965/intel-media 双驱动覆盖）
# - Vulkan 特性: ANGLE 用 Vulkan 后端供 WebGPU（失败自动回 GL，无副作用）
exec /usr/bin/google-chrome \
  --enable-unsafe-webgpu \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-zero-copy \
  --enable-features=Vulkan,VaapiVideoDecodeLinuxGL \
  "$@"
EOF
chmod +x /usr/local/bin/olp-chrome

# 用户/系统级 .desktop 全部改走 olp-chrome（PWA 启动器在下方生成时引用）
sed -i 's|Exec=/usr/bin/google-chrome|Exec=/usr/local/bin/olp-chrome|' \
  /usr/share/applications/google-chrome.desktop 2>/dev/null || true

# ---- Chrome 首次运行策略：不弹登录/同步引导 + 硬件加速强制开启 ----
mkdir -p /etc/opt/chrome/policies/managed
cat > /etc/opt/chrome/policies/managed/olp.json <<'EOF'
{
  "BrowserSignin": 0,
  "DisableFirstRunUI": true,
  "HideWebStoreIcon": true,
  "HardwareAccelerationModeEnabled": true,
  "WebRtcEventLogCollectionAllowed": false
}
EOF

# ---- 从 config.yaml 解析 PWA 清单并生成启动器 ----
APPS_DIR="$HOME_DIR/.local/share/applications"
mkdir -p "$APPS_DIR"

count=0
awk '
  /^pwa:/ { in_pwa=1; next }
  /^[^ \t]/ { in_pwa=0 }
  in_pwa && /^[ \t]*-[ \t]*name:/ {
    line=$0; sub(/^[ \t]*-[ \t]*name:[ \t]*/, "", line); name=line; next
  }
  in_pwa && /^[ \t]*name:/ {
    line=$0; sub(/^[ \t]*name:[ \t]*/, "", line); name=line; next
  }
  in_pwa && /^[ \t]*url:/ {
    line=$0; sub(/^[ \t]*url:[ \t]*/, "", line); url=line
    if (name != "" && url != "") { print name "\t" url; name="" }
  }
' "$CFG" 2>/dev/null | while IFS="$(printf '\t')" read -r name url; do
  [ -n "$name" ] && [ -n "$url" ] || continue
  count=$((count + 1))
  f="$APPS_DIR/pwa-$count.desktop"
  cat > "$f" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=$name
Comment=PWA 应用（olp-kit 生成）
Exec=/usr/local/bin/olp-chrome --app="$url" --class=Pwa$count
Terminal=false
Categories=Network;
EOF
  log "生成启动器: $name → $url"
done
# config.yaml 缺省时保底预置（Graphite：Rust 2D 设计，官方桌面版未发布以 PWA 预装）
if ! grep -q 'graphite.art' "$APPS_DIR"/pwa-*.desktop 2>/dev/null; then
  cat > "$APPS_DIR/pwa-graphite.desktop" <<'EOF'
[Desktop Entry]
Version=1.0
Type=Application
Name=Graphite
Comment=Rust 2D 设计（olp-kit 预装 PWA）
Exec=/usr/local/bin/olp-chrome --app=https://graphite.art --class=PwaGraphite
Terminal=false
Categories=Graphics;
EOF
  log "生成启动器: Graphite → https://graphite.art"
fi

# while 在子 shell 里跑，count 不回传；无妨——重新数一遍做日志
n=$(grep -l 'olp-kit 生成' "$APPS_DIR"/pwa-*.desktop 2>/dev/null | wc -l | tr -d ' ')
chown -R "$U":"$U" "$HOME_DIR/.local" 2>/dev/null || true
log "共生成 PWA 启动器: ${n:-0} 个"
exit 0
