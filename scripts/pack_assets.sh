#!/usr/bin/env bash
# 把 assets/ 分卷成 <90MB 的块，输出到 assets.split/（可安全提交 GitHub：
# 单文件 100MB 硬限制）。用 unpack_assets.sh 还原。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
A="$ROOT/assets"; S="$ROOT/assets.split"
[ -d "$A" ] || { echo "assets/ 不存在，先跑 fetch_assets.sh" >&2; exit 1; }
rm -rf "$S"; mkdir -p "$S"
cd "$A"
# 逐文件切卷，卷名带原路径编码（md5 保证唯一），manifest 记录重组映射
: > "$S/MANIFEST"
find . -type f ! -name manifest.txt -print0 | while IFS= read -r -d '' f; do
  sz=$(stat -f%z "$f" 2>/dev/null || stat -c%s "$f")
  enc=$(printf '%s' "$f" | md5 -q 2>/dev/null || printf '%s' "$f" | md5sum | awk '{print $1}')
  base="f-${enc}"
  if [ "$sz" -le $((90 * 1024 * 1024)) ]; then
    mkdir -p "$S/$(dirname "$f")"
    cp "$f" "$S/$f"
    echo "single|$f|$S/$f" >> "$S/MANIFEST"
  else
    i=0
    split -b 90m -d "$f" "$S/${base}.part-"
    for p in "$S/${base}.part-"*; do
      i=$((i + 1))
      echo "chunk|$f|$p|$(basename "$p")" >> "$S/MANIFEST"
    done
    log="chunked: $f ($sz bytes → ${i} 卷)"
    echo "$log" >&2; echo "[split] $log" >> "$S/MANIFEST"
  fi
done
echo "[split] 完成：$(du -sh "$S" | awk '{print $1}') → $S" >&2
