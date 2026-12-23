#!/usr/bin/env bash
# 发布正式 ISO 到 GitHub Release：等构建完成 → 切 <1.9GB 卷 → 建版 → 逐卷上传（重试）
set -u
cd "$(dirname "$0")/.."
TOKEN="${GITHUB_TOKEN:?需要 GITHUB_TOKEN 环境变量}"
AUTH=$(printf 'x-access-token:%s' "$TOKEN" | base64 | tr -d '\n')
REPO="Lemu777/revive-kit"
ISO="build/olp-ubuntu-24.04-autoinstall.iso"
TAG="v0.1.0"
MAXPART=$((1900 * 1024 * 1024))   # 1.9GB < Release 单资产 2GB 限制

log() { echo "[release] $*" >&2; }

# ---- 1. 等 ISO 构建完成（5 分钟内文件大小无变化视为完成） ----
log "等待 ISO 构建完成…"
last=0; stable=0
for i in $(seq 1 180); do
  [ -f "$ISO" ] || { sleep 10; continue; }
  sz=$(stat -f%z "$ISO" 2>/dev/null || stat -c%s "$ISO")
  if [ "$sz" = "$last" ] && [ "$sz" -gt 1000000000 ]; then
    stable=$((stable + 1))
    [ "$stable" -ge 30 ] && break   # 5 分钟无变化
  else
    stable=0
  fi
  last=$sz
  sleep 10
done
[ -f "$ISO" ] && [ "$(stat -f%z "$ISO" 2>/dev/null || stat -c%s "$ISO")" -gt 1000000000 ] || { log "ISO 未就绪"; exit 1; }
# 防呆：确认 ISO 内含离线资产（/olp/assets 目录），避免把重建前的旧镜像发出去
XR=$(command -v xorriso || echo ".local/bin/xorriso")
if "$XR" -indev "$ISO" -find /olp/assets -type d 2>/dev/null | grep -q assets; then
  log "ISO 含离线资产 ✅ ($(du -h "$ISO" | awk '{print $1}'))"
else
  log "ISO 不含 /olp/assets —— 这是重建前的旧镜像，中止发布"
  exit 1
fi

# ---- 2. 分卷 + 校验 ----
rm -rf build/iso-release && mkdir -p build/iso-release
split -b ${MAXPART} -d "$ISO" build/iso-release/olp-ubuntu-24.04-autoinstall.iso.part-
( cd build/iso-release && shasum -a 256 ./*.part-* > SHA256SUMS )
log "分卷: $(ls build/iso-release/*.part-* | wc -l | tr -d ' ') 个 + SHA256SUMS"

# ---- 3. 建 Release（存在则复用） ----
EXIST=$(curl -fsS --max-time 20 -H "Authorization: Basic $AUTH" \
  "https://api.github.com/repos/$REPO/releases/tags/$TAG" 2>/dev/null \
  | grep -o '"id": *[0-9]*' | head -1 | grep -o '[0-9]*' || true)
if [ -n "$EXIST" ]; then
  RID="$EXIST"; log "复用现有 Release id=$RID"
else
  RESP=$(curl -fsS --max-time 30 -X POST -H "Authorization: Basic $AUTH" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/$REPO/releases" \
    -d '{"tag_name":"'"$TAG"'","name":"olp-kit v0.1.0 正式装机盘","body":"自动装机 U 盘镜像（含离线资产）。\n\n**重组 ISO**：下载全部 .part- 文件与 SHA256SUMS 后：\n```\ncat olp-ubuntu-24.04-autoinstall.iso.part-* > olp-ubuntu-24.04-autoinstall.iso\nshasum -a 256 -c SHA256SUMS\n```\n然后 `prepare_usb.sh --iso <该文件>` 写盘即可。","draft":false,"prerelease":false}')
  RID=$(echo "$RESP" | grep -o '"id": *[0-9]*' | head -1 | grep -o '[0-9]*')
  [ -n "$RID" ] || { log "建 Release 失败: $(echo "$RESP" | head -c 200)"; exit 1; }
  log "Release 已建 id=$RID"
fi

# ---- 4. 逐卷上传（带重试；先删同名的旧资产） ----
for f in build/iso-release/*.part-* build/iso-release/SHA256SUMS; do
  name=$(basename "$f")
  curl -sS --max-time 20 -X DELETE -H "Authorization: Basic $AUTH" \
    "https://api.github.com/repos/$REPO/releases/assets/$(curl -fsS -H "Authorization: Basic $AUTH" "https://api.github.com/repos/$REPO/releases/$RID/assets?per_page=100" | python3 -c "import json,sys; d=json.load(sys.stdin); print(next((a['id'] for a in d if a['name']=='$name'), ''))" 2>/dev/null)" >/dev/null 2>&1 || true
  ok=0
  for i in 1 2 3 4 5; do
    log "上传 ${name}（第${i}次，$(du -h "$f" | awk '{print $1}')）…"
    code=$(curl -sS -o /tmp/up.json -w '%{http_code}' --max-time 7200 \
      -X POST -H "Authorization: Basic $AUTH" \
      -H "Content-Type: application/octet-stream" \
      "https://uploads.github.com/repos/$REPO/releases/$RID/assets?name=$name" \
      --upload-file "$f")   # -T 流式上传（--data-binary 会把大文件整体载入内存）
    if [ "$code" = "201" ]; then ok=1; log "✅ $name"; break; fi
    log "  HTTP ${code}，30 秒后重试"; sleep 30
  done
  [ "$ok" = 1 ] || { log "❌ $name 上传失败"; exit 1; }
done

log "全部完成：https://github.com/$REPO/releases/tag/$TAG"
