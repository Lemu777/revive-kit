#!/bin/sh
# olp-kit 首启配置调度器（root 运行，由 olp-firstboot.service 拉起）
# 模块化：单个模块失败不阻塞整体；完成后写标记，下次开机不再运行
set -u
ROOTD=/root/olp
LOGDIR=/var/log/olp
MARK=/var/lib/olp/firstboot.done
mkdir -p "$LOGDIR" /var/lib/olp

log() { L="[olp-firstboot] $(date '+%F %T') $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }
[ -f "$MARK" ] && exit 0

# 目标用户（模块用 OLP_USER 定位 home 目录）
U=olp
if [ -f "$ROOTD/config.yaml" ]; then
  detected=$(awk '$1=="username:"{gsub(/["\047]/,"",$2); print $2; exit}' "$ROOTD/config.yaml" 2>/dev/null || true)
  [ -n "$detected" ] && U="$detected"
fi
export OLP_USER="$U"

# ---------- 等网络（最多 5 分钟；失败不阻塞，模块各自容错） ----------
log "等待网络…"
net_ok=0
i=0
while [ "$i" -lt 60 ]; do
  if curl -fsS -m 5 -o /dev/null http://archive.ubuntu.com/ubuntu/ 2>/dev/null ||
     curl -fsS -m 5 -o /dev/null https://mirrors.aliyun.com/ubuntu/ 2>/dev/null; then
    net_ok=1; break
  fi
  sleep 5
  i=$((i + 1))
done
if [ "$net_ok" = 1 ]; then log "网络就绪"; else log "网络未就绪，模块将各自容错"; fi

# 国内镜像加速（开源社区通用；写 sources.list.d 不动官方源结构）
if [ ! -f /etc/apt/sources.list.d/olp-mirror.conf ]; then
  cat > /etc/apt/sources.list.d/olp-mirror.conf <<'MIRROR' || true
# olp-kit: 若在国内网络可删除本文件恢复默认官方源
deb https://mirrors.aliyun.com/ubuntu/ noble main restricted universe multiverse
deb https://mirrors.aliyun.com/ubuntu/ noble-updates main restricted universe multiverse
deb https://mirrors.aliyun.com/ubuntu/ noble-security main restricted universe multiverse
MIRROR
fi

apt-get update -y || log "apt update 失败（继续）"

# ---------- 模块执行器 ----------
run() {
  f="$ROOTD/modules/$1"
  [ -f "$f" ] || { log "跳过（缺失）: $1"; return 0; }
  log "==== $1 ===="
  if sh "$f" >"$LOGDIR/$1.log" 2>&1; then
    log "$1 完成"
  else
    log "$1 出错但继续，详见 $LOGDIR/$1.log"
  fi
  # 代理环境由 30-proxy 写入，后续模块共享（export 生效于本 shell 及其子进程）
  [ -f /var/lib/olp/proxy.env ] && . /var/lib/olp/proxy.env
}

[ -f /var/lib/olp/proxy.env ] && . /var/lib/olp/proxy.env
run 10-hardware.sh     # CPU微码 + 独显驱动分支（保底亮屏）
run 11-performance.sh  # 性能拉满（governor/turbo/GPU 最高档；安全范围内取最大值）
run 12-kernel-tune.sh  # 内核级第一性原理优化（mitigations/watchdog/THP/BBR/readahead）
run 20-desktop.sh      # Xfce + 中文字体 + fcitx5 + lightdm
run 21-macos-look.sh   # WhiteSur 主题 + Plank Dock + 顶栏（macOS 风格）
run 22-input-macos.sh  # 滚轮/触控板 macOS 手感 + 三指手势（可一键切回 Windows 手感）
run 30-proxy.sh        # 梯子客户端（Clash Verge Rev / v2rayA）+ 订阅
run 40-pwa.sh          # Chrome + PWA 桌面启动器
run 50-wine.sh         # wine + winetricks
run 60-android.sh      # Waydroid
run 70-office.sh       # Weave-Office 办公套件（Rust，已剔除 LibreOffice）
run 80-dsh.sh          # 桌面版 DeepSeek Harness
run 99-tune.sh         # ZRAM/trim/自启精简 + 完成通知

# ---------- 完成前验收自检（结果打到串口，便于无头验收） ----------
HDIR=$(getent passwd "$U" 2>/dev/null | cut -d: -f6)
DESK=""
for d in "$HDIR/桌面" "$HDIR/Desktop"; do
  [ -d "$d" ] && DESK="$d" && break
done
MISS=""
command -v google-chrome >/dev/null 2>&1 || [ -x /usr/bin/google-chrome ] || MISS="$MISS chrome"
command -v dsh >/dev/null 2>&1 || MISS="$MISS dsh"
command -v weave >/dev/null 2>&1 || MISS="$MISS weave-office"
command -v wine >/dev/null 2>&1 || MISS="$MISS wine"
command -v waydroid >/dev/null 2>&1 || MISS="$MISS waydroid"
[ -f /usr/share/applications/dsh-desktop.desktop ] || MISS="$MISS dsh菜单"
DSHICON=N
if [ -n "$DESK" ] && [ -f "$DESK/DeepSeek Harness.desktop" ]; then DSHICON=Y; else MISS="$MISS DSH桌面图标"; fi
ROOTFS=$(awk '$2=="/"{print $3}' /proc/mounts 2>/dev/null || echo '?')
log "验收自检: 缺=[${MISS:-无}] DSH桌面图标=$DSHICON 根文件系统=$ROOTFS"

touch "$MARK"
log "首启配置全部完成"

# ---------- 完成通知（尽力而为） ----------
wall "olp-kit: 首次配置已完成，日志在 /var/log/olp/" 2>/dev/null || true
TXT=$(printf '首次配置完成！\n\n· 梯子订阅在桌面「梯子订阅」文件里\n· 日志: /var/log/olp/')
runuser -u "$U" -- env DISPLAY=:0 zenity --info --title="olp-kit" --text="$TXT" 2>/dev/null || true
exit 0
