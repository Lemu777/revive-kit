#!/usr/bin/env bash
# olp-kit 主入口：环境自检 → 下载 ISO → 构建自动安装盘 → 写入 U 盘
# 用法：
#   ./prepare_usb.sh                      # 交互（缺 config.yaml 时用默认值）
#   ./prepare_usb.sh --config config.yaml
#   ./prepare_usb.sh --iso /path/iso      # 用已有 ISO 跳过下载
#   ./prepare_usb.sh --disk /dev/disk4    # 指定目标盘（仍会要求二次确认）
#   ./prepare_usb.sh --no-write           # 只构建 ISO 不写盘
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
CONFIG="$ROOT/config.yaml"
ISO_ARG=""
DISK_ARG=""
DO_WRITE=1

while [ $# -gt 0 ]; do
  case "$1" in
    --config) CONFIG="$2"; shift 2 ;;
    --iso)    ISO_ARG="$2"; shift 2 ;;
    --disk)   DISK_ARG="$2"; shift 2 ;;
    --no-write) DO_WRITE=0; shift ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数: $1（-h 查看用法）" >&2; exit 2 ;;
  esac
done

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

step "1/4 环境自检"
"$ROOT/scripts/check_env.sh"

step "2/4 获取 Ubuntu 24.04 服务器 ISO"
if [ -n "$ISO_ARG" ]; then
  ISO="$ISO_ARG"
  [ -f "$ISO" ] || { echo "指定的 ISO 不存在: $ISO" >&2; exit 1; }
  echo "使用已有 ISO: $ISO"
else
  ISO="$("$ROOT/scripts/download.sh")"
fi

step "3/4 构建自动安装 ISO（注入无人值守配置 + 首启脚本）"
"$ROOT/scripts/build_iso.sh" --iso "$ISO" ${CONFIG:+--config "$CONFIG"}

BUILT="$ROOT/build/olp-ubuntu-24.04-autoinstall.iso"
[ -f "$BUILT" ] || { echo "构建产物缺失: $BUILT" >&2; exit 1; }

if [ "$DO_WRITE" = 1 ]; then
  step "4/4 写入 U 盘"
  if [ -n "$DISK_ARG" ]; then
    "$ROOT/scripts/write_usb.sh" --iso "$BUILT" --disk "$DISK_ARG"
  else
    "$ROOT/scripts/write_usb.sh" --iso "$BUILT"
  fi
else
  step "4/4 跳过写盘（--no-write）"
fi

printf '\n\033[1;32m完成！%s\033[0m\n' \
  "$([ "$DO_WRITE" = 1 ] && echo 'U 盘已就绪，插上旧笔记本设置 USB 启动即可。' || echo "ISO 已生成: $BUILT")"
