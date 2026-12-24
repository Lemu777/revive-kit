#!/usr/bin/env bash
# 构建期资产预取：把首启需要的全部重资产在"做盘时"下载好，打进 ISO。
# 目标：目标机器开机后 0 网络依赖（梯子是可选能力，不是装机前提）。
# 每项 best-effort + 清单记录（assets/manifest.txt），拿不到的项首启才走网络推迟。
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
A="$ROOT/assets"
mkdir -p "$A/chrome" "$A/proxy" "$A/waydroid" "$A/themes" "$A/dsh"
MAN="$A/manifest.txt"
: > "$MAN"
log() { echo "[assets] $*" >&2; echo "[assets] $*" >> "$MAN"; }
# OLP_NO_NET=1: 纯缓存模式（跳过一切网络下载，仅用已有资产重建 ISO）
NET="${OLP_NO_NET:-0}"
[ "$NET" = "1" ] && log "纯缓存模式（OLP_NO_NET=1），跳过网络下载"
cand() { # $1=路径  → 有内容才参与
  [ -s "$1" ]
}

ok() { log "✅ $1"; }
fail() { log "❌ $1（首启将尝试在线/推迟）"; }

# ---------- 1. Chrome（dl.google.com，实测可达） ----------
CHROME="$A/chrome/google-chrome-stable_current_amd64.deb"
if [ ! -s "$CHROME" ]; then
  curl -fL --retry 3 --max-time 600 -o "$CHROME" \
    https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb 2>/dev/null || true
fi
[ -s "$CHROME" ] && ok "Chrome deb ($(du -h "$CHROME" | awk '{print $1}'))" || fail "Chrome deb"

# ---------- 2. Clash Verge Rev（github release，校验体积防 stub） ----------
VERGE="$A/proxy/clash-verge_amd64.deb"
verge_ok() { [ -s "$VERGE" ] && [ "$(stat -f%z "$VERGE" 2>/dev/null || stat -c%s "$VERGE")" -gt $((50 * 1024 * 1024)) ]; }
if ! verge_ok && [ "$NET" = "0" ]; then
  URL=$(curl -fsSL --max-time 20 https://api.github.com/repos/clash-verge-rev/clash-verge-rev/releases/latest 2>/dev/null \
        | grep -o 'https://[^"]*Clash\.Verge_[0-9.]*_amd64\.deb"' | head -1 | tr -d '"')
  [ -n "$URL" ] && curl -fL --retry 2 --max-time 900 -o "$VERGE" "$URL" 2>/dev/null || true
fi
verge_ok && ok "Clash Verge deb ($(du -h "$VERGE" | awk '{print $1}'))" || { rm -f "$VERGE"; fail "Clash Verge deb"; }

# ---------- 3. v2rayA（资产名 installer_debian_x64_*） ----------
V2A="$A/proxy/v2raya_amd64.deb"
if [ ! -s "$V2A" ] && [ "$NET" = "0" ]; then
  URL=$(curl -fsSL --max-time 20 https://api.github.com/repos/v2rayA/v2rayA/releases/latest 2>/dev/null \
        | grep -o 'https://[^"]*installer_debian_x64_[0-9.]*\.deb' | head -1)
  [ -n "$URL" ] && curl -fL --retry 2 --max-time 300 -o "$V2A" "$URL" 2>/dev/null || true
fi
[ -s "$V2A" ] && ok "v2rayA deb ($(du -h "$V2A" | awk '{print $1}'))" || fail "v2rayA deb"

# ---------- 4. Waydroid 客户端（清华 Debian 池，实测可达） ----------
WD="$A/waydroid/waydroid_all.deb"
if [ ! -s "$WD" ]; then
  curl -fL --retry 2 --max-time 120 -o "$WD" \
    "https://mirrors.tuna.tsinghua.edu.cn/debian/pool/main/w/waydroid/waydroid_1.6.3%2Bds-3_all.deb" 2>/dev/null || true
fi
[ -s "$WD" ] && ok "Waydroid 客户端 deb" || fail "Waydroid 客户端 deb"

# ---------- 5. Waydroid 安卓镜像（OTA 动态重定向，无法直链 → 首启在线 init，已文档化） ----------
log "注: 安卓镜像走 OTA 动态分发，无法做盘时直链抓取 → 首启 waydroid init 在线下载（约700MB）"

# ---------- 6. WhiteSur 主题全家桶（codeload 源码通道；默认分支 master/main 自适应） ----------
fetch_repo() { # $1=repo $2=save-name
  local F="$A/themes/$2.tar.gz"
  [ -s "$F" ] && return 0
  for b in master main; do
    if curl -fL --retry 3 --max-time 300 -o "$F" \
         "https://codeload.github.com/$1/tar.gz/refs/heads/$b" 2>/dev/null; then
      # 校验是 gzip 而非 404 HTML
      file "$F" | grep -qi 'gzip' && return 0
      rm -f "$F"
    fi
  done
  return 1
}
fetch_repo vinceliuice/WhiteSur-gtk-theme whitesur-gtk && ok "WhiteSur GTK 主题" || fail "WhiteSur GTK 主题"
fetch_repo vinceliuice/WhiteSur-icon-theme whitesur-icons && ok "WhiteSur 图标" || fail "WhiteSur 图标"
fetch_repo vinceliuice/WhiteSur-cursors whitesur-cursors && ok "WhiteSur 光标" || fail "WhiteSur 光标"

