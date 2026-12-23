#!/usr/bin/env bash
# 安全写盘：列出磁盘 → 选盘 → 输入完整设备名二次确认 → dd 写入 → 校验首尾
# 用法: write_usb.sh --iso <iso> [--disk /dev/diskN]
set -euo pipefail

ISO="" ; DISK=""
while [ $# -gt 0 ]; do
  case "$1" in
    --iso) ISO="$2"; shift 2 ;;
    --disk) DISK="$2"; shift 2 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done
[ -f "$ISO" ] || { echo "需要 --iso <路径>" >&2; exit 2; }

# 写盘需要 root：macOS 用 sudo 重入
if [ "$(uname -s)" = "Darwin" ] && [ "$(id -u)" -ne 0 ]; then
  echo "写盘需要管理员权限，请求 sudo…" >&2
  exec sudo "$0" --iso "$ISO" ${DISK:+--disk "$DISK"}
fi
if [ "$(uname -s)" = "Linux" ] && [ "$(id -u)" -ne 0 ]; then
  echo "写盘需要 root：sudo $0 --iso \"$ISO\"" >&2
  exit 1
fi

list_disks() {
  if [ "$(uname -s)" = "Darwin" ]; then
    # 只列外接盘（整盘设备节点，非分区节点）
    diskutil list 2>/dev/null | awk '
      /^\/dev\/disk[0-9]+$/ { dev=$0; next }
      /internal/ { next }
      /FDisk_partition_scheme|GUID_partition_scheme|Apple_APFS/ {
        if (dev != "" && !(dev in seen)) { seen[dev]=1; print dev }
      }' | while read -r d; do
        info="$(diskutil info "$d" 2>/dev/null | awk -F: '
          /Device Node/ {gsub(/ /,"",$2); node=$2}
          /Disk Size/ {gsub(/^ /,"",$2); size=$2}
          /Protocol/ {gsub(/^ /,"",$2); proto=$2}
          /Removable Media/ {gsub(/^ /,"",$2); rem=$2}
          END {printf "%s | %s | %s | removable=%s", node, size, proto, rem}')"
        echo "$info"
      done
  else
    lsblk -dn -o NAME,SIZE,MODEL,TRAN,RM 2>/dev/null | awk '{printf "/dev/%s | %s | %s | %s | removable=%s\n",$1,$2,$3,$4,$5}'
  fi
}

echo "检测到的磁盘（⚠️ 写错会丢数据，请仔细核对容量和型号）："
echo "----------------------------------------"
list_disks | nl -w2 -s'. '
echo "----------------------------------------"

if [ -z "$DISK" ]; then
  printf '输入目标 U 盘的设备名（如 /dev/disk4 或 /dev/sdb，或列表序号）: '
  read -r DISK
fi
# 支持输入序号
case "$DISK" in
  [0-9]*) idx="$DISK"; DISK="$(list_disks | sed -n "${idx}p" | awk -F' *\\| *' '{print $1}')"
    [ -n "$DISK" ] || { echo "序号无效" >&2; exit 1; } ;;
esac

# 归一化：Linux 下 sdX → 整盘节点确认（排除分区节点）
if [ "$(uname -s)" = "Linux" ]; then
  case "$DISK" in
    *[0-9]) echo "注意: $DISK 看起来是分区节点，写盘需要整盘（如 /dev/sdb）。已拒绝。" >&2; exit 1 ;;
  esac
fi
[ -b "$DISK" ] || { echo "设备不存在: $DISK" >&2; exit 1; }

echo
echo "即将把 ISO 写入: $DISK"
echo "该盘上所有数据将被彻底覆盖！"
printf '请再输入一次完整设备名确认: '
read -r CONFIRM
[ "$CONFIRM" = "$DISK" ] || { echo "确认不一致，已取消。" >&2; exit 1; }

if [ "$(uname -s)" = "Darwin" ]; then
  diskutil unmountDisk "$DISK" >/dev/null
  dd if="$ISO" of="$DISK" bs=4m
  sync
  # 校验：比对首尾各 4MB
  ISO_SIZE=$(stat -f%z "$ISO")
  HEAD_N=$(( 4 * 1024 * 1024 ))
  cmp -n "$HEAD_N" "$ISO" "$DISK" && echo "头部校验 OK"
  TAIL_OFF=$(( ISO_SIZE - HEAD_N ))
  dd if="$ISO" bs=1 skip="$TAIL_OFF" count="$HEAD_N" 2>/dev/null > /tmp/olp-tail.$$
  dd if="$DISK" bs=1 skip="$TAIL_OFF" count="$HEAD_N" 2>/dev/null > /tmp/olp-tail-dev.$$
  cmp /tmp/olp-tail.$$ /tmp/olp-tail-dev.$$ && echo "尾部校验 OK"
  rm -f /tmp/olp-tail.$$ /tmp/olp-tail-dev.$$
  diskutil eject "$DISK" >/dev/null
  echo "已弹出 ${DISK}，可以拔插使用了"
else
  for m in $(lsblk -ln -o MOUNTPOINT "$DISK" 2>/dev/null | grep '^/' || true); do
    umount "$m" 2>/dev/null || true
  done
  dd if="$ISO" of="$DISK" bs=4M status=progress conv=fsync
  sync
  ISO_SIZE=$(stat -c%s "$ISO")
  HEAD_N=$(( 4 * 1024 * 1024 ))
  cmp -n "$HEAD_N" "$ISO" "$DISK" && echo "头部校验 OK"
  eject "$DISK" 2>/dev/null || true
  echo "写入完成，可以拔插使用了"
fi
