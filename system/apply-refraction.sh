#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS 3.0.5 Master Orchestrator (Single Source of Truth: ISO + OTA)
# ==============================================================================
export OS_VER="3.0.5"
export SHELL_DEB_VER="3.0.5"
export CURSOR_PX="16"
export REPO="XeeksSID/refraction-os"
export SKEL_CFG="/etc/skel/.config"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE_FLAG="iso"
UNLOCK_BOOT="false"
for arg in "$@"; do
  case "$arg" in
    --mode=ota)    MODE_FLAG="ota" ;;
    --mode=iso)    MODE_FLAG="iso" ;;
    --unlock-boot) UNLOCK_BOOT="true" ;;
  esac
done
export MODE_FLAG UNLOCK_BOOT

USER_NAME="${REFRACTION_USER:-}"
if [ -z "$USER_NAME" ] && [ "$MODE_FLAG" = "ota" ]; then
  USER_NAME=$(awk -F: '$3 >= 1000 && $3 < 65000 && $6 ~ /^\/home\// { print $1; exit }' /etc/passwd || true)
fi
USER_HOME="${REFRACTION_HOME:-}"
if [ -z "$USER_HOME" ] && [ -n "$USER_NAME" ]; then
  USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6 || true)
fi
export USER_NAME USER_HOME

# Keep BOOT_LOCKED=true on OTA so GRUB/Plymouth/initramfs stay untouched
mkdir -p /etc/refraction /var/backups/refraction /usr/local/sbin
MACHINE_CONF="/etc/refraction/machine.conf"
if [ ! -f "$MACHINE_CONF" ] && [ "$MODE_FLAG" = "ota" ]; then
  cat << 'EOF' > "$MACHINE_CONF"
CHANNEL=stable
BOOT_LOCKED=true
EOF
fi
CHANNEL="stable"
BOOT_LOCKED="true"
if [ -f "$MACHINE_CONF" ]; then
  # shellcheck disable=SC1090
  source "$MACHINE_CONF"
fi
export CHANNEL BOOT_LOCKED MACHINE_CONF

echo "=== [Refraction OS v${OS_VER}] Unified Apply (mode=${MODE_FLAG}, channel=${CHANNEL}, boot_locked=${BOOT_LOCKED}) ==="

