#!/bin/sh
# 模块80：桌面版 DeepSeek Harness（已拍板预装）
# 双轨：config dsh.mode=deb 且有 desktop_url → 官方桌面包
#       默认 npm 轨：官方 Node 24 → npm i -g @deepseek-ai/dsh → dsh web 常驻 + Chrome 应用窗口
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[80-dsh] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

CFG=/root/olp/config.yaml
ROOTD=/root/olp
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

# ---------- 轨道B（默认）：离线优先（构建时打进 ISO 的 Node + DSH 全量前缀） ----------
ASSETS=/root/olp/assets/dsh
# 1) 离线路径：解开 Node + DSH 前缀到 /usr/local（0 网络、0 编译）
if [ -s "$ASSETS/node-v24.22.3-linux-x64.tar.xz" ] && [ -s "$ASSETS/dsh-global.tar.gz" ] &&
   ! command -v dsh >/dev/null 2>&1; then
  log "离线安装 Node + DeepSeek Harness…"
  tar -xJf "$ASSETS/node-v24.22.3-linux-x64.tar.xz" -C /opt/node --strip-components=1 2>/dev/null ||
    { mkdir -p /opt/node && tar -xJf "$ASSETS/node-v24.22.3-linux-x64.tar.xz" -C /opt/node --strip-components=1; }
  ln -sf /opt/node/bin/node /usr/local/bin/node
  ln -sf /opt/node/bin/npm /usr/local/bin/npm
  ln -sf /opt/node/bin/npx /usr/local/bin/npx
  # DSH 前缀整体展开（bin/dsh + lib/node_modules 全量）
  (cd /usr/local && tar -xzf "$ASSETS/dsh-global.tar.gz") || log "DSH 前缀展开失败"
  chmod +x /usr/local/bin/dsh 2>/dev/null || true
fi

# 2) 在线兜底：官方 Node 24 → npm 官方源（prerelease 必须显式 @latest）
if ! command -v dsh >/dev/null 2>&1 && ! [ -x /usr/local/bin/dsh ]; then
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
exec olp-chrome --app="$URL" --class=DshDesktop \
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
