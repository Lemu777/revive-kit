#!/bin/sh
# 模块70：LibreOffice（真 deb，非 snap）+ 中文语言包
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[70-office] $*"; }

if apt-get install -y libreoffice libreoffice-l10n-zh-cn libreoffice-help-zh-cn \
     fonts-noto-cjk >/dev/null 2>&1; then
  log "LibreOffice: $(libreoffice --version 2>/dev/null | head -1)"
else
  log "完整包失败，尝试精简安装…"
  apt-get install -y --no-install-recommends libreoffice-core libreoffice-writer \
    libreoffice-calc libreoffice-impress libreoffice-l10n-zh-cn fonts-noto-cjk \
    >/dev/null 2>&1 || log "LibreOffice 安装失败"
fi

# PDF 阅读器兜底（Chrome 已可开 PDF，这里给个轻量原生选择）
apt-get install -y atril >/dev/null 2>&1 || true

log "done"
exit 0
