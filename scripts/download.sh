#!/usr/bin/env bash
# 下载 Ubuntu 24.04 服务器 ISO 并校验 SHA256；输出 ISO 路径到 stdout
# 支持断点续传；已下载且校验通过则跳过
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="$ROOT/cache"
mkdir -p "$CACHE"

UBUNTU_VER="24.04"
ISO_NAME="ubuntu-24.04.5-live-server-amd64.iso"
# 官方 SHA256SUMS（构建时也可从 cache/SHA256SUMS 读取）
ISO_SHA256="97f3d7ffb032c3eb3b23d2c8be9cc76e60c2c1f2c0146ba5ba9fe01cafae0fd8"
MIRRORS=(
  "https://releases.ubuntu.com/$UBUNTU_VER"
  "https://mirrors.tuna.tsinghua.edu.cn/ubuntu-releases/$UBUNTU_VER"
  "https://mirrors.aliyun.com/ubuntu-releases/$UBUNTU_VER"
)

ISO_PATH="$CACHE/$ISO_NAME"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

if [ -f "$ISO_PATH" ]; then
  echo "检测到已有文件，校验中…" >&2
  if [ "$(sha256 "$ISO_PATH")" = "$ISO_SHA256" ]; then
    echo "校验通过，跳过下载" >&2
    echo "$ISO_PATH"
    exit 0
  fi
  echo "校验失败，重新下载" >&2
  rm -f "$ISO_PATH"
fi

for base in "${MIRRORS[@]}"; do
  url="$base/$ISO_NAME"
  echo "尝试下载: $url" >&2
  if curl -fL --retry 3 --retry-delay 2 -C - -o "$ISO_PATH" "$url"; then
    if [ "$(sha256 "$ISO_PATH")" = "$ISO_SHA256" ]; then
      echo "SHA256 校验通过" >&2
      echo "$ISO_PATH"
      exit 0
    fi
    echo "镜像校验失败，换下一个镜像" >&2
    rm -f "$ISO_PATH"
  else
    echo "该镜像下载失败，换下一个" >&2
    rm -f "$ISO_PATH"
  fi
done

echo "所有镜像均失败，请手动下载 $ISO_NAME 并放到 $CACHE/ 后用 --iso 参数指定" >&2
exit 1
