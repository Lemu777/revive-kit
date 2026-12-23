#!/bin/sh
# 模块30：梯子客户端（Clash Verge Rev / v2rayA，自动容错互备）+ 订阅落盘
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[30-proxy] $*"; echo "[30-proxy] $*" > /dev/ttyS0 2>/dev/null || true; }

CFG=/root/olp/config.yaml
U="${OLP_USER:-olp}"
HOME_DIR=$(getent passwd "$U" | cut -d: -f6)
[ -n "$HOME_DIR" ] || HOME_DIR="/home/$U"

client=$(awk '$1=="client:"{print $2; exit}' "$CFG" 2>/dev/null || true)
[ -n "$client" ] || client=auto
sub=$(awk '$1=="subscription:"{print $2; exit}' "$CFG" 2>/dev/null || true)

# auto：内存 <=2GB 用最省资源的 v2rayA，否则 Clash Verge Rev（已拍板首选）
if [ "$client" = "auto" ]; then
  ram_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo)
  if [ "$ram_kb" -le 2097152 ]; then client=v2raya; else client=clash-verge; fi
fi
log "选择客户端: ${client}（梯子为可选能力，安装失败不影响系统其他功能）"

install_verge() {
  log "安装 Clash Verge Rev…"
  # 离线优先：构建时打进 ISO 的 deb
  for deb in /root/olp/assets/proxy/clash-verge*.deb; do
    if [ -s "$deb" ]; then
      dpkg -i "$deb" >/dev/null 2>&1 && return 0
      apt-get install -f -y >/dev/null 2>&1 || true
      dpkg -i "$deb" >/dev/null 2>&1 && return 0
      break
    fi
  done
  # 在线兜底（GitHub release）
  url=""
  for i in 1 2 3; do
    url=$(curl -fsSL --max-time 20 https://api.github.com/repos/clash-verge-rev/clash-verge-rev/releases/latest 2>/dev/null \
          | grep -o 'https://[^"]*Clash\.Verge_[0-9.]*_amd64\.deb' | head -1)
    [ -n "$url" ] && break
    sleep 5
  done
  [ -n "$url" ] || { log "Verge 获取失败"; return 1; }
  curl -fL --retry 2 --max-time 300 -o /tmp/verge.deb "$url" || { log "Verge deb 下载失败"; return 1; }
  apt-get install -y /tmp/verge.deb >/dev/null 2>&1 && return 0
  apt-get install -f -y >/dev/null 2>&1 || true
  apt-get install -y /tmp/verge.deb >/dev/null 2>&1
}

install_v2raya() {
  log "安装 v2rayA…"
  # 离线优先
  for deb in /root/olp/assets/proxy/v2raya*.deb; do
    if [ -s "$deb" ]; then
      dpkg -i "$deb" >/dev/null 2>&1 && { systemctl enable --now v2raya 2>/dev/null || true; return 0; }
      break
    fi
  done
  curl -fsSL --max-time 30 https://apt.v2raya.org/key.pub 2>/dev/null \
    | gpg --dearmor -o /usr/share/keyrings/v2raya-archive-keyring.gpg 2>/dev/null || return 1
  echo "deb [signed-by=/usr/share/keyrings/v2raya-archive-keyring.gpg] https://apt.v2raya.org/ stable main" \
    > /etc/apt/sources.list.d/v2raya.list
  apt-get update >/dev/null 2>&1 || return 1
  apt-get install -y v2raya >/dev/null 2>&1 || return 1
  systemctl enable --now v2raya 2>/dev/null || true
  return 0
}

ok=0
case "$client" in
  clash-verge) install_verge && ok=1 || { log "Verge 失败 → 降级 v2rayA"; install_v2raya && ok=1; } ;;
  v2raya)      install_v2raya && ok=1 || { log "v2rayA 失败 → 降级 Verge"; install_verge && ok=1; } ;;
esac
if [ "$ok" = 1 ]; then
  log "代理客户端安装完成"
else
  log "警告: 两个客户端都装失败（GitHub/v2raya 源网络原因）→ 配好网络后运行: olp-retry-deferred"
fi

# 订阅链接落盘到用户桌面（Phase 2 将实现自动导入）
if [ -n "$sub" ]; then
  for dir in "$HOME_DIR/桌面" "$HOME_DIR/Desktop"; do
    if [ -d "$dir" ]; then
      printf '%s\n' "$sub" > "$dir/梯子订阅.txt"
      chown "$U":"$U" "$dir/梯子订阅.txt" 2>/dev/null || true
      log "订阅已写入 $dir/梯子订阅.txt"
      break
    fi
  done
fi

# 若代理此刻已经可用（例如镜像环境预置），导出环境给后续模块
if curl -m 5 -sI -x http://127.0.0.1:7890 https://www.gstatic.com/generate_204 >/dev/null 2>&1; then
  cat > /var/lib/olp/proxy.env <<'EOF'
export http_proxy=http://127.0.0.1:7890
export https_proxy=http://127.0.0.1:7890
export all_proxy=socks5://127.0.0.1:7891
EOF
  log "检测到可用代理，已导出 proxy.env"
fi

log "done"
exit 0