# Crash-safe rollback helper (restores last-good.tar.gz or a specific versioned snapshot path)
cat << 'EOF' > /usr/local/sbin/refraction-rollback
#!/bin/bash
set -euo pipefail
SNAP="${1:-/var/backups/refraction/last-good.tar.gz}"
if [ ! -f "$SNAP" ]; then
  echo "No rollback snapshot found at $SNAP"
  ls -lh /var/backups/refraction/*.tar.gz 2>/dev/null || true
  exit 1
fi
echo "==> Restoring Refraction OS snapshot: $SNAP"
tar -xzf "$SNAP" -C /
rm -f /var/backups/refraction/.update-in-progress
systemctl daemon-reload 2>/dev/null || true
echo "==> Rollback complete. Reboot to apply restored configs."
EOF
chmod 755 /usr/local/sbin/refraction-rollback

IN_PROGRESS="/var/backups/refraction/.update-in-progress"
if [ "$MODE_FLAG" = "ota" ]; then
  if [ -f "$IN_PROGRESS" ]; then
    echo "==> Previous update did not finish; preserving existing last-good.tar.gz backup!"
  else
    BACKUP_ITEMS=()
    for p in \
      /etc/skel/.config \
      /etc/gtk-3.0 \
      /etc/gtk-4.0 \
      /etc/systemd/user \
      /etc/refraction/version \
      /usr/local/bin \
      /usr/local/lib/refraction/refraction-studio.py \
      /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so; do
      [ -e "$p" ] && BACKUP_ITEMS+=("${p#/}")
    done
    if [ -n "$USER_HOME" ] && [ -d "$USER_HOME/.config" ]; then
      for up in wayfire.ini gtk-3.0 gtk-4.0; do
        [ -e "$USER_HOME/.config/$up" ] && BACKUP_ITEMS+=("${USER_HOME#/}/.config/$up")
      done
      [ -f "$USER_HOME/.bash_profile" ] && BACKUP_ITEMS+=("${USER_HOME#/}/.bash_profile")
    fi
    if [ "${#BACKUP_ITEMS[@]}" -gt 0 ]; then
      PREV_VER=$(cat /etc/refraction/version 2>/dev/null | tr -cd '0-9A-Za-z._-' || echo "unknown")
      STAMP=$(date +%Y%m%d-%H%M%S)
      SNAP_FILE="/var/backups/refraction/backup-v${PREV_VER}-${STAMP}.tar.gz"
      tar -czf "$SNAP_FILE" -C / "${BACKUP_ITEMS[@]}" 2>/dev/null || true
      cp -f "$SNAP_FILE" /var/backups/refraction/last-good.tar.gz
      # Keep the 5 most recent versioned backups
      ls -1t /var/backups/refraction/backup-*.tar.gz 2>/dev/null | tail -n +6 | xargs -r rm -f || true
      echo "==> Saved versioned backup: $SNAP_FILE (also linked to last-good.tar.gz)"
    fi
  fi
  touch "$IN_PROGRESS"
fi

bash "$SCRIPT_DIR/01-core-os.sh"

# ==============================================================================
# Patched Wayfire 0.9.0 Traffic-Light Decoration Plugin (Atomic mv -f: Zero SIGBUS)
# Gives SumatraPDF, VLC & Gemini exact 12px (6px radius) macOS traffic lights
# ==============================================================================
if [ -f /usr/share/refraction/libdecoration.so ] && [ -d /usr/lib/x86_64-linux-gnu/wayfire ]; then
  echo "==> Atomically activating patched Wayfire 12px macOS traffic-light decoration plugin..."
  dpkg-divert --package refraction-shell --add --rename \
    --divert /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.orig \
    /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so 2>/dev/null || true
  cp -f /usr/share/refraction/libdecoration.so /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new
  chmod 644 /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new
  mv -f /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so
fi

# ==============================================================================
# Native Liquid Glass Wi-Fi & Bluetooth + BlueZ Battery1 & Auto-Connect Config
# ==============================================================================
echo "==> Enabling BlueZ Battery1 reporting, auto-connect & native Liquid Glass Wi-Fi/BT..."
mkdir -p /etc/bluetooth
cat << 'EOF' > /etc/bluetooth/main.conf
[General]
Experimental = true
FastConnectable = true

[Policy]
AutoEnable = true
ReconnectAttempts = 7
ReconnectIntervals = 1, 2, 4, 8, 16, 32, 64
EOF

if [ "$MODE_FLAG" = "ota" ]; then
  systemctl restart bluetooth.service 2>/dev/null || true
  sleep 0.6
  if command -v bluetoothctl >/dev/null 2>&1; then
    while read -r _ mac _; do
      [ -n "$mac" ] && bluetoothctl trust "$mac" >/dev/null 2>&1 || true
    done < <(bluetoothctl devices Paired 2>/dev/null || true)
  fi
fi

if [ -x /usr/bin/refraction-connectivity ]; then
  cat << EOF > /usr/local/bin/refraction-wifi
#!/bin/bash
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_SHELL_INTEGRATION=layer-shell
export XCURSOR_THEME=Bibata-Modern-Classic
export XCURSOR_SIZE=${CURSOR_PX}
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity wifi "\$@"
EOF
  chmod 755 /usr/local/bin/refraction-wifi

  cat << EOF > /usr/local/bin/refraction-bluetooth
#!/bin/bash
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_SHELL_INTEGRATION=layer-shell
export XCURSOR_THEME=Bibata-Modern-Classic
export XCURSOR_SIZE=${CURSOR_PX}
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity bluetooth "\$@"
EOF
  chmod 755 /usr/local/bin/refraction-bluetooth
fi

# ==============================================================================
# Exact macOS HIG 12px (6px radius) Traffic Lights + 28px Titlebar Ratio Everywhere
# ==============================================================================
echo "==> Locking ${CURSOR_PX}px cursor, uniform 12px (6px radius) macOS traffic lights & 28px bar ratio..."
command -v xrdb >/dev/null 2>&1 || apt-get install -y --no-install-recommends x11-xserver-utils 2>/dev/null || true

sed -i '/^XCURSOR_THEME=/d; /^XCURSOR_SIZE=/d' /etc/environment 2>/dev/null || true
printf 'XCURSOR_THEME=Bibata-Modern-Classic\nXCURSOR_SIZE=%s\n' "${CURSOR_PX}" >> /etc/environment

mkdir -p /etc/systemd/user.conf.d /etc/systemd/user/refraction-shell.service.d
cat << EOF > /etc/systemd/user.conf.d/99-refraction-cursor.conf
[Manager]
DefaultEnvironment="XCURSOR_THEME=Bibata-Modern-Classic" "XCURSOR_SIZE=${CURSOR_PX}"
EOF

cat << EOF > /etc/systemd/user/refraction-shell.service.d/99-refraction-prio.conf
[Service]
Nice=-5
CPUWeight=200
IOSchedulingClass=best-effort
IOSchedulingPriority=0
KillMode=process
Environment=XCURSOR_THEME=Bibata-Modern-Classic
Environment=XCURSOR_SIZE=${CURSOR_PX}
EOF

if [ -f /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override ]; then
  sed -i "s/^cursor-size=.*/cursor-size=${CURSOR_PX}/" /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
  glib-compile-schemas /usr/share/glib-2.0/schemas/ || true
