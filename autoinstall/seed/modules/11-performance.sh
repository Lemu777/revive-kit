#!/bin/sh
# 模块11：极致性能模式（老笔记本不在乎续航，功耗换性能）
#
# 安全边界（"保证安全"的前提）：
#   1. 只写 sysfs/驱动暴露的接口——固件和内核会把值夹在硬件验证过的范围内，
#      写不进去就失败，天然不可能越过硬件上限；
#   2. 绝不碰电压、倍频 MSR、BIOS 设置（笔记本这些本来也锁死，动了有烧机风险）；
#   3. 温度保护链完整保留：thermald + ACPI trip points + 内核 thermal + 硬件 Tjmax 自降频；
#   4. 本脚本由 olp-performance.service 开机自动重放（幂等，可反复执行）。
set -u
log() { echo "[11-performance] $*"; }

# ---------- 0. 自动探测报告（先记录原状，装完可对比） ----------
mkdir -p /var/log/olp
{
  echo "===== olp 性能探测 $(date '+%F %T') ====="
  echo "CPU: $(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null)"
  echo "核心: $(nproc 2>/dev/null)  内存: $(( $(awk '/MemTotal/{print $2}' /proc/meminfo) / 1024 ))MB"
  echo "GPU: $(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display' | head -3 | tr '\n' ';')"
  echo "--- 调整前 ---"
  g0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo '?')
  f0=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo '?')
  echo "governor=$g0  cpu0频率=${f0}kHz"
  [ -r /sys/devices/system/cpu/intel_pstate/no_turbo ] && \
    echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
} >> /var/log/olp/perf-report.txt 2>/dev/null || true

# ---------- 1. CPU 调度器钉死 performance（永不降频） ----------
applied=0
for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
  [ -w "$g" ] || continue
  if echo performance > "$g" 2>/dev/null; then applied=$((applied + 1)); fi
done
log "governor=performance: $applied 个核心"

# 频率上限放开到硬件最大值（scaling_max_freq ← cpuinfo_max_freq）
n_max=0
for m in /sys/devices/system/cpu/cpu*/cpufreq/scaling_max_freq; do
  [ -w "$m" ] || continue
  src=$(echo "$m" | sed 's/scaling_max_freq/cpuinfo_max_freq/')
  [ -r "$src" ] || continue
  if cat "$src" > "$m" 2>/dev/null; then n_max=$((n_max + 1)); fi
done
log "频率上限→硬件最大: $n_max 个核心"

# 能效偏好(EPP)拉到 performance：HWP 机型忽略省电预算
for e in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
  [ -w "$e" ] && echo performance > "$e" 2>/dev/null || true
done

# ---------- 2. Turbo/睿频 强制开启 ----------
if [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ]; then
  echo 0 > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null && log "Intel Turbo=ON"
fi
if [ -w /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost ]; then
  echo 1 > /sys/devices/system/cpu/intel_pstate/hwp_dynamic_boost 2>/dev/null || true
fi
if [ -w /sys/devices/system/cpu/cpufreq/boost ]; then
  echo 1 > /sys/devices/system/cpu/cpufreq/boost 2>/dev/null && log "cpufreq boost=ON"
fi

# ---------- 3. 深度 C-state 关闭（牺牲功耗换响应延迟与持续性能） ----------
# 只关 index>=2 的深睡状态，保留 C1 空转，避免启动/唤醒异常
deep=0
for f in /sys/devices/system/cpu/cpu*/cpuidle/state*/disable; do
  [ -w "$f" ] || continue
  idx=$(echo "$f" | sed -n 's|.*/state\([0-9][0-9]*\)/disable|\1|p')
  [ -n "$idx" ] || continue
  [ "$idx" -ge 2 ] 2>/dev/null || continue
  if echo 1 > "$f" 2>/dev/null; then deep=$((deep + 1)); fi
done
log "禁用深度 C-state: $deep 个状态（功耗↑ 延迟↓）"

# ---------- 4. GPU 顶格 ----------
# AMD（amdgpu / 老 radeon）：强制最高性能档（驱动只接受自己列出的档位）
for f in /sys/class/drm/card*/device/power_dpm_force_performance_level; do
  [ -w "$f" ] || continue
  echo high > "$f" 2>/dev/null && log "GPU DPM=high: $(dirname "$f" | sed 's|.*/device/||')" || true
done
# Intel iGPU：最小频率顶到当前最大值（内核只接受频率表内的值）
for f in /sys/class/drm/card*/gt_max_freq_mhz; do
  [ -r "$f" ] || continue
  mx=$(cat "$f" 2>/dev/null || true)
  minf="$(dirname "$f")/gt_min_freq_mhz"
  [ -n "$mx" ] && [ -w "$minf" ] || continue
  echo "$mx" > "$minf" 2>/dev/null && log "Intel iGPU 最小频率→${mx}MHz" || true
done
# NVIDIA 专有驱动：persistence 常驻（现在就能开）
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi -pm 1 >/dev/null 2>&1 && log "NVIDIA persistence=ON" || true
fi
# NVIDIA PowerMizer「优先最高性能」需要 X，登录时由 autostart 应用
if [ ! -f /etc/xdg/autostart/olp-gpu-perf.desktop ]; then
  cat > /etc/xdg/autostart/olp-gpu-perf.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=olp GPU max performance
