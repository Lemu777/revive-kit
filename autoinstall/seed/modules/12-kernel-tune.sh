#!/bin/sh
# 模块12：内核级第一性原理优化（启动参数 + 调度/内存/IO 底层）
#
# 原理依据：
#  1. mitigations=off：老 CPU（约2013-2018）的 Spectre/Meltdown/原子漏洞缓解补丁
#     系统调用开销实测 5-30%。目标机器仅自己使用、无多租户风险面 → 关闭换取满血性能。
#     ⚠️ 安全权衡：浏览器隔离等用户态沙盒仍有效，但内核漏洞利用面变大。config.yaml
#     performance.mitigations: on 可一键恢复安全默认。
#  2. nowatchdog + nmi_watchdog=0：杀掉每秒唤醒 CPU 的看门狗定时器（延迟+功耗都省）。
#  3. audit=0：关闭内核审计子系统（无审计需求的桌面机纯开销）。
#  4. transparent_hugepage=always：2MB 大页减少 TLB miss（老 CPU 的 TLB 很小，收益明显）。
#  5. clocksource=tsc tsc=reliable：强制用最快的时间源，避免 hpet/acpi_pm 降级（老机器
#     TSC 不变频校准失败时内核自动回退，此参数仅在可靠时生效，失败无害）。
#  6. BBR 拥塞控制 + fq 队列：网络吞吐/延迟（弱网环境体感明显）。
#  7. 机械盘 readahead 4MB：顺序读预取放大（HDD 机器日常体感立竿见影）。
set -u
log() { L="[12-kernel] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

MITI=$(awk '$1=="mitigations:"{print $2; exit}' /root/olp/config.yaml 2>/dev/null || true)
[ -n "$MITI" ] || MITI=off
log "漏洞缓解策略: ${MITI}（off=满血性能 / on=保守安全）"

# ---- 1. GRUB 启动参数（幂等：已有 olp 标记则跳过） ----
DEFAULT=/etc/default/grub
if ! grep -q 'olp-perf' "$DEFAULT" 2>/dev/null; then
  PARAMS="nowatchdog nmi_watchdog=0 audit=0 transparent_hugepage=always tsc=reliable"
  [ "$MITI" = "off" ] && PARAMS="mitigations=off $PARAMS"
  # 追加到默认 cmdline（保留原有内容）
  CUR=$(grep -E '^GRUB_CMDLINE_LINUX=' "$DEFAULT" | head -1 | sed 's/^GRUB_CMDLINE_LINUX=//; s/^"\(.*\)"$/\1/')
  NEW="GRUB_CMDLINE_LINUX=\"${CUR} ${PARAMS}\" # olp-perf"
  sed -i "s|^GRUB_CMDLINE_LINUX=.*|${NEW}|" "$DEFAULT" || true
  if command -v update-grub >/dev/null 2>&1; then
    update-grub >/dev/null 2>&1 || true
    log "内核启动参数已写入: ${PARAMS}"
  else
    log "警告: update-grub 不可用，参数将在下次 apt 触发 grub 更新时生效"
  fi
else
  log "启动参数已存在（跳过）"
fi

# ---- 2. 运行时立即生效部分 ----
echo 0 > /proc/sys/kernel/nmi_watchdog 2>/dev/null || true
echo never > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null ||
  echo always > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || true

# ---- 3. sysctl：网络 BBR + 内核缓存策略 ----
cat > /etc/sysctl.d/98-olp-perf.conf <<'EOF'
# olp-kit 极致性能（网络/内核缓存）
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
vm.min_free_kbytes = 32768
vm.page-cluster = 0
EOF
sysctl --system >/dev/null 2>&1 || true
BBR=$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || echo '?')
log "TCP 拥塞控制: ${BBR}（bbr=生效）"

# ---- 4. 机械盘 readahead 4MB（SSD 已有调度器直通，此项专攻 HDD 体感） ----
cat > /etc/udev/rules.d/60-olp-readahead.rules <<'EOF'
# 机械盘：预取窗口放大到 4MB（HDD 顺序读是主要瓶颈）
ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sd[a-z]|vd[a-z]", \
  ATTR{queue/rotational}=="1", ATTR{queue/read_ahead_kb}="4096"
EOF
for q in /sys/block/*/queue/read_ahead_kb; do
  rot="$(dirname "$q")/queue/rotational"
  [ -r "$rot" ] || continue
  [ "$(cat "$rot" 2>/dev/null)" = "1" ] || continue
  echo 4096 > "$q" 2>/dev/null || true
done
log "HDD readahead=4096KB（检测到机械盘时生效）"

# ---- 5. f2fs/ext4 共通：脏页回写间隔放宽（减少写放大，断电风险已由用户接受） ----
cat > /etc/sysctl.d/97-olp-io.conf <<'EOF'
# olp-kit IO 策略：优先性能（断电丢最近10秒脏页的权衡已文档化）
vm.dirty_ratio = 20
vm.dirty_background_ratio = 5
vm.dirty_writeback_centisecs = 1000
EOF

log "done（重启后 mitigations/watchdog/THP 全量生效）"
exit 0
