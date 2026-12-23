#!/usr/bin/env bash
# 从 assets.split/ 卷还原 assets/（构建 ISO 前、或克隆仓库后使用）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
A="$ROOT/assets"; S="$ROOT/assets.split"
[ -f "$S/MANIFEST" ] || { echo "assets.split/MANIFEST 不存在" >&2; exit 1; }
mkdir -p "$A"
grep -v '^single|' "$S/MANIFEST" | grep '^chunk|' | while IFS='|' read -r _ src part _; do
  mkdir -p "$A/$(dirname "$src")"
  cat "$part" >> "$A/$src"
done
grep '^single|' "$S/MANIFEST" | while IFS='|' read -r _ src dst; do
  mkdir -p "$A/$(dirname "$src")"
  cp -f "$dst" "$A/$src"
done
# 校验非空
BAD=0
grep '^chunk|' "$S/MANIFEST" | cut -d'|' -f2 | sort -u | while IFS= read -r src; do
  [ -s "$A/$src" ] || { echo "缺失: $src" >&2; }
done
echo "[unpack] assets/ 还原完成：$(du -sh "$A" | awk '{print $1}')"
