#!/usr/bin/env bash
# 构建自动安装 ISO：
#   1. 解析 config.yaml，生成 autoinstall user-data（注入账号等）
#   2. 组装种子树（首启脚本 + f2fs-tools 离线包）
#   3. xorriso 给原 ISO 打补丁（启动项加 autoinstall）、把种子写进 ISO 根目录、
#      并把 ISO 卷标改为 CIDATA —— 安装器 cloud-init NoCloud 按 LABEL=cidata
#      自动发现种子（无需独立分区，兼容性最好）
# 用法: build_iso.sh --iso <ubuntu.iso> [--config config.yaml]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ISO="" ; CONFIG="$ROOT/config.yaml"

while [ $# -gt 0 ]; do
  case "$1" in
    --iso) ISO="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done
[ -n "$ISO" ] && [ -f "$ISO" ] || { echo "需要 --iso <路径>" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/olp-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$ROOT/build/olp-ubuntu-24.04-autoinstall.iso"
mkdir -p "$ROOT/build"

log() { echo "[build] $*" >&2; }

# ---------- 1. 解析配置（两层 YAML 的极简解析） ----------
cfgget() { # $1=section $2=key $3=default
  local v=""
  if [ -f "$CONFIG" ]; then
    v="$(awk -v s="$1" -v k="$2" -v sq="$(printf '\047')" '
      $0 ~ "^" s ":" { insec=1; next }
      insec && $0 ~ "^[^[:space:]]" { insec=0 }
      insec && match($0, "^[[:blank:]]+" k ":[[:blank:]]*") {
        line = substr($0, RSTART + RLENGTH)
        sub(/[[:blank:]]+#.*/, "", line)
        gsub("^" sq "|$" sq, "", line)
        print line; exit
      }
    ' "$CONFIG" 2>/dev/null || true)"
  fi
  [ -n "$v" ] && echo "$v" || echo "$3"
}

USER_NAME="$(cfgget user username olp)"
USER_PASS="$(cfgget user password olp123456)"
HOSTNAME_="$(cfgget user hostname olp-laptop)"
TIMEZONE="$(cfgget user timezone Asia/Shanghai)"
LOCALE="$(cfgget user locale zh_CN.UTF-8)"
KBD="$(cfgget user keyboard_layout us)"
FS_CHOICE="$(cfgget storage filesystem auto)"
SWAP_SIZE="$(cfgget storage swap_size auto)"

# 密码哈希（-6 sha512crypt，LibreSSL 不支持时降级 -1 md5crypt）
PASS_HASH="$(printf '%s' "$USER_PASS" | openssl passwd -6 -stdin 2>/dev/null || true)"
[ -n "$PASS_HASH" ] || PASS_HASH="$(printf '%s' "$USER_PASS" | openssl passwd -1 -stdin)"
log "账号: $USER_NAME@HOSTNAME_  文件系统策略: $FS_CHOICE  swap: $SWAP_SIZE"

# ---------- 2. 生成 user-data ----------
SEED="$WORK/seed"
mkdir -p "$SEED/olp/pkg"
awk -v u="$USER_NAME" -v h="$HOSTNAME_" -v p="$PASS_HASH" \
    -v loc="$LOCALE" -v tz="$TIMEZONE" -v kb="$KBD" \
    -v fs="$FS_CHOICE" -v sw="$SWAP_SIZE" '
  { gsub(/@USERNAME@/,u); gsub(/@HOSTNAME@/,h); gsub(/@PASSWORD_HASH@/,p);
    gsub(/@LOCALE@/,loc); gsub(/@TIMEZONE@/,tz); gsub(/@KBD@/,kb);
    gsub(/@FS_CHOICE@/,fs); gsub(/@SWAP_SIZE@/,sw); print }
' "$ROOT/autoinstall/user-data" > "$SEED/user-data"

printf 'instance-id: olp-001\nlocal-hostname: %s\n' "$HOSTNAME_" > "$SEED/meta-data"

# ---------- 2.4 资产还原（克隆仓库后无 assets/ 时，从 assets.split/ 卷还原） ----------
if [ ! -d "$ROOT/assets" ] && [ -d "$ROOT/assets.split" ]; then
  log "从 assets.split/ 还原离线资产…"
  bash "$ROOT/scripts/unpack_assets.sh"
fi

# ---------- 2.5 构建期资产预取（离线优先：Chrome/代理/安卓镜像/主题/DSH 打进 ISO） ----------
log "预取离线资产（已缓存的跳过）…"
bash "$ROOT/scripts/fetch_assets.sh" 2>/dev/null | grep -E '✅|❌' || true
if [ -d "$ROOT/assets" ]; then
  mkdir -p "$SEED/olp/assets"
  cp -R -p "$ROOT/assets/chrome" "$ROOT/assets/proxy" "$ROOT/assets/waydroid" \
         "$ROOT/assets/themes" "$ROOT/assets/dsh" "$SEED/olp/assets/" 2>/dev/null || true
  cp "$ROOT/assets/manifest.txt" "$SEED/olp/assets/" 2>/dev/null || true
  ASSET_MB=$(du -sm "$SEED/olp/assets" 2>/dev/null | awk '{print $1}')
  log "离线资产已打入 ISO: ${ASSET_MB:-0}MB"
fi

# ---------- 3. 首启脚本 + f2fs-tools 离线包 ----------
cp "$ROOT/autoinstall/early/olp-early.sh" "$SEED/olp/"
chmod +x "$SEED/olp/olp-early.sh"
# 首启脚本与模块直接平铺进种子（late-commands 原样拷进 /root/olp/）
cp -a "$ROOT/autoinstall/seed/." "$SEED/olp/"
[ -f "$CONFIG" ] && cp "$CONFIG" "$SEED/olp/config.yaml"
printf '%s\n' "$TIMEZONE" > "$SEED/olp/timezone"

# f2fs-tools deb（best-effort；装不上时安装器会自动降级 ext4）
# 优先从 packages.ubuntu.com 的 noble 页面取（版本与目标发行版严格匹配），
# 兜底再扫 pool 目录（pool 混有其他发行版的版本，glibc 依赖可能不符）
DEB_URL="$(curl -fsSL --max-time 20 "https://packages.ubuntu.com/noble/amd64/f2fs-tools/download" 2>/dev/null \
  | grep -oE 'https?://[^"]+f2fs-tools_[0-9][^"]*_amd64\.deb' | head -1 || true)"
if [ -n "$DEB_URL" ]; then
  DEB_NAME="${DEB_URL##*/}"
  if curl -fsSL --retry 2 --max-time 60 -o "$SEED/olp/pkg/$DEB_NAME" "$DEB_URL"; then
    log "f2fs-tools 离线包(noble): $DEB_NAME"
    DEB_URL="ok"
  fi
fi
if [ "${DEB_URL:-}" != "ok" ]; then
  F2FS_POOLS=(
    "https://mirrors.tuna.tsinghua.edu.cn/ubuntu/pool/universe/f/f2fs-tools/"
    "https://mirrors.aliyun.com/ubuntu/pool/universe/f/f2fs-tools/"
    "http://archive.ubuntu.com/ubuntu/pool/universe/f/f2fs-tools/"
  )
  DEB_NAME=""; F2FS_POOL=""
  for p in "${F2FS_POOLS[@]}"; do
    DEB_NAME="$(curl -fsSL --max-time 20 "$p" 2>/dev/null \
      | grep -oE 'f2fs-tools_[0-9][A-Za-z0-9.+~:-]*_amd64\.deb' | sort -uV | tail -1 || true)"
    if [ -n "$DEB_NAME" ]; then F2FS_POOL="$p"; break; fi
  done
  if [ -n "$DEB_NAME" ] && curl -fsSL --retry 2 -o "$SEED/olp/pkg/$DEB_NAME" "$F2FS_POOL$DEB_NAME"; then
    log "f2fs-tools 离线包(pool): $DEB_NAME"
  else
    log "警告: f2fs-tools deb 下载失败（安装时将尝试联网装，再失败则降级 ext4）"
  fi
fi

# ---------- 4. 种子就绪（文件将直接写进 ISO 根目录，无需独立分区） ----------

# ---------- 5. 提取并修补启动配置（所有安装项追加 autoinstall） ----------
PATCH="$WORK/patch"
mkdir -p "$PATCH"
patch_cfg() { # $1 = ISO 内路径
  local rel="$1" dst="$PATCH/$1"
  mkdir -p "$(dirname "$dst")"
  if xorriso -osirrox on -indev "$ISO" -extract "/$rel" "$dst" 2>/dev/null; then
    # 在 --- 分隔符前插入 autoinstall（仅当该行尚无 autoinstall）
    # OLP_SMOKE=1 时追加串口输出，供 tests/qemu_smoke.sh 抓日志
    awk -v smoke="${OLP_SMOKE:-}" '
      /\/casper\/.*vmlinuz/ && !/autoinstall/ {
        if (index($0, " ---") > 0) sub(/ ---/, " autoinstall ---")
        else $0 = $0 " autoinstall"
        if (smoke != "") $0 = $0 " console=ttyS0"
      }
      { print }
    ' "$dst" > "$dst.new" && mv "$dst.new" "$dst"
    grep -q 'autoinstall' "$dst" || log "警告: $rel 未找到可修补的启动项"
    echo "$rel"
  fi
}
TO_MAP=()
# xorriso -find 输出的路径带单引号，先剥离再过滤
for f in $(xorriso -indev "$ISO" -find / -name '*.cfg' 2>/dev/null | tr -d "'" | grep -E '^/(boot/grub|isolinux)/' || true); do
  case "$f" in
    */grub.cfg|*/txt.cfg|*/isolinux.cfg|*/adtxt.cfg|*/menu.cfg)
      patched="$(patch_cfg "${f#/}")"
      [ -n "$patched" ] && TO_MAP+=("$patched")
      ;;
  esac
done
[ ${#TO_MAP[@]} -gt 0 ] || { echo "错误: 未找到可修补的启动配置" >&2; exit 1; }
log "已修补启动配置: ${TO_MAP[*]}"

# ---------- 6. xorriso 重封：修补启动项 + 写入种子 + 卷标 CIDATA ----------
# 种子（user-data/meta-data/olp/）写进 ISO 根目录；卷标设为 CIDATA 后，
# 安装器的 cloud-init NoCloud 数据源按 LABEL=cidata 扫描块设备即可发现，
# 无需追加分区（不碰 isohybrid 分区表，BIOS/UEFI 启动兼容性最稳）。
log "xorriso 构建中（约 1-3 分钟）…"
rm -f "$OUT"   # xorriso 拒绝覆盖已有数据的 outdev，先清掉（构建可重复）
MAP_ARGS=()
for f in "${TO_MAP[@]}"; do MAP_ARGS+=(-map "$PATCH/$f" "/$f"); done

xorriso -indev "$ISO" -outdev "$OUT" -overwrite on \
  -volid CIDATA \
  "${MAP_ARGS[@]}" \
  -map "$SEED/user-data" /user-data \
  -map "$SEED/meta-data" /meta-data \
  -map "$SEED/olp" /olp \
  -boot_image any replay \
  -commit || { echo "xorriso 构建失败" >&2; exit 1; }

[ -f "$OUT" ] || { echo "构建失败: 无输出文件" >&2; exit 1; }
log "完成: $OUT ($(du -h "$OUT" | awk '{print $1}'))"
echo "$OUT"