fi

# Live theme switcher synced to exact macOS 12px (6px radius) CSS & float RGBA Wayfire colors
cat << 'THEMEEOF' > /usr/local/bin/refraction-apply-theme
#!/bin/bash
set -euo pipefail
CFG="$HOME/.config/refraction/theme.json"
[ -f "$CFG" ] || exit 0
MODE=$(jq -r '.mode // "dark"' "$CFG" 2>/dev/null || echo "dark")
WP=$(jq -r '.wallpaper // "/usr/share/backgrounds/refraction/misty-forest.png"' "$CFG" 2>/dev/null)
WP="${WP/#\~/$HOME}"
if [ -f "$WP" ]; then
  pkill -x swaybg 2>/dev/null || true
  nohup swaybg -i "$WP" -m fill >/dev/null 2>&1 &
fi
if [ "$MODE" = "light" ]; then
  GTK_THEME="Adwaita"; DARK_FLAG=0; SCHEME="prefer-light"
  TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
  WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
else
  GTK_THEME="Adwaita-dark"; DARK_FLAG=1; SCHEME="prefer-dark"
  TB_BG="#151b24"; TB_INACT="#10151d"; TB_FG="#e2e8f0"; TB_BORDER="rgba(240, 244, 248, 0.10)"
  WF_ACT="0.082 0.106 0.141 1.0"; WF_INACT="0.063 0.082 0.114 1.0"
fi
for gtkver in gtk-3.0 gtk-4.0; do
  mkdir -p "$HOME/.config/$gtkver"
  cat << INIEOF > "$HOME/.config/$gtkver/settings.ini"
[Settings]
gtk-theme-name=${GTK_THEME}
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=Inter 10
gtk-application-prefer-dark-theme=${DARK_FLAG}
gtk-cursor-theme-name=Bibata-Modern-Classic
gtk-cursor-theme-size=16
gtk-decoration-layout=:minimize,maximize,close
INIEOF
  cat << CSSEOF > "$HOME/.config/$gtkver/gtk.css"
