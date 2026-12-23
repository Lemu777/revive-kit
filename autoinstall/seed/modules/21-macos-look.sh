#!/bin/sh
# 模块21：macOS 风格外观（WhiteSur 主题全家桶 + Plank 底部 Dock + 顶栏）
# 主题源走 codeload.github.com（源码 tarball，国内可达；release 资产才经常被墙）
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[21-macos] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }
say() { echo "[21-macos] $*" > /dev/ttyS0 2>/dev/null || true; }

# ---- 1. Plank（macOS 式底部 Dock）+ WhiteSur 官方前置依赖（含 master 分支新增的 sassc） ----
apt-get install -y plank gtk2-engines-murrine gnome-themes-extra sassc libsass1 >/dev/null 2>&1 || true
command -v sassc >/dev/null 2>&1 || apt-get install -y sassc >/dev/null 2>&1 || log "警告: sassc 不可用（新版 WhiteSur 编译需要）"

# ---- 2. WhiteSur 主题全家桶（离线优先：构建时已打进 /root/olp/assets/themes） ----
fetch() { # $1=仓库 $2=目标目录名
  [ -d "/tmp/ws/$2" ] && return 0
  curl -fL --retry 2 --connect-timeout 15 --max-time 180 \
    -o "/tmp/ws/$2.tar.gz" \
    "https://codeload.github.com/$1/tar.gz/refs/heads/main" 2>/dev/null || return 1
  mkdir -p "/tmp/ws/$2"
  tar -xzf "/tmp/ws/$2.tar.gz" -C "/tmp/ws/$2" --strip-components=1 || return 1
}
mkdir -p /tmp/ws
ASSETS=/root/olp/assets/themes
load_theme() { # $1=asset文件名 $2=工作目录名
  if [ -s "$ASSETS/$1" ]; then
    mkdir -p "/tmp/ws/$2"
    tar -xzf "$ASSETS/$1" -C "/tmp/ws/$2" --strip-components=1 2>/dev/null && return 0
  fi
  fetch "vinceliuice/$2" "$2"
}
if load_theme whitesur-gtk.tar.gz WhiteSur-gtk-theme &&
   load_theme whitesur-icons.tar.gz WhiteSur-icon-theme; then
  log "主题源就绪（离线优先），安装中…"
  (cd /tmp/ws/WhiteSur-gtk-theme && sh install.sh -t all >/tmp/ws/gtk-install.log 2>&1) ||
    { log "GTK 主题安装返回非零，尾部日志: $(tail -2 /tmp/ws/gtk-install.log 2>/dev/null | tr '\n' ' ')"; }
  (cd /tmp/ws/WhiteSur-icon-theme && sh install.sh >/tmp/ws/icon-install.log 2>&1) ||
    { log "图标主题安装返回非零，尾部日志: $(tail -2 /tmp/ws/icon-install.log 2>/dev/null | tr '\n' ' ')"; }
  load_theme whitesur-cursors.tar.gz WhiteSur-cursors &&
    (cd /tmp/ws/WhiteSur-cursors && sh install.sh >/dev/null 2>&1) || true
  # 以产物为准判定成败（install.sh 返回值不可靠）
  if ls /usr/share/themes/WhiteSur* >/dev/null 2>&1; then
    THEME_OK=1; log "主题产物已就位 /usr/share/themes/WhiteSur*"
  else
    say "主题未产出 → 运行 olp-retry-deferred 补装"
    THEME_OK=0
  fi
else
  say "WhiteSur 主题不可得（离线资产缺失且网络失败）→ 运行 olp-retry-deferred 补装"
  THEME_OK=0
fi

# ---- 3. 系统级 Xfce 默认值（对所有新用户生效） ----
mkdir -p /etc/xdg/xfce4/xfconf/xfce-perchannel-xml
if [ "$THEME_OK" = 1 ]; then
  cat > /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="WhiteSur"/>
    <property name="IconThemeName" type="string" value="WhiteSur"/>
    <property name="TitleFont" type="string" value="Noto Sans Bold 10"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="FontName" type="string" value="Noto Sans 10"/>
    <property name="CursorThemeName" type="string" value="WhiteSur"/>
  </property>
</channel>
EOF
  cat > /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="WhiteSur"/>
    <property name="title_font" type="string" value="Noto Sans Bold 10"/>
  </property>
</channel>
EOF
  log "系统级主题默认值已写入"
fi

# ---- 4. 用户会话一次性配置（Dock 自启 + 主题应用 + 面板挪顶栏） ----
cat > /usr/local/bin/olp-macos-look.sh <<'EOF'
#!/bin/sh
# 在用户图形会话内执行一次：应用主题、启动 Dock、尝试把面板挪到顶部（macOS 顶栏）
FLAG="$HOME/.config/.olp-macos-done"
[ -f "$FLAG" ] && exit 0
xfconf-query -c xsettings -p /Net/ThemeName -s WhiteSur 2>/dev/null || true
xfconf-query -c xsettings -p /Net/IconThemeName -s WhiteSur 2>/dev/null || true
xfconf-query -c xfwm4 -p /general/theme -s WhiteSur 2>/dev/null || true
# 面板挪到屏幕顶部（macOS 式顶栏；格式不被接受时跳过，不影响其他效果）
xfconf-query -c xfce4-panel -p /panels/panel-1/position -s "p=6;x=0;y=0" 2>/dev/null || true
# Dock 自启
if ! grep -q plank "$HOME/.config/autostart/olp-plank.desktop" 2>/dev/null; then
  mkdir -p "$HOME/.config/autostart"
  printf '[Desktop Entry]\nType=Application\nName=Plank\nExec=plank\n' \
    > "$HOME/.config/autostart/olp-plank.desktop"
fi
pgrep -x plank >/dev/null 2>&1 || nohup plank >/dev/null 2>&1 &
touch "$FLAG"
EOF
chmod +x /usr/local/bin/olp-macos-look.sh
cat > /etc/xdg/autostart/olp-macos-look.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=olp macOS Look
Exec=/usr/local/bin/olp-macos-look.sh
Terminal=false
X-GNOME-Autostart-enabled=true
EOF

log "完成（主题=${THEME_OK}，Dock=plank，登录后自动应用）"
exit 0
