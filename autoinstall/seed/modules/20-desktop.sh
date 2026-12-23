#!/bin/sh
# 模块20：Xfce 桌面 + 中文字体 + fcitx5 输入法 + lightdm 图形登录
set -u
export DEBIAN_FRONTEND=noninteractive
log() { echo "[20-desktop] $*"; }

apt-get install -y xfce4 xfce4-goodies lightdm dbus-x11 zenity \
  fonts-noto-cjk fonts-wqy-zenhei fonts-wqy-microhei \
  fcitx5 fcitx5-chinese-addons fcitx5-config-qt im-config xdg-utils \
  >/dev/null 2>&1 || { log "桌面安装失败"; exit 1; }

# 中文 locale
locale-gen zh_CN.UTF-8 >/dev/null 2>&1 || true
update-locale LANG=zh_CN.UTF-8 >/dev/null 2>&1 || true

# 时区（读构建时拷入的 config）
TZV=$(awk '$1=="timezone:"{print $2; exit}' /root/olp/config.yaml 2>/dev/null || true)
timedatectl set-timezone "${TZV:-Asia/Shanghai}" 2>/dev/null || true

# 输入法环境变量（系统级）
cat > /etc/profile.d/olp-fcitx5.sh <<'EOF'
export GTK_IM_MODULE=fcitx
export QT_IM_MODULE=fcitx
export XMODIFIERS=@im=fcitx
export SDL_IM_MODULE=fcitx
EOF

# fcitx5 开机自启
cat > /etc/xdg/autostart/olp-fcitx5.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Fcitx 5
Comment=olp-kit 中文输入法
Exec=fcitx5 -d
Terminal=false
X-GNOME-Autostart-enabled=true
EOF

# lightdm：默认 Xfce 会话 + 图形目标
mkdir -p /etc/lightdm/lightdm.conf.d
cat > /etc/lightdm/lightdm.conf.d/olp.conf <<'EOF'
[Seat:*]
user-session=xfce
greeter-session=lightdm-gtk-greeter
EOF
systemctl set-default graphical.target 2>/dev/null || true
systemctl enable lightdm 2>/dev/null || true

log "done"
exit 0
