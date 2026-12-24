#!/bin/sh
# 模块70：办公套件（已拍板：Weave-Office 替换 LibreOffice）
# Weave-Office：Rust 全套办公（文档/表格/幻灯片/PDF/Markdown 单应用，为 AI agent 提供 CLI）
# 离线优先：ISO 内置 VM 编译好的 Linux 二进制；兜底 rustup(rsproxy 镜像)在线源码编译；
# 安全网：任何失败都会提示一键装回 LibreOffice（sudo apt install libreoffice）
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[70-office] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

U="${OLP_USER:-olp}"
APPS=/usr/share/applications

# ---- 1. 离线优先：ISO 内置编译产物（weave.tar.gz: weave 二进制 + .desktop） ----
if [ -s /root/olp/assets/office/weave.tar.gz ]; then
  log "从离线资产安装 Weave-Office…"
  tar -xzf /root/olp/assets/office/weave.tar.gz -C / &&
    chmod +x /usr/local/bin/weave 2>/dev/null && installed=1
  [ "$installed" = 1 ] && log "Weave-Office: $(weave --version 2>/dev/null | head -1 || echo 已安装)"
fi

# ---- 2. 在线兜底：rustup(rsproxy 镜像) + 源码编译（老 CPU 约 15-40 分钟） ----
if [ "${installed:-0}" != 1 ]; then
  log "离线资产缺失 → 源码编译 Weave-Office（需 15-40 分钟）…"
  apt-get install -y build-essential curl git libwebkit2gtk-4.1-dev >/dev/null 2>&1 || true
  if command -v cargo >/dev/null 2>&1 ||
     curl -fsSL --max-time 120 "https://rsproxy.cn/rustup-init.sh" | sh -s -- -y --profile minimal >/dev/null 2>&1; then
    export PATH="$HOME/.cargo/bin:/root/.cargo/bin:$PATH"
    export RUSTUP_DIST_SERVER=https://rsproxy.cn RUSTUP_UPDATE_ROOT=https://rsproxy.cn/rustup/rustup
    git clone --depth=1 https://github.com/Jamailar/Weave-Office /tmp/weave 2>/dev/null || true
    if [ -d /tmp/weave ]; then
      ( cd /tmp/weave && cargo build --release >/tmp/weave-build.log 2>&1 ) &&
      B=$(find /tmp/weave/target/release -maxdepth 1 -type f -executable | head -1)
      if [ -n "${B:-}" ]; then
        cp "$B" /usr/local/bin/weave && chmod +x /usr/local/bin/weave && installed=1
        log "Weave-Office 编译安装成功"
      else
        log "编译产物未找到（详见 /tmp/weave-build.log）"
      fi
    fi
  else
    log "rustup 获取失败（rsproxy 镜像不可达）"
  fi
fi

# ---- 3. 桌面启动器（无论哪个途径装的都生成） ----
if [ "${installed:-0}" = 1 ]; then
  cat > "$APPS/weave-office.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Weave Office
Comment=Rust 全套办公（olp-kit 预装）
Exec=/usr/local/bin/weave
Terminal=false
Categories=Office;
Icon=office
MimeType=application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/pdf;text/markdown;application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;
EOF
  log "Weave Office 桌面启动器就绪"
else
  log "Weave-Office 未能安装 → 配好网络后运行 olp-retry-deferred；"
  log "应急办公：sudo apt install -y libreoffice（随时可装回）"
  exit 0
fi

log "done"
exit 0
