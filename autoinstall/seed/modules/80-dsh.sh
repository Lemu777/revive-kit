#!/bin/sh
# 模块80：桌面版 DeepSeek Harness（已拍板预装）
# 双轨：config dsh.mode=deb 且有 desktop_url → 官方桌面包
#       默认 npm 轨：官方 Node 24 → npm i -g @deepseek-ai/dsh → dsh web 常驻 + Chrome 应用窗口
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[80-dsh] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

CFG=/root/olp/config.yaml
mode=$(awk '$1=="mode:"{print $2; exit}' "$CFG" 2>/dev/null || true)
[ -n "$mode" ] || mode=npm
durl=$(awk '$1=="desktop_url:"{print $2; exit}' "$CFG" 2>/dev/null || true)

# ---------- 轨道A：官方桌面包（将来官方发布 Linux 包后启用） ----------
if [ "$mode" = "deb" ] && [ -n "$durl" ]; then
  log "安装官方桌面包: $durl"
  ext="${durl##*.}"
  if [ "$ext" = "deb" ]; then
    curl -fL --max-time 600 -o /tmp/dsh.deb "$durl" || true
    apt-get install -y /tmp/dsh.deb >/dev/null 2>&1 || true
    rm -f /tmp/dsh.deb
  elif [ "$ext" = "AppImage" ]; then
    curl -fL --max-time 600 -o /opt/DeepSeekHarness.AppImage "$durl" && chmod +x /opt/DeepSeekHarness.AppImage || true
    cat > /usr/share/applications/dsh-desktop.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=DeepSeek Harness
Exec=/opt/DeepSeekHarness.AppImage
Terminal=false
Categories=Development;Utility;
EOF
  fi
  if command -v dsh >/dev/null 2>&1 || [ -x /opt/DeepSeekHarness.AppImage ]; then
    log "官方桌面包安装完成"
    exit 0
  fi
  log "桌面包安装失败，降级 npm 轨道"
fi

# ---------- 轨道B（默认）：npm 官方 CLI ----------
# Node 版本要求: ^24.22.3 || >=26.13.1（engines），系统自带 node 18 不满足
NODE_VER=24.22.3
node_ok=0
if command -v node >/dev/null 2>&1; then
  v=$(node -v 2>/dev/null | tr -d 'v')
  maj=${v%%.*}; rest=${v#*.}; min=${rest%%.*}
  case "$maj" in ''|*[!0-9]*) maj=0 ;; esac
  case "$min" in ''|*[!0-9]*) min=0 ;; esac
  if { [ "$maj" -eq 24 ] && [ "$min" -ge 22 ]; } || [ "$maj" -ge 26 ]; then
    # 排除 25.x（不在 engines 范围）
    if [ "$maj" -ne 25 ]; then node_ok=1; fi
  fi
fi

if [ "$node_ok" = 0 ]; then
  log "安装官方 Node v${NODE_VER}…"
  rm -f /tmp/node.tar.xz
  for base in https://npmmirror.com/mirrors/node https://nodejs.org/dist; do
    curl -fL --max-time 600 -o /tmp/node.tar.xz "$base/v$NODE_VER/node-v$NODE_VER-linux-x64.tar.xz" 2>/dev/null && break
  done
  if [ ! -s /tmp/node.tar.xz ]; then
    log "Node 下载失败 → DSH 跳过（联网后可手动重跑: sh /root/olp/modules/80-dsh.sh）"
    exit 0
  fi
  mkdir -p /opt/node
  tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1 || { log "Node 解压失败"; exit 0; }
  ln -sf /opt/node/bin/node /usr/local/bin/node
  ln -sf /opt/node/bin/npm /usr/local/bin/npm
  ln -sf /opt/node/bin/npx /usr/local/bin/npx
  rm -f /tmp/node.tar.xz
fi
log "node: $(node -v 2>/dev/null || echo '?')"

# 安装 DSH CLI
# 关键：该包所有已发布版本都是 prerelease（0.3.0-rc.x），npm 对裸包名按语义范围
# `*` 解析，而 `*` 不匹配 prerelease → 秒报 ETARGET；必须显式 @latest 标签。
# npmmirror 未同步此包（返回空版本）→ 只用官方源，并设超时防止长时间挂起。
if ! command -v dsh >/dev/null 2>&1; then
  log "npm 官方源安装 @deepseek-ai/dsh@latest…"
  npm install -g @deepseek-ai/dsh@latest --no-audit --no-fund \
    --fetch-retries=2 --fetch-timeout=60000 \
    --allow-scripts=@deepseek-ai/dsh-subprocess-local,koffi,node-pty,protobufjs \
    >/tmp/dsh-npm.log 2>&1 ||
    { log "npm 安装失败（详见 /tmp/dsh-npm.log）→ 配好网络后运行: olp-retry-deferred"; exit 0; }
