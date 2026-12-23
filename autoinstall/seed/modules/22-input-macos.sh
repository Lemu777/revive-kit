#!/bin/sh
# 模块22：输入体验 macOS 化（滚轮/触控板方向 + 轻点即点按 + 三指手势）
# 兼容 Windows 老本硬件：配置在 X 驱动层(libinput)，PS/2 老触控板同样生效；
# 提供 olp-input-mode 一键在 macOS 手感 / Windows 手感之间切换（重新登录生效）。
set -u
export DEBIAN_FRONTEND=noninteractive
log() { L="[22-input] $*"; echo "$L"; echo "$L" > /dev/ttyS0 2>/dev/null || true; }

STYLE=$(awk '$1=="input_style:"{print $2; exit}' /root/olp/config.yaml 2>/dev/null || true)
[ -n "$STYLE" ] || STYLE=macos
log "输入风格: ${STYLE}（macos=贴合 macOS / windows=传统 Windows 手感）"

apt-get install -y xserver-xorg-input-libinput touchegg >/dev/null 2>&1 || true

# ---- 1. libinput 驱动层配置（Xorg 启动时读取，对触控板/鼠标分别生效） ----
mkdir -p /etc/X11/xorg.conf.d
write_conf() { # $1 = macos | windows
  if [ "$1" = macos ]; then
    NAT_TOUCH="true"; NAT_MOUSE="true"; TAP="true"
  else
    NAT_TOUCH="false"; NAT_MOUSE="false"; TAP="false"
  fi
  cat > /etc/X11/xorg.conf.d/30-olp-input.conf <<EOF
Section "InputClass"
    Identifier "olp touchpad macos-like"
    MatchIsTouchpad "true"
    Option "NaturalScrolling" "$NAT_TOUCH"
    Option "Tapping" "$TAP"
    Option "TappingDrag" "$NAT_TOUCH"
    Option "ScrollMethod" "two-finger"
    Option "DisableWhileTyping" "true"
EndSection
Section "InputClass"
    Identifier "olp mouse wheel macos-like"
    MatchIsPointer "true"
    Option "NaturalScrolling" "$NAT_MOUSE"
EndSection
EOF
}
write_conf "$STYLE"

# ---- 2. 三指手势（touchegg，Ubuntu 源自带） ----
if command -v touchegg >/dev/null 2>&1; then
  mkdir -p /etc/touchegg
  cat > /etc/touchegg/touchegg.xml <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<toucheegg>
  <gestures>
    <gesture type="SWIPE" fingers="3" direction="UP">
      <action type="SHOW_DESKTOP"/>
    </gesture>
    <gesture type="SWIPE" fingers="3" direction="DOWN">
      <action type="SHOW_DESKTOP"/>
    </gesture>
    <gesture type="SWIPE" fingers="3" direction="LEFT">
      <action type="SHORTCUT">
        <shortcut type="KEY" ctrl="true" alt="true" key="LEFT"/>
      </action>
    </gesture>
    <gesture type="SWIPE" fingers="3" direction="RIGHT">
      <action type="SHORTCUT">
        <shortcut type="KEY" ctrl="true" alt="true" key="RIGHT"/>
      </action>
    </gesture>
    <gesture type="PINCH" fingers="4" direction="IN">
      <action type="SHORTCUT">
        <shortcut type="KEY" ctrl="true" alt="true" key="d"/>
      </action>
    </gesture>
  </gestures>
</toucheegg>
EOF
  # 系统服务在则用系统服务；否则用户会话自启
  if systemctl list-unit-files 2>/dev/null | grep -q '^touchegg'; then
    systemctl enable --now touchegg 2>/dev/null || true
    log "touchegg 系统服务已启用（三指上/下=显示桌面，三指左右=切工作区，四指捏合=Show Desktop）"
  else
    U="${OLP_USER:-olp}"
    HDIR=$(getent passwd "$U" | cut -d: -f6)
    if [ -n "$HDIR" ]; then
      mkdir -p "$HDIR/.config/touchegg" "$HDIR/.config/autostart"
      cp /etc/touchegg/touchegg.xml "$HDIR/.config/touchegg/touchegg.xml"
      printf '[Desktop Entry]\nType=Application\nName=Touchegg\nExec=touchegg\nTerminal=false\n' \
        > "$HDIR/.config/autostart/touchegg.desktop"
      chown -R "$U":"$U" "$HDIR/.config/touchegg" "$HDIR/.config/autostart" 2>/dev/null || true
    fi
    log "touchegg 已配置为用户会话自启"
  fi
else
  log "touchegg 不可用（跳过手势，滚动方向配置不受影响）"
fi

# ---- 3. 一键切换脚本：macOS 手感 ↔ Windows 手感 ----
cat > /usr/local/bin/olp-input-mode <<'EOF'
#!/bin/sh
# 用法: olp-input-mode mac|win  （切换后重新登录生效）
MODE="${1:-}"
case "$MODE" in
  mac|macos) MODE=macos ;;
  win|windows) MODE=windows ;;
  *) echo "用法: olp-input-mode mac|win"; exit 1 ;;
esac
if [ "$MODE" = macos ]; then NAT=true; TAP=true; else NAT=false; TAP=false; fi
cat > /etc/X11/xorg.conf.d/30-olp-input.conf <<XEOF
Section "InputClass"
    Identifier "olp touchpad macos-like"
    MatchIsTouchpad "true"
    Option "NaturalScrolling" "$NAT"
    Option "Tapping" "$TAP"
    Option "TappingDrag" "$NAT"
    Option "ScrollMethod" "two-finger"
    Option "DisableWhileTyping" "true"
EndSection
Section "InputClass"
    Identifier "olp mouse wheel macos-like"
    MatchIsPointer "true"
    Option "NaturalScrolling" "$NAT"
EndSection
XEOF
echo "已切换为 $MODE 手感，重新登录（或重启 X）后生效。"
EOF
chmod +x /usr/local/bin/olp-input-mode

log "完成（$STYLE 手感；切换: olp-input-mode mac|win）"
exit 0
