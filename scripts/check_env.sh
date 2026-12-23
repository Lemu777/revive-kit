#!/usr/bin/env bash
# 环境自检：确认构建工具齐备，缺什么给一条可直接执行的安装命令
set -euo pipefail

OS="$(uname -s)"
missing=()

have() { command -v "$1" >/dev/null 2>&1; }

need() {
  local cmd="$1" hint="$2"
  have "$cmd" || missing+=("$cmd|$hint")
}

need curl  "下载工具（macOS 自带；Linux: sudo apt install -y curl）"
need xorriso "ISO 构建工具（macOS: brew install xorriso；Linux: sudo apt install -y xorriso）"
need openssl "生成密码哈希（通常自带）"

if [ ${#missing[@]} -gt 0 ]; then
  echo "缺少以下依赖：" >&2
  for m in "${missing[@]}"; do
    cmd="${m%%|*}"; hint="${m#*|}"
    echo "  - $cmd   → $hint" >&2
  done
  if [ "$OS" = "Darwin" ] && ! have brew; then
    echo "未检测到 Homebrew，请先安装: https://brew.sh" >&2
  fi
  exit 1
fi

# 写盘阶段的工具（仅提示，不阻塞构建）
case "$OS" in
  Darwin)
    have diskutil || { echo "未找到 diskutil（写盘需要）" >&2; exit 1; }
    ;;
  Linux)
    have lsblk || { echo "未找到 lsblk（写盘需要）" >&2; exit 1; }
    ;;
esac

echo "环境 OK（${OS}）"
