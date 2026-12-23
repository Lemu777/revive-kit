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
  log "下载 Google Chrome（最多3次）…"
  ok=0
  for i in 1 2 3; do
    if curl -fL --retry 2 --connect-timeout 15 --max-time 300 \
         -o /tmp/chrome.deb https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb; then
      apt-get install -y /tmp/chrome.deb >/dev/null 2>&1 && { ok=1; break; }
      apt-get install -f -y >/dev/null 2>&1 || true
      apt-get install -y /tmp/chrome.deb >/dev/null 2>&1 && { ok=1; break; }
    fi
    log "第${i}次下载失败，10秒后重试…"
    sleep 10
  done
  rm -f /tmp/chrome.deb
  if [ "$ok" = 0 ]; then
    say "Chrome 下载失败（网络原因）→ PWA 推迟。配好梯子后运行: olp-retry-deferred"
    exit 0
  fi
fi
if ! command -v google-chrome >/dev/null 2>&1 && [ ! -x /usr/bin/google-chrome ]; then
  say "Chrome 未安装 → PWA 推迟。配好梯子后运行: olp-retry-deferred"
  exit 0
fi
log "Chrome OK: $(google-chrome --version 2>/dev/null || true)"

# Chrome 首次运行策略：不弹登录/同步引导
mkdir -p /etc/opt/chrome/policies/managed
cat > /etc/opt/chrome/policies/managed/olp.json <<'EOF'
{
  "BrowserSignin": 0,
  "DisableFirstRunUI": true,
  "HideWebStoreIcon": true,
  "PasswordManagerEnabled": true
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
Exec=/usr/bin/google-chrome --app="$url" --class=Pwa$count
Terminal=false
Categories=Network;
EOF
  log "生成启动器: $name → $url"
done

# while 在子 shell 里跑，count 不回传；无妨——重新数一遍做日志
n=$(grep -l 'olp-kit 生成' "$APPS_DIR"/pwa-*.desktop 2>/dev/null | wc -l | tr -d ' ')
chown -R "$U":"$U" "$HOME_DIR/.local" 2>/dev/null || true
log "共生成 PWA 启动器: ${n:-0} 个"
exit 0