Comment=olp-kit: NVIDIA PowerMizer 最高性能
Exec=/bin/sh -c 'nvidia-settings -a GPUPowerMizerMode=1 >/dev/null 2>&1 || true'
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
fi

# ---------- 4b. 真·轻量超频（一律以"芯片自己声明的上限"为界，绝不用我们编的数） ----------
# AMDGPU overdrive：核心/显存频率顶到 VBIOS OD_RANGE 声明的最高值
for od in /sys/class/drm/card*/device/pp_od_clk_voltage; do
  [ -r "$od" ] && [ -w "$od" ] || continue
  smax=$(awk '/OD_RANGE/{f=1;next} f&&/SCLK/{gsub(/Mhz/,"",$3);print $3;exit}' "$od" 2>/dev/null)
  mmax=$(awk '/OD_RANGE/{f=1;next} f&&/MCLK/{gsub(/Mhz/,"",$3);print $3;exit}' "$od" 2>/dev/null)
  ok=0
  if [ -n "$smax" ]; then echo "s 0 $smax" > "$od" 2>/dev/null && ok=1; fi
  if [ -n "$mmax" ]; then echo "m 0 $mmax" > "$od" 2>/dev/null && ok=1; fi
  echo c > "$od" 2>/dev/null || true
  [ "$ok" = 1 ] && log "AMDGPU 频率顶格: SCLK→${smax}MHz MCLK→${mmax}MHz（取自显卡 OD 上限表）"
done

# 功耗墙放开到芯片声明的最大值（Intel RAPL PL1/PL2、AMD GPU power1_cap）
n_rapl=0
for c in /sys/class/powercap/intel-rapl*/constraint_*_max_power_uw; do
  [ -r "$c" ] || continue
  tgt=$(echo "$c" | sed 's/_max_power_uw/_power_limit_uw/')
  [ -w "$tgt" ] || continue
  if cat "$c" > "$tgt" 2>/dev/null; then n_rapl=$((n_rapl + 1)); fi
done
[ "$n_rapl" -gt 0 ] && log "CPU 功耗墙→芯片最大值: $n_rapl 项"
for p in /sys/class/drm/card*/device/hwmon/*/power1_cap_max; do
  [ -r "$p" ] || continue
  tgt="$(dirname "$p")/power1_cap"
  [ -w "$tgt" ] || continue
  cat "$p" > "$tgt" 2>/dev/null && log "GPU 功耗墙→最大值" || true
done

# NVIDIA：尝试锁到显卡最高频率（部分老卡不支持该命令，失败无妨）
if command -v nvidia-smi >/dev/null 2>&1; then
  mx=$(nvidia-smi --query-gpu=clocks.max.gr --format=csv,noheader 2>/dev/null | head -1 | tr -dc '0-9')
  if [ -n "$mx" ]; then
    nvidia-smi -lgc "$mx","$mx" >/dev/null 2>&1 && log "NVIDIA 锁最高频率: ${mx}MHz" || true
  fi
fi

# PCIe 关低功耗状态（延迟↓ 功耗↑——本项目明确选性能）
if [ -w /sys/module/pcie_aspm/parameters/policy ]; then
  echo performance > /sys/module/pcie_aspm/parameters/policy 2>/dev/null && log "PCIe ASPM=performance"
fi

# ---------- 5. SSD 调度器直通（none，最少开销） ----------
for q in /sys/block/*/queue/scheduler; do
  [ -w "$q" ] || continue
  rot="$(dirname "$q")/rotational"
  [ -r "$rot" ] && [ "$(cat "$rot" 2>/dev/null)" = "0" ] || continue
  grep -q '\bnone\b' "$q" 2>/dev/null || continue
  echo none > "$q" 2>/dev/null || true
done

# ---------- 6. 持久化：开机自动重放本脚本 ----------
if [ ! -f /etc/systemd/system/olp-performance.service ]; then
  cat > /etc/systemd/system/olp-performance.service <<'EOF'
[Unit]
Description=olp-kit extreme performance (governor/turbo/C-state/GPU)
After=multi-user.target
ConditionPathExists=/root/olp/modules/11-performance.sh

[Service]
Type=oneshot
ExecStart=/bin/sh /root/olp/modules/11-performance.sh
RemainAfterExit=yes
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable olp-performance.service 2>/dev/null || true
fi

# ---------- 7. 温度基线记录（只记录，不干预——安全阀都在） ----------
{
  echo "=== 温度快照（性能拉满后的基线，供日后对比） ==="
  for t in /sys/class/thermal/thermal_zone*/temp; do
    [ -r "$t" ] || continue
    printf '%s: %s°C\n' "$(cat "$(dirname "$t")/type" 2>/dev/null)" \
      "$(awk '{printf "%.0f", $1/1000}' "$t" 2>/dev/null)"
  done
} >> /var/log/olp/perf-thermal.log 2>/dev/null || true

# ---------- 7b. 调整后状态写入探测报告 ----------
{
  echo "--- 调整后 ---"
  echo "governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo '?')"
  echo "cpu0频率=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo '?')kHz"
  [ -r /sys/devices/system/cpu/intel_pstate/no_turbo ] && \
    echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
  echo "===================================="
} >> /var/log/olp/perf-report.txt 2>/dev/null || true

log "极致性能模式生效（安全阀未动：thermald / ACPI / Tjmax）"
exit 0