# ---------- 6.5 Wine 12（WineHQ 官方 APT 仓库离线包，解析 Packages 索引取最新 devel） ----------
WINE_DIR="$A/wine"
mkdir -p "$WINE_DIR"
if [ ! -s "$WINE_DIR/.done" ]; then
  PKGS=$(curl -fsSL --max-time 60 "https://dl.winehq.org/wine-builds/ubuntu/dists/noble/main/binary-amd64/Packages" 2>/dev/null)
  if [ -n "$PKGS" ]; then
    # 从 Packages 索引抓最新 wine-devel 系列文件名（i386 包在 i386 目录，此处只取 amd64 可装的；
    # wine-devel-i386 从 i386 目录单独抓）
    for pkg in winehq-devel wine-devel wine-devel-amd64; do
      FN=$(printf '%s' "$PKGS" | awk -v p="^Package: $pkg\$" '
        $0 ~ p {inf=1} inf && /^Filename:/ {sub(/^Filename: /,""); print; exit}')
      [ -n "$FN" ] || continue
      URL="https://dl.winehq.org/wine-builds/ubuntu/$FN"
      curl -fL --retry 2 --max-time 600 -o "$WINE_DIR/$(basename "$FN")" "$URL" 2>/dev/null && \
        log "✅ Wine $(basename "$FN")" || log "❌ Wine $(basename "$FN")"
    done
    # i386 包
    PKGS32=$(curl -fsSL --max-time 60 "https://dl.winehq.org/wine-builds/ubuntu/dists/noble/main/binary-i386/Packages" 2>/dev/null)
    FN=$(printf '%s' "$PKGS32" | awk '/^Package: wine-devel-i386$/{inf=1} inf && /^Filename:/{sub(/^Filename: /,""); print; exit}')
    [ -n "$FN" ] && curl -fL --retry 2 --max-time 600 -o "$WINE_DIR/$(basename "$FN")" \
      "https://dl.winehq.org/wine-builds/ubuntu/$FN" 2>/dev/null && log "✅ Wine wine-devel-i386"
    [ -n "$(ls "$WINE_DIR"/*.deb 2>/dev/null)" ] && touch "$WINE_DIR/.done"
  fi
fi
[ -s "$WINE_DIR/.done" ] && ok "Wine 12 devel 离线包就绪 ($(du -sh "$WINE_DIR" | awk '{print $1}'))" || log "注: Wine 离线包未抓全 → 首启用 WineHQ 源在线装"

# ---------- 7. Node 24（npmmirror，实测可达） ----------
NODE="$A/dsh/node-v24.22.3-linux-x64.tar.xz"
if [ ! -s "$NODE" ]; then
  curl -fL --retry 3 --max-time 600 -o "$NODE" \
    https://cdn.npmmirror.com/binaries/node/v24.22.3/node-v24.22.3-linux-x64.tar.xz 2>/dev/null || \
  curl -fL --retry 3 --max-time 600 -o "$NODE" \
    https://nodejs.org/dist/v24.22.3/node-v24.22.3-linux-x64.tar.xz 2>/dev/null || true
fi
[ -s "$NODE" ] && ok "Node v24.22.3 ($(du -h "$NODE" | awk '{print $1}'))" || fail "Node"

# ---------- 8. DeepSeek Harness（npm 官方源装到独立前缀再打包，实测8分钟） ----------
DSH="$A/dsh/dsh-global.tar.gz"
if [ ! -s "$DSH" ] && [ -s "$NODE" ]; then
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/olp-dsh.XXXXXX")
  if command -v npm >/dev/null 2>&1; then
    npm install -g --prefix "$TMP/prefix" @deepseek-ai/dsh@latest \
      --no-audit --no-fund --fetch-retries=2 --fetch-timeout=60000 \
      --allow-scripts=@deepseek-ai/dsh-subprocess-local,koffi,node-pty,protobufjs \
      >"$TMP/npm.log" 2>&1 || true
  fi
  if [ -x "$TMP/prefix/bin/dsh" ]; then
    tar -czf "$DSH" -C "$TMP/prefix" . && ok "DeepSeek Harness 全量前缀 ($(du -h "$DSH" | awk '{print $1}'))"
  else
    fail "DeepSeek Harness（npm 前缀打包失败，见 $TMP/npm.log）"
  fi
  rm -rf "$TMP"
fi
[ -s "$DSH" ] && ok "DSH 已就绪" || true

# ---------- 汇总 ----------
log "---- 资产清单汇总 ----"
du -sh "$A" 2>/dev/null | awk '{print "[assets] 总计: " $1}' >> "$MAN"
cat "$MAN"
echo "$A"
