#!/usr/bin/env bash
# QEMU 全链路冒烟测试：不插真机也能验证「U盘启动 → 自动安装 → 首启配置」
#
# 用法:
#   OLP_SMOKE=1 ./scripts/build_iso.sh --iso cache/xxx.iso   # 构建带串口日志的测试 ISO
#   ./tests/qemu_smoke.sh                                     # 跑测试（Ctrl+C 退出）
#
# 前置: brew install qemu   （Linux: sudo apt install qemu-system-x86 qemu-utils）
# 判定: 日志里出现 [olp-early] 说明种子分区+早期脚本链路通；
#       出现 [olp-firstboot] 说明整套无人值守安装+首启链路通。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ISO="${1:-$ROOT/build/olp-ubuntu-24.04-autoinstall.iso}"
DISK="$ROOT/build/smoke.qcow2"
LOG="$ROOT/build/smoke-serial.log"

[ -f "$ISO" ] || { echo "找不到 ISO: ${ISO}（先构建，建议 OLP_SMOKE=1）" >&2; exit 1; }
command -v qemu-system-x86_64 >/dev/null 2>&1 || {
  echo "缺 qemu：macOS: brew install qemu / Linux: sudo apt install qemu-system-x86" >&2; exit 1; }
command -v qemu-img >/dev/null 2>&1 || { echo "缺 qemu-img" >&2; exit 1; }

mkdir -p "$ROOT/build"
[ -f "$DISK" ] || qemu-img create -f qcow2 "$DISK" 20G >/dev/null
: > "$LOG"

echo "启动 QEMU（BIOS 模式，20G 虚拟盘，串口日志 → ${LOG}）"
echo "提示: 完整安装约 10-25 分钟；另开一个终端 tail -f \"$LOG\" 观察"
echo "验证点: grep -E 'olp-early|olp-firstboot' \"$LOG\""
echo "─────────────────────────────────────────────"

qemu-system-x86_64 \
  -machine q35 \
  -m 4096 -smp 2 \
  -drive file="$DISK",if=virtio,format=qcow2 \
  -cdrom "$ISO" \
  -boot d \
  -display none \
  -serial file:"$LOG" \
  -no-reboot

echo "─────────────────────────────────────────────"
if grep -q '\[olp-early\]' "$LOG" 2>/dev/null; then
  echo "✅ 种子分区 + early 脚本链路 OK"
else
  echo "⚠️  日志里没找到 [olp-early]，检查种子分区是否被安装器读到"
fi
if grep -q '\[olp-firstboot\]' "$LOG" 2>/dev/null; then
  echo "✅ 无人值守安装 + 首启配置链路 OK（全链路通过）"
else
  echo "ℹ️  尚未出现首启日志（安装可能还在进行，或需进桌面后才触发）"
fi
