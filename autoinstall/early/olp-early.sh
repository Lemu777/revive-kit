#!/bin/sh
# olp-kit 早期脚本：在分区前执行（subiquity 执行后会重新读取 /autoinstall.yaml）
# 职责：挂载种子 → 离线装 f2fs-tools → 探测目标盘（排除安装U盘）→
#       多盘时改成交互选盘（防误抹）→ 按磁盘类型决定 f2fs/ext4 → 按内存定 swap
set -u
CFG=/autoinstall.yaml
SEED=/mnt/olpseed
log() { echo "[olp-early] $*" >&2; }

# --- 确保种子已挂载（bootstrap 已挂则跳过） ---
if ! mountpoint -q "$SEED" 2>/dev/null; then
  D=$(blkid -L CIDATA 2>/dev/null || blkid -L cidata 2>/dev/null || true)
  if [ -n "$D" ]; then mkdir -p "$SEED"; mount "$D" "$SEED" || true; fi
fi

# --- f2fs-tools 离线安装（种子分区里带的 deb） ---
if ! command -v mkfs.f2fs >/dev/null 2>&1; then
  for deb in "$SEED"/olp/pkg/f2fs-tools*.deb; do
    [ -f "$deb" ] || continue
    if dpkg -i "$deb" >/dev/null 2>&1; then log "f2fs-tools 已离线安装"; break; fi
  done
fi
command -v mkfs.f2fs >/dev/null 2>&1 || log "mkfs.f2fs 不可用（将降级 ext4）"

# --- 用 python3 改写安装配置（subiquity 环境自带 python3 + pyyaml） ---
python3 - "$CFG" "$SEED" <<'PYEOF' || log "配置改写失败，保持模板默认值(ext4/2G)"
import sys, os, subprocess, shutil, re, yaml

cfg_path, seed = sys.argv[1], sys.argv[2]
try:
    doc = yaml.safe_load(open(cfg_path))
except Exception as e:
    print("[olp-early] read cfg failed: %s" % e, file=sys.stderr); sys.exit(1)

ai = doc.get("autoinstall") if isinstance(doc, dict) and "autoinstall" in doc else doc
if not isinstance(ai, dict):
    sys.exit(1)

# 读取用户配置（构建时从 config.yaml 拷来的种子）
choice, swap_cfg = "auto", "auto"
try:
    uc = yaml.safe_load(open(os.path.join(seed, "olp/config.yaml"))) or {}
    st = uc.get("storage") or {}
    choice = st.get("filesystem") or "auto"
    swap_cfg = st.get("swap_size") or "auto"
except Exception:
    pass

def lsblk_cols(*cols):
    try:
        out = subprocess.run(["lsblk", "-dn", "-b", "-o", ",".join(cols)],
                             capture_output=True, text=True, timeout=15).stdout
    except Exception:
        return []
    rows = []
    for line in out.splitlines():
        parts = line.split()
        if parts:
            rows.append(dict(zip(cols, parts)))
    return rows

# 安装介质 = 挂着 CIDATA 种子的那个物理盘（排除它）
install_disk = ""
try:
    dev = ""
    for label in ("CIDATA", "cidata"):
        r = subprocess.run(["blkid", "-L", label], capture_output=True, text=True, timeout=10)
        if r.stdout.strip():
            dev = r.stdout.strip(); break
    if dev:
        pk = subprocess.run(["lsblk", "-no", "PKNAME", dev],
                            capture_output=True, text=True, timeout=10).stdout.split()
        if pk:
            install_disk = pk[-1].strip()
except Exception:
    pass

# 候选目标盘：TYPE=disk（排除光驱/loop/安装介质）、>=8GB 且不是安装盘
disks = []
for d in lsblk_cols("TYPE", "NAME", "SIZE", "ROTA"):
    try:
        if (d.get("TYPE") == "disk"
                and int(d.get("SIZE", 0)) >= 8 * 1024 ** 3
                and d["NAME"] != install_disk):
            disks.append(d)
    except ValueError:
        pass
disks.sort(key=lambda d: int(d.get("SIZE", 0)), reverse=True)
target = disks[0] if disks else None
n_cand = len(disks)

# 多盘 → 交互选盘（防误抹）
if n_cand > 1:
    secs = ai.get("interactive-sections") or []
    if "storage" not in secs:
        secs.append("storage")
    ai["interactive-sections"] = secs
    print("[olp-early] 发现 %d 块候选盘 → 分区步骤改为手动选盘" % n_cand, file=sys.stderr)

# 文件系统决策：ext4 恒可用；f2fs 需要 闪存盘 + mkfs.f2fs
fs = "ext4"
if choice != "ext4" and target is not None and shutil.which("mkfs.f2fs"):
    if choice == "f2fs" or target.get("ROTA", "1") == "0":
        fs = "f2fs"
print("[olp-early] target=%s rota=%s choice=%s → fstype=%s"
      % (target and target["NAME"], target and target.get("ROTA"), choice, fs),
      file=sys.stderr)

# swap 大小：显式值直接用；auto = min(内存, 4G)，最少 1G
if re.fullmatch(r"\d+[KMG]?", str(swap_cfg)):
    swap = str(swap_cfg)
else:
    try:
        mem_kb = int(re.search(r"MemTotal:\s+(\d+)", open("/proc/meminfo").read()).group(1))
        gb = mem_kb // (1024 * 1024)
        if mem_kb % (1024 * 1024):
            gb += 1
        gb = max(1, min(4, gb))
    except Exception:
        gb = 2
    swap = "%dG" % gb

# 应用到分区配置
for item in ((ai.get("storage") or {}).get("config") or []):
    if not isinstance(item, dict):
        continue
    if item.get("id") == "f_root":
        item["fstype"] = fs
    if item.get("id") == "p_swap":
        item["size"] = swap

with open(cfg_path, "w") as f:
    yaml.safe_dump(doc, f, allow_unicode=True, sort_keys=False)
print("[olp-early] 配置已改写: fstype=%s swap=%s disks=%d" % (fs, swap, n_cand),
      file=sys.stderr)
PYEOF

log "early done"
exit 0