headerbar, .titlebar {
  background-color: ${TB_BG};
  background-image: none;
  color: ${TB_FG};
  border-bottom: 1px solid ${TB_BORDER};
  box-shadow: none;
  min-height: 28px;
  padding: 0 10px;
  font-family: "Inter", sans-serif;
  font-weight: 500;
}
headerbar:backdrop, .titlebar:backdrop {
  background-color: ${TB_INACT};
  color: alpha(${TB_FG}, 0.60);
}
headerbar button.titlebutton, .titlebar button.titlebutton,
headerbar windowcontrols > button, .titlebar windowcontrols > button,
windowcontrols > button {
  min-width: 10px;
  min-height: 10px;
  padding: 0;
  margin: 0 4px;
  border-radius: 999px;
  border: 1px solid rgba(0, 0, 0, 0.22);
  box-shadow: none;
  outline: none;
  background-image: none;
  color: transparent;
  font-size: 0;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
  transition: background-color 110ms ease, border-color 110ms ease;
}
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover,
headerbar button.titlebutton:active, .titlebar button.titlebutton:active,
headerbar button.titlebutton:backdrop, .titlebar button.titlebutton:backdrop,
windowcontrols > button:hover, windowcontrols > button:active, windowcontrols > button:backdrop {
  box-shadow: none;
  outline: none;
  background-image: none;
  color: transparent;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
}
headerbar button.titlebutton image, .titlebar button.titlebutton image,
headerbar button.titlebutton:hover image, .titlebar button.titlebutton:hover image,
headerbar button.titlebutton:active image, .titlebar button.titlebutton:active image,
windowcontrols > button > image, windowcontrols > button:hover > image, windowcontrols > button:active > image {
  opacity: 0;
  min-width: 0;
  min-height: 0;
  color: transparent;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
}
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize, windowcontrols > button.minimize {
  background-color: #febc2e;
  border-color: rgba(165, 110, 0, 0.36);
}
headerbar button.titlebutton.minimize:hover, .titlebar button.titlebutton.minimize:hover, windowcontrols > button.minimize:hover {
  background-color: #ffd966;
  border-color: rgba(255, 240, 175, 0.90);
}
headerbar button.titlebutton.minimize:active, .titlebar button.titlebutton.minimize:active, windowcontrols > button.minimize:active {
  background-color: #c98a0e;
  border-color: rgba(120, 75, 0, 0.60);
}
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize, windowcontrols > button.maximize {
  background-color: #28c840;
  border-color: rgba(14, 120, 28, 0.36);
}
headerbar button.titlebutton.maximize:hover, .titlebar button.titlebutton.maximize:hover, windowcontrols > button.maximize:hover {
  background-color: #52e86a;
  border-color: rgba(170, 255, 184, 0.90);
}
headerbar button.titlebutton.maximize:active, .titlebar button.titlebutton.maximize:active, windowcontrols > button.maximize:active {
  background-color: #19942c;
  border-color: rgba(10, 88, 22, 0.60);
}
headerbar button.titlebutton.close, .titlebar button.titlebutton.close, windowcontrols > button.close {
  background-color: #ff5f57;
  border-color: rgba(178, 36, 30, 0.36);
}
headerbar button.titlebutton.close:hover, .titlebar button.titlebutton.close:hover, windowcontrols > button.close:hover {
  background-color: #ff8882;
  border-color: rgba(255, 195, 190, 0.90);
}
headerbar button.titlebutton.close:active, .titlebar button.titlebutton.close:active, windowcontrols > button.close:active {
  background-color: #cc362f;
  border-color: rgba(120, 20, 16, 0.60);
}
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton,
windowcontrols:backdrop > button {
  background-color: alpha(${TB_FG}, 0.22);
  border-color: alpha(${TB_FG}, 0.12);
  color: transparent;
}
headerbar:backdrop button.titlebutton.minimize:hover, .titlebar:backdrop button.titlebutton.minimize:hover, windowcontrols:backdrop > button.minimize:hover {
  background-color: #febc2e;
}
headerbar:backdrop button.titlebutton.maximize:hover, .titlebar:backdrop button.titlebutton.maximize:hover, windowcontrols:backdrop > button.maximize:hover {
  background-color: #28c840;
}
headerbar:backdrop button.titlebutton.close:hover, .titlebar:backdrop button.titlebutton.close:hover, windowcontrols:backdrop > button.close:hover {
  background-color: #ff5f57;
}
CSSEOF
done
if [ -f "$HOME/.config/wayfire.ini" ]; then
  sed -i "s|^active_color = .*|active_color = ${WF_ACT}|; s|^inactive_color = .*|inactive_color = ${WF_INACT}|" "$HOME/.config/wayfire.ini"
fi
gsettings set org.gnome.desktop.interface color-scheme "$SCHEME" 2>/dev/null || true
gsettings set org.gnome.desktop.interface cursor-size 16 2>/dev/null || true
gsettings set org.gnome.desktop.wm.preferences button-layout ":minimize,maximize,close" 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
/usr/bin/refraction-ctl reload-theme 2>/dev/null || true
THEMEEOF
chmod 755 /usr/local/bin/refraction-apply-theme

if [ -f /usr/local/bin/refraction-session-start ]; then
  sed -i \
    -e "s|^export XCURSOR_THEME=.*|export XCURSOR_THEME=Bibata-Modern-Classic|" \
    -e "s|^export XCURSOR_SIZE=.*|export XCURSOR_SIZE=${CURSOR_PX}|" \
    /usr/local/bin/refraction-session-start
  if ! grep -q 'gsettings set org.gnome.desktop.interface cursor-size' /usr/local/bin/refraction-session-start; then
    sed -i "/^export XCURSOR_SIZE=/a gsettings set org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Classic' 2>/dev/null || true\ngsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true" \
      /usr/local/bin/refraction-session-start
  else
    sed -i "s/cursor-size [0-9]\+/cursor-size ${CURSOR_PX}/g" /usr/local/bin/refraction-session-start
  fi
fi

