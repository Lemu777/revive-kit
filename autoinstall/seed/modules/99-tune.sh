#!/bin/sh
# 模块99：低配调优（ZRAM / swappiness / TRIM / 关冗余服务）+ 收尾清理
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[99-tune] $*"; }

RAM_KB=$(awk '/MemTotal/{print $2}' /proc/meminfo)
log "内存: $((RAM_KB / 1024))MB"

# ---- ZRAM 压缩交换（2G/4G 机器体感提升明显） ----
if ! systemctl list-unit-files 2>/dev/null | grep -q '^zram'; then
  cat > /usr/local/sbin/olp-zram.sh <<'EOF'
#!/bin/sh
modprobe zram num_devices=1 2>/dev/null || true
[ -e /sys/block/zram0/disksize ] || exit 1
[ "$(cat /sys/block/zram0/disksize)" != "0" ] && exit 0
MEM_KB=$(awk '/MemTotal/{print $2}' /proc/meminfo)
echo $((MEM_KB * 1024 / 2)) > /sys/block/zram0/disksize
mkswap /dev/zram0 >/dev/null 2>&1
swapon -p 100 /dev/zram0
EOF
  chmod +x /usr/local/sbin/olp-zram.sh
  cat > /etc/systemd/system/olp-zram.service <<'EOF'
[Unit]
Description=olp-kit ZRAM swap
Before=swap.target
ConditionPathExists=!/sys/block/zram0/disksize

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/olp-zram.sh
RemainAfterExit=yes

[Install]
WantedBy=swap.target
EOF
  systemctl enable olp-zram.service 2>/dev/null || true
  # 立即生效一次
  /usr/local/sbin/olp-zram.sh 2>/dev/null || true
  log "ZRAM 已启用（内存的一半，压缩交换）"
else
  systemctl enable --now zram-config 2>/dev/null || true
  log "ZRAM: 使用 zram-config"
fi

# ---- 内存调度参数 ----
if [ "$RAM_KB" -le 4194304 ]; then SWAPPY=100; else SWAPPY=60; fi
cat > /etc/sysctl.d/99-olp.conf <<EOF
vm.swappiness=$SWAPPY
vm.vfs_cache_pressure=50
vm.dirty_ratio=10
EOF
sysctl --system >/dev/null 2>&1 || true

# ---- TRIM（f2fs/ext4 discard 的兜底定时任务） ----
systemctl enable --now fstrim.timer 2>/dev/null || true

# ---- 关掉低配机上的冗余服务 ----
systemctl disable --now snapd.socket snapd.service snapd.seeded 2>/dev/null || true
apt-get purge -y snapd >/dev/null 2>&1 || true
systemctl disable --now ModemManager 2>/dev/null || true
systemctl disable --now cups-browsed 2>/dev/null || true

# ---- 一键补装助手（配好梯子后补齐被推迟的组件） ----
cat > /usr/local/bin/olp-retry-deferred <<'EOF'
#!/bin/sh
# olp-kit 一键补装：网络/梯子就绪后，重新执行被推迟的组件模块
# （Chrome/PWA、代理客户端、Waydroid 安卓镜像、DeepSeek Harness）
set -u
export DEBIAN_FRONTEND=noninteractive
echo "== olp-kit 组件补装 =="
for m in 21-macos-look.sh 30-proxy.sh 40-pwa.sh 50-wine.sh 60-android.sh 80-dsh.sh; do
  f="/root/olp/modules/$m"
  [ -f "$f" ] || continue
  echo "---- $m ----"
  sh "$f" || echo "（$m 仍有问题，详见 /var/log/olp/$m.log）"
done
echo "== 补装结束（重新登录后桌面图标即生效）=="
EOF
chmod +x /usr/local/bin/olp-retry-deferred
cat > /usr/share/applications/olp-retry.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=网络组件补装
Comment=配好梯子后点击，补齐 Chrome/代理/安卓/DSH（olp-kit）
Exec=xfce4-terminal -e "sudo sh /usr/local/bin/olp-retry-deferred; echo; read -p 按回车关闭"
Terminal=false
Categories=System;
EOF

# ---- 清理 ----
apt-get autoremove -y >/dev/null 2>&1 || true
apt-get clean || true

# ---- 打印最终状态摘要（进 journal） ----
{
  echo "=== olp-kit 状态摘要 ==="
  echo "根文件系统: $(df -Th / | tail -1)"
  echo "swap: $(swapon --show --noheadings 2>/dev/null | tr '\n' ' ')"
  echo "显卡: $(lspci 2>/dev/null | grep -Ei 'vga|3d' | head -2 | tr '\n' '; ')"
  echo "已装: $(command -v google-chrome >/dev/null && echo chrome) $(command -v dsh >/dev/null && echo dsh) $(command -v waydroid >/dev/null && echo waydroid) $(command -v wine >/dev/null && echo wine) $(command -v libreoffice >/dev/null && echo libreoffice)"
} 2>/dev/null

log "done"
exit 0