fi
log "dsh: $(command -v dsh || echo 未找到)"

# ---------- 桌面化封装：官方图标 + 启动器 + 登录自启 + 应用菜单 + 桌面图标 ----------
# 官方图标（构建时从 DeepSeek Harness 应用包提取，随种子带入）
if [ -f "$ROOTD/icons/olp-dsh.png" ]; then
  mkdir -p /usr/share/pixmaps
  cp "$ROOTD/icons/olp-dsh.png" /usr/share/pixmaps/olp-dsh.png
fi

cat > /usr/local/bin/olp-dsh <<'EOF'
#!/bin/sh
# 桌面版 DeepSeek Harness：拉起 dsh web 服务，用 Chrome 应用窗口打开（独立窗口、无地址栏）
LOG="$HOME/.cache/olp-dsh-web.log"
mkdir -p "$HOME/.cache" "$HOME/.config"
if ! pgrep -f 'dsh/lib/bin.js' >/dev/null 2>&1; then
  nohup dsh web >"$LOG" 2>&1 &
  disown 2>/dev/null || true
fi
URL=""
for i in $(seq 1 90); do
  URL=$(grep -oE 'https?://(127\.0\.0\.1|localhost):[0-9]+' "$LOG" 2>/dev/null | head -1)
  [ -n "$URL" ] && break
  sleep 1
done
[ -n "$URL" ] || URL="http://127.0.0.1:55810"
exec google-chrome --app="$URL" --class=DshDesktop \
  --user-data-dir="$HOME/.config/chrome-dsh" >/dev/null 2>&1
EOF
chmod +x /usr/local/bin/olp-dsh

cat > /usr/share/applications/dsh-desktop.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=DeepSeek Harness
Comment=桌面版 DeepSeek Harness（olp-kit 预装）
Exec=/usr/local/bin/olp-dsh
Terminal=false
Categories=Development;Utility;
Icon=olp-dsh
EOF

cat > /etc/xdg/autostart/dsh-desktop.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=DeepSeek Harness
Comment=登录后自动打开
Exec=/usr/local/bin/olp-dsh
Terminal=false
Icon=olp-dsh
X-GNOME-Autostart-enabled=true
EOF

# ---- 桌面图标（硬需求：桌面上必须有 DeepSeek Harness 图标） ----
U="${OLP_USER:-olp}"
HOME_DIR=$(getent passwd "$U" | cut -d: -f6)
if [ -n "$HOME_DIR" ] && [ -d "$HOME_DIR" ]; then
  # 兼容中英文桌面目录名（xdg-user-dirs 本地化）
  DESKTOP_DIR=""
  for d in "$HOME_DIR/桌面" "$HOME_DIR/Desktop"; do
    if [ -d "$d" ]; then DESKTOP_DIR="$d"; break; fi
  done
  if [ -z "$DESKTOP_DIR" ]; then
    DESKTOP_DIR="$HOME_DIR/桌面"
    mkdir -p "$DESKTOP_DIR"
  fi
  cat > "$DESKTOP_DIR/DeepSeek Harness.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=DeepSeek Harness
Comment=桌面版 DeepSeek Harness（olp-kit 预装）
Exec=/usr/local/bin/olp-dsh
Terminal=false
Icon=olp-dsh
EOF
  chmod +x "$DESKTOP_DIR/DeepSeek Harness.desktop"
  # GNOME 系需要"受信任"标记；Xfce 不需要，失败无妨
  command -v gio >/dev/null 2>&1 &&
    gio set "$DESKTOP_DIR/DeepSeek Harness.desktop" metadata::trusted true 2>/dev/null || true
  chown -R "$U":"$U" "$DESKTOP_DIR" 2>/dev/null || true
  log "桌面图标已放置: $DESKTOP_DIR/DeepSeek Harness.desktop"
fi

log "done — 桌面图标 / 应用菜单「DeepSeek Harness」/ 登录自动打开"
exit 0