# Patch Brave, Edge & PDF wrappers (16px cursor, Nice +5 / ionice isolation & WaylandWindowDecorations)
patch_browser_wrapper() {
  local F="$1"
  local IS_BROWSER="${2:-1}"
  [ -f "$F" ] || return 0
  local TMP
  TMP=$(mktemp "${F}.XXXXXX")
  awk -v cpx="${CURSOR_PX}" -v isb="${IS_BROWSER}" '
    /# refraction-cursor-lock/ { next }
    /# refraction-prio-lock/ { next }
    NR == 1 {
      print
      print "export XCURSOR_THEME=Bibata-Modern-Classic # refraction-cursor-lock"
      print "export XCURSOR_SIZE=" cpx " # refraction-cursor-lock"
      if (isb == "1") {
        print "renice -n 5 $$ >/dev/null 2>&1 || true # refraction-prio-lock"
        print "ionice -c 2 -n 6 -p $$ >/dev/null 2>&1 || true # refraction-prio-lock"
      }
      next
    }
    /microsoft-edge-stable|sumatrapdf/ {
      print "[ -f \"$HOME/.Xresources\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"$HOME/.Xresources\" >/dev/null 2>&1 || true # refraction-cursor-lock"
    }
    {
      if (isb == "1" && $0 ~ /--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization/ && $0 !~ /WaylandWindowDecorations/) {
        sub(/--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization/, "--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization,WaylandWindowDecorations")
      }
      print
    }
  ' "$F" > "$TMP"
  mv -f "$TMP" "$F"
  chmod 755 "$F"
}

patch_browser_wrapper /usr/local/bin/refraction-brave 1
patch_browser_wrapper /usr/local/bin/refraction-edge 1
patch_browser_wrapper /usr/local/bin/refraction-pdf 0

