#!/bin/sh
# 模块50：Wine（i386 多架构 + wine + winetricks）
# 预期管理：适合老式 Win32 小工具/单机小游戏；国民级应用请用 PWA 或 Waydroid（见 docs）
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[50-wine] $*"; }

dpkg --add-architecture i386
apt-get update >/dev/null 2>&1 || true

if apt-get install -y wine winetricks cabextract >/dev/null 2>&1; then
  log "wine: $(wine --version 2>/dev/null || echo OK)"
else
  log "wine 主包失败，尝试 wine64…"
  apt-get install -y wine64 cabextract >/dev/null 2>&1 || log "wine 安装失败（跳过）"
fi

# winetricks 常用组件（需要网络，失败不影响主流程）
winetricks -q corefonts >/dev/null 2>&1 || true

# 一键测试脚本：给用户一个"这软件能不能跑"的自检工具
cat > /usr/local/bin/olp-wine-test <<'EOF'
#!/bin/sh
# 用法: olp-wine-test 某个.exe
if [ -z "$1" ]; then echo "用法: olp-wine-test 程序.exe"; exit 1; fi
[ -f "$1" ] || { echo "文件不存在: $1"; exit 1; }
command -v wine >/dev/null 2>&1 || { echo "wine 未安装"; exit 1; }
echo "启动中…（首次运行会初始化 Wine 环境，较慢）"
wine "$1"
EOF
chmod +x /usr/local/bin/olp-wine-test

log "done"
exit 0
