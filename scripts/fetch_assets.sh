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

ok() { log "✅ $1"; }
fail() { log "❌ $1（首启将尝试在线/推迟）"; }

# ---------- 1. Chrome（dl.google.com，实测可达） ----------
CHROME="$A/chrome/google-chrome-stable_current_amd64.deb"
if [ ! -s "$CHROME" ]; then
  curl -fL --retry 3 --max-time 600 -o "$CHROME" \
    https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb 2>/dev/null || true
fi
[ -s "$CHROME" ] && ok "Chrome deb ($(du -h "$CHROME" | awk '{print $1}'))" || fail "Chrome deb"

# ---------- 2. Clash Verge Rev（github release，尽力而为） ----------
VERGE="$A/proxy/clash-verge_amd64.deb"
if [ ! -s "$VERGE" ]; then
  URL=$(curl -fsSL --max-time 20 https://api.github.com/repos/clash-verge-rev/clash-verge-rev/releases/latest 2>/dev/null \
        | grep -o 'https://[^"]*Clash\.Verge_[0-9.]*_amd64\.deb' | head -1)
  [ -n "$URL" ] && curl -fL --retry 2 --max-time 600 -o "$VERGE" "$URL" 2>/dev/null || true
fi
[ -s "$VERGE" ] && ok "Clash Verge deb ($(du -h "$VERGE" | awk '{print $1}'))" || fail "Clash Verge deb"

# ---------- 3. v2rayA + 内核（github release，尽力而为） ----------
V2A="$A/proxy/v2raya_amd64.deb"
if [ ! -s "$V2A" ]; then
  URL=$(curl -fsSL --max-time 20 https://api.github.com/repos/v2rayA/v2rayA/releases/latest 2>/dev/null \
        | grep -o 'https://[^"]*installer_debian_amd64\.deb' | head -1)
  [ -n "$URL" ] && curl -fL --retry 2 --max-time 300 -o "$V2A" "$URL" 2>/dev/null || true
fi
[ -s "$V2A" ] && ok "v2rayA deb" || fail "v2rayA deb"

# ---------- 4. Waydroid 客户端（清华 Debian 池，实测可达） ----------
WD="$A/waydroid/waydroid_all.deb"
if [ ! -s "$WD" ]; then
  curl -fL --retry 2 --max-time 120 -o "$WD" \
    "https://mirrors.tuna.tsinghua.edu.cn/debian/pool/main/w/waydroid/waydroid_1.6.3%2Bds-3_all.deb" 2>/dev/null || true
fi
[ -s "$WD" ] && ok "Waydroid 客户端 deb" || fail "Waydroid 客户端 deb"

# ---------- 5. Waydroid 安卓镜像（sourceforge OTA，尽力而为，约700MB） ----------
for img in system vendor; do
  F="$A/waydroid/${img}.img"
  if [ ! -s "$F" ]; then
    # 官方 lineage 镜像（x86_64 vanilla）；镜像地址随版本变化，取当前官方链接
    curl -fL --retry 2 --max-time 1800 -o "$F" \
      "https://downloads.sourceforge.net/project/waydroid/images/system/lineage/waydroid_x86_64/${img}.img" 2>/dev/null || true
    # 校验疑似 HTML 报错页
    [ -s "$F" ] && file "$F" | grep -qi 'html\|text' && rm -f "$F"
  fi
  [ -s "$F" ] && ok "安卓 ${img}.img ($(du -h "$F" | awk '{print $1}'))" || fail "安卓 ${img}.img"
done

# ---------- 6. WhiteSur 主题全家桶（codeload 源码通道，实测可达） ----------
fetch_repo() { # $1=repo $2=save-name
  local F="$A/themes/$2.tar.gz"
  [ -s "$F" ] && return 0
  curl -fL --retry 3 --max-time 300 -o "$F" \
    "https://codeload.github.com/$1/tar.gz/refs/heads/main" 2>/dev/null || return 1
}
fetch_repo vinceliuice/WhiteSur-gtk-theme whitesur-gtk && ok "WhiteSur GTK 主题" || fail "WhiteSur GTK 主题"
fetch_repo vinceliuice/WhiteSur-icon-theme whitesur-icons && ok "WhiteSur 图标" || fail "WhiteSur 图标"
fetch_repo vinceliuice/WhiteSur-cursors whitesur-cursors && ok "WhiteSur 光标" || fail "WhiteSur 光标"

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