# Rewrite refraction-gemini onto XWayland so Wayfire draws a solid 28px bar with 12px traffic lights
cat << 'GEMEOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
export XCURSOR_THEME=Bibata-Modern-Classic # refraction-cursor-lock
export XCURSOR_SIZE=__CURSOR_PX__ # refraction-cursor-lock
renice -n 5 $$ >/dev/null 2>&1 || true # refraction-prio-lock
ionice -c 2 -n 6 -p $$ >/dev/null 2>&1 || true # refraction-prio-lock
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
[ -f "$HOME/.Xresources" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge "$HOME/.Xresources" >/dev/null 2>&1 || true # refraction-cursor-lock
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
GEMINI_CACHE=83886080
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
/usr/bin/brave-browser \
  --ozone-platform=x11 --password-store=basic --ignore-gpu-blocklist \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="${GEMINI_CACHE}" \
  --user-data-dir="$HOME/.local/share/refraction-gemini" \
  --app=https://gemini.google.com --class=refraction-gemini "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "refraction-gemini" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
GEMEOF
sed -i "s/__CURSOR_PX__/${CURSOR_PX}/g" /usr/local/bin/refraction-gemini
chmod 755 /usr/local/bin/refraction-gemini

write_macos_gtk_css() {
  local H="$1"
  local MODE="dark"
  if [ -f "$H/.config/refraction/theme.json" ] && command -v jq >/dev/null 2>&1; then
    MODE=$(jq -r '.mode // "dark"' "$H/.config/refraction/theme.json" 2>/dev/null || echo "dark")
  fi
  local TB_BG="#151b24" TB_INACT="#10151d" TB_FG="#e2e8f0" TB_BORDER="rgba(240, 244, 248, 0.10)"
  if [ "$MODE" = "light" ]; then
    TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
  fi
  for gtkver in gtk-3.0 gtk-4.0; do
    mkdir -p "$H/.config/$gtkver"
    cat << CSSEOF > "$H/.config/$gtkver/gtk.css"
headerbar, .titlebar {
  background-color: ${TB_BG};
  background-image: none;
  color: ${TB_FG};
  border-bottom: 1px solid ${TB_BORDER};
  box-shadow: none;
  min-height: 28px;
  padding: 0 10px;
  font-family: "Inter", sans-serif;
  font-weight: 500;
}
headerbar:backdrop, .titlebar:backdrop {
  background-color: ${TB_INACT};
  color: alpha(${TB_FG}, 0.60);
}
headerbar button.titlebutton, .titlebar button.titlebutton,
headerbar windowcontrols > button, .titlebar windowcontrols > button,
windowcontrols > button {
  min-width: 10px;
  min-height: 10px;
  padding: 0;
  margin: 0 4px;
  border-radius: 999px;
  border: 1px solid rgba(0, 0, 0, 0.22);
  box-shadow: none;
  outline: none;
  background-image: none;
  color: transparent;
  font-size: 0;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
  transition: background-color 110ms ease, border-color 110ms ease;
}
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover,
headerbar button.titlebutton:active, .titlebar button.titlebutton:active,
headerbar button.titlebutton:backdrop, .titlebar button.titlebutton:backdrop,
windowcontrols > button:hover, windowcontrols > button:active, windowcontrols > button:backdrop {
  box-shadow: none;
  outline: none;
  background-image: none;
  color: transparent;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
}
headerbar button.titlebutton image, .titlebar button.titlebutton image,
headerbar button.titlebutton:hover image, .titlebar button.titlebutton:hover image,
headerbar button.titlebutton:active image, .titlebar button.titlebutton:active image,
windowcontrols > button > image, windowcontrols > button:hover > image, windowcontrols > button:active > image {
  opacity: 0;
  min-width: 0;
  min-height: 0;
  color: transparent;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
}
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize, windowcontrols > button.minimize {
  background-color: #febc2e;
  border-color: rgba(165, 110, 0, 0.36);
}
headerbar button.titlebutton.minimize:hover, .titlebar button.titlebutton.minimize:hover, windowcontrols > button.minimize:hover {
  background-color: #ffd966;
  border-color: rgba(255, 240, 175, 0.90);
}
headerbar button.titlebutton.minimize:active, .titlebar button.titlebutton.minimize:active, windowcontrols > button.minimize:active {
  background-color: #c98a0e;
  border-color: rgba(120, 75, 0, 0.60);
}
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize, windowcontrols > button.maximize {
  background-color: #28c840;
  border-color: rgba(14, 120, 28, 0.36);
}
headerbar button.titlebutton.maximize:hover, .titlebar button.titlebutton.maximize:hover, windowcontrols > button.maximize:hover {
  background-color: #52e86a;
  border-color: rgba(170, 255, 184, 0.90);
}
headerbar button.titlebutton.maximize:active, .titlebar button.titlebutton.maximize:active, windowcontrols > button.maximize:active {
  background-color: #19942c;
  border-color: rgba(10, 88, 22, 0.60);
}
headerbar button.titlebutton.close, .titlebar button.titlebutton.close, windowcontrols > button.close {
  background-color: #ff5f57;
  border-color: rgba(178, 36, 30, 0.36);
}
headerbar button.titlebutton.close:hover, .titlebar button.titlebutton.close:hover, windowcontrols > button.close:hover {
  background-color: #ff8882;
  border-color: rgba(255, 195, 190, 0.90);
}
headerbar button.titlebutton.close:active, .titlebar button.titlebutton.close:active, windowcontrols > button.close:active {
  background-color: #cc362f;
  border-color: rgba(120, 20, 16, 0.60);
}
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton,
windowcontrols:backdrop > button {
  background-color: alpha(${TB_FG}, 0.22);
  border-color: alpha(${TB_FG}, 0.12);
  color: transparent;
}
headerbar:backdrop button.titlebutton.minimize:hover, .titlebar:backdrop button.titlebutton.minimize:hover, windowcontrols:backdrop > button.minimize:hover {
  background-color: #febc2e;
}
headerbar:backdrop button.titlebutton.maximize:hover, .titlebar:backdrop button.titlebutton.maximize:hover, windowcontrols:backdrop > button.maximize:hover {
  background-color: #28c840;
}
headerbar:backdrop button.titlebutton.close:hover, .titlebar:backdrop button.titlebutton.close:hover, windowcontrols:backdrop > button.close:hover {
  background-color: #ff5f57;
}
CSSEOF
  done
}

sync_browser_and_pdf_chrome() {
  local H="$1"
  command -v jq >/dev/null 2>&1 || return 0
  local pref
  for pref in \
    "$H/.config/BraveSoftware/Brave-Browser/Default/Preferences" \
    "$H"/.config/BraveSoftware/Brave-Browser/Profile*/Preferences \
    "$H/.config/microsoft-edge/Default/Preferences" \
    "$H"/.config/microsoft-edge/Profile*/Preferences; do
    [ -f "$pref" ] || continue
    local PTMP
    PTMP=$(mktemp "${pref}.XXXXXX")
    if jq -c '.browser.custom_chrome_frame = true | .extensions.theme.system_theme = 1' "$pref" > "$PTMP" 2>/dev/null; then
      mv -f "$PTMP" "$pref"
    else
      rm -f "$PTMP"
    fi
  done

  local GEM_PREF="$H/.local/share/refraction-gemini/Default/Preferences"
  mkdir -p "$(dirname "$GEM_PREF")"
  if [ ! -f "$GEM_PREF" ]; then
    printf '{"browser":{"custom_chrome_frame":false},"extensions":{"theme":{"system_theme":1}}}\n' > "$GEM_PREF"
  else
    local GTMP
    GTMP=$(mktemp "${GEM_PREF}.XXXXXX")
    if jq -c '.browser.custom_chrome_frame = false | .extensions.theme.system_theme = 1' "$GEM_PREF" > "$GTMP" 2>/dev/null; then
      mv -f "$GTMP" "$GEM_PREF"
    else
      rm -f "$GTMP"
    fi
  fi

  local SUM_CFG="$H/.config/SumatraPDF/SumatraPDF-settings.txt"
  if [ -f "$SUM_CFG" ]; then
    sed -i 's/^WindowState[[:space:]]*=[[:space:]]*3/WindowState = 1/' "$SUM_CFG"
    grep -q '^ShowCaption[[:space:]]*=' "$SUM_CFG" && sed -i 's/^ShowCaption[[:space:]]*=.*/ShowCaption = true/' "$SUM_CFG" || true
  fi
}

sync_home_cursor_and_motion() {
  local H="$1"
  [ -d "$H" ] || return 0
  [ -f "$H/.bash_profile" ] && sed -i "s/export XCURSOR_SIZE=[0-9]\+/export XCURSOR_SIZE=${CURSOR_PX}/g" "$H/.bash_profile"
  for gtkver in gtk-3.0 gtk-4.0; do
    [ -f "$H/.config/$gtkver/settings.ini" ] && sed -i "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" "$H/.config/$gtkver/settings.ini"
  done
  write_macos_gtk_css "$H"
  sync_browser_and_pdf_chrome "$H"

  local MODE="dark"
  if [ -f "$H/.config/refraction/theme.json" ] && command -v jq >/dev/null 2>&1; then
    MODE=$(jq -r '.mode // "dark"' "$H/.config/refraction/theme.json" 2>/dev/null || echo "dark")
  fi
  local WF_ACT="0.082 0.106 0.141 1.0" WF_INACT="0.063 0.082 0.114 1.0"
  if [ "$MODE" = "light" ]; then
    WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
  fi

  mkdir -p "$H/.icons/default"
  printf '[Icon Theme]\nInherits=Bibata-Modern-Classic\n' > "$H/.icons/default/index.theme"

  if [ -f "$H/.config/wayfire.ini" ]; then
    local WF_TMP
    WF_TMP=$(mktemp "$H/.config/wayfire.ini.XXXXXX")
    awk -v cpx="${CURSOR_PX}" -v wfa="${WF_ACT}" -v wfi="${WF_INACT}" '
      function flush_missing(s) {
        if (s == "[input]") {
          if (!seen_cursor_size) print "cursor_size = " cpx
        } else if (s == "[blur]") {
          if (!seen_kdegrade) print "kawase_degrade = 4"
          if (!seen_kiter) print "kawase_iterations = 1"
          if (!seen_koff) print "kawase_offset = 1.8"
        } else if (s == "[animate]") {
          if (!seen_open) print "open_animation = zoom"
          if (!seen_close) print "close_animation = zoom"
          if (!seen_min) print "minimize_animation = zoom"
          if (!seen_anim_dur) print "duration = 220ms sigmoid"
          if (!seen_startup) print "startup_duration = 220"
        } else if (s == "[grid]") {
          if (!seen_grid_dur) print "duration = 200ms sigmoid"
        } else if (s == "[switcher]") {
          if (!seen_sw_dur) print "duration = 150ms sigmoid"
          if (!seen_sw_init) print "initial_animation = 130ms sigmoid"
        }
      }
      /^\[decoration\]/ {
        flush_missing(sec)
        sec = "[decoration]"
        skip_deco = 1
        next
      }
      /^\[/ {
        if (!skip_deco) flush_missing(sec)
        skip_deco = 0
        sec = $0
        print
        next
      }
      skip_deco { next }
      sec == "[input]" && /^cursor_size[[:space:]]*=/ { print "cursor_size = " cpx; seen_cursor_size=1; next }
      sec == "[blur]" && /^kawase_degrade[[:space:]]*=/ { print "kawase_degrade = 4"; seen_kdegrade=1; next }
      sec == "[blur]" && /^kawase_iterations[[:space:]]*=/ { print "kawase_iterations = 1"; seen_kiter=1; next }
      sec == "[blur]" && /^kawase_offset[[:space:]]*=/ { print "kawase_offset = 1.8"; seen_koff=1; next }
      sec == "[animate]" && /^open_animation[[:space:]]*=/ { print "open_animation = zoom"; seen_open=1; next }
      sec == "[animate]" && /^close_animation[[:space:]]*=/ { print "close_animation = zoom"; seen_close=1; next }
      sec == "[animate]" && /^minimize_animation[[:space:]]*=/ { print "minimize_animation = zoom"; seen_min=1; next }
      sec == "[animate]" && /^duration[[:space:]]*=/ { print "duration = 220ms sigmoid"; seen_anim_dur=1; next }
      sec == "[animate]" && /^startup_duration[[:space:]]*=/ { print "startup_duration = 220"; seen_startup=1; next }
      sec == "[grid]" && /^duration[[:space:]]*=/ { print "duration = 200ms sigmoid"; seen_grid_dur=1; next }
      sec == "[switcher]" && /^duration[[:space:]]*=/ { print "duration = 150ms sigmoid"; seen_sw_dur=1; next }
      sec == "[switcher]" && /^initial_animation[[:space:]]*=/ { print "initial_animation = 130ms sigmoid"; seen_sw_init=1; next }
      sec == "[command]" && /^binding_taskview[[:space:]]*=/ { print "binding_taskview = <super> KEY_TAB | swipe up 3"; next }
      sec == "[command]" && /^binding_showdesk[[:space:]]*=/ { print "binding_showdesk = <super> KEY_D | swipe down 3"; next }
      { print }
      END {
        if (!skip_deco) flush_missing(sec)
        print ""
        print "[decoration]"
        print "active_color = " wfa
        print "inactive_color = " wfi
        print "border_size = 1"
        print "title_height = 28"
        print "font = Inter 8.5"
        print "button_order = minimize maximize close"
        print "ignore_views = (app_id contains \"edge\") | (app_id contains \"Edge\") | (app_id contains \"msedge\") | (app_id contains \"brave\") | (app_id contains \"Brave\") | (app_id is \"foot\") | (app_id is \"Foot\")"
      }
    ' "$H/.config/wayfire.ini" > "$WF_TMP"
    mv -f "$WF_TMP" "$H/.config/wayfire.ini"
  fi
  printf 'Xcursor.theme: Bibata-Modern-Classic\nXcursor.size: %s\n' "${CURSOR_PX}" > "$H/.Xresources"
}

sync_home_cursor_and_motion "/etc/skel"

# Also sync /etc/gtk-3.0 and /etc/gtk-4.0 so 01-core-os.sh's old symbol CSS never leaks back
for gtkver in gtk-3.0 gtk-4.0; do
  mkdir -p "/etc/$gtkver"
  [ -f "/etc/$gtkver/settings.ini" ] && sed -i "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" "/etc/$gtkver/settings.ini"
  cp -f "/etc/skel/.config/$gtkver/gtk.css" "/etc/$gtkver/gtk.css"
done

if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    sync_home_cursor_and_motion "$uhome"
    chown "$uname:$uname" "$uhome/.Xresources" "$uhome/.bash_profile" "$uhome/.config/wayfire.ini" 2>/dev/null || true
    chown -R "$uname:$uname" \
      "$uhome/.config/gtk-3.0" "$uhome/.config/gtk-4.0" "$uhome/.icons" \
      "$uhome/.local/share/refraction-gemini" 2>/dev/null || true
    [ -d "$uhome/.config/BraveSoftware" ] && chown -R "$uname:$uname" "$uhome/.config/BraveSoftware" 2>/dev/null || true
    [ -d "$uhome/.config/microsoft-edge" ] && chown -R "$uname:$uname" "$uhome/.config/microsoft-edge" 2>/dev/null || true
    [ -d "$uhome/.config/SumatraPDF" ] && chown -R "$uname:$uname" "$uhome/.config/SumatraPDF" 2>/dev/null || true

    if [ -d "/run/user/$uid" ]; then
      LIVE_XD=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|' || true)
      su - "$uname" -c "
        export XDG_RUNTIME_DIR=/run/user/$uid
        export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus
        export DISPLAY='${LIVE_XD}'
        export XCURSOR_THEME=Bibata-Modern-Classic
        export XCURSOR_SIZE=${CURSOR_PX}
        gsettings set org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Classic' 2>/dev/null || true
        gsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true
        gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close' 2>/dev/null || true
        dbus-update-activation-environment --systemd XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true
        systemctl --user set-environment XCURSOR_THEME=Bibata-Modern-Classic XCURSOR_SIZE=${CURSOR_PX} 2>/dev/null || true
        systemctl --user daemon-reload 2>/dev/null || true
        systemctl --user try-restart xdg-desktop-portal-gtk.service 2>/dev/null || true
        [ -n \"\$DISPLAY\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"\$HOME/.Xresources\" >/dev/null 2>&1 || true
      " >/dev/null 2>&1 || true
    fi
  done < /etc/passwd
fi

bash "$SCRIPT_DIR/02-hardware-adapt.sh"
bash "$SCRIPT_DIR/03-boot-policy.sh"

echo "${OS_VER}" > /etc/refraction/version
rm -f "$IN_PROGRESS"
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
