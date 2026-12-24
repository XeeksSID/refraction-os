#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS 3.0.7 Master Orchestrator (Single Source of Truth: ISO + OTA)
# ==============================================================================
export OS_VER="3.0.7"
export SHELL_DEB_VER="3.0.7"
export CURSOR_THEME="Refraction-Mac"
export CURSOR_PX="16"
export REPO="XeeksSID/refraction-os"
export SKEL_CFG="/etc/skel/.config"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE_FLAG="iso"
UNLOCK_BOOT="false"
for arg in "$@"; do
  case "$arg" in
    --mode=ota) MODE_FLAG="ota" ;;
    --mode=iso) MODE_FLAG="iso" ;;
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

# Crash-safe rollback helper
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
      /etc/refraction/window-buttons.conf \
      /usr/share/refraction/buttons \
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
      ls -lt /var/backups/refraction/backup-*.tar.gz 2>/dev/null | tail -n +6 | xargs -r rm -f || true
      echo "==> Saved versioned backup: $SNAP_FILE"
    fi
  fi
  touch "$IN_PROGRESS"
fi

bash "$SCRIPT_DIR/01-core-os.sh"

# ==============================================================================
# 1. Single Source of Truth: /etc/refraction/window-buttons.conf + 16x16 SVG Sync
# ==============================================================================
echo "==> Installing OS-wide window-buttons.conf & SVG refraction-sync-buttons..."
if [ -f "$SCRIPT_DIR/window-buttons.conf" ]; then
  cp -f "$SCRIPT_DIR/window-buttons.conf" /etc/refraction/window-buttons.conf
elif [ "$MODE_FLAG" = "ota" ] && curl -fsSL \
  -H "Accept: application/vnd.github.raw+json" \
  -H "User-Agent: RefractionOTA" \
  "https://api.github.com/repos/${REPO}/contents/system/window-buttons.conf" \
  -o /etc/refraction/window-buttons.conf.tmp 2>/dev/null; then
  mv -f /etc/refraction/window-buttons.conf.tmp /etc/refraction/window-buttons.conf
else
  cat << 'EOF' > /etc/refraction/window-buttons.conf
GTK_BUTTON_DIAMETER=12
BUTTON_DIAMETER=18
BUTTON_GAP=8
TITLEBAR_HEIGHT=28
TITLE_FONT="Inter 8.5"
MIN_COLOR="#febc2e"
MIN_HOVER="#ffd966"
MIN_ACTIVE="#c98a0e"
MAX_COLOR="#28c840"
MAX_HOVER="#52e86a"
MAX_ACTIVE="#19942c"
CLOSE_COLOR="#ff5f57"
CLOSE_HOVER="#ff8882"
CLOSE_ACTIVE="#cc362f"
EOF
fi
chmod 644 /etc/refraction/window-buttons.conf

cat << 'SYNCEOF' > /usr/local/bin/refraction-sync-buttons
#!/bin/bash
set -euo pipefail

CONF="/etc/refraction/window-buttons.conf"
BTN_DIR="/usr/share/refraction/buttons"
GTK_BUTTON_DIAMETER=12
BUTTON_DIAMETER=18
BUTTON_GAP=8
TITLEBAR_HEIGHT=28
TITLE_FONT="Inter 8.5"
MIN_COLOR="#febc2e"; MIN_HOVER="#ffd966"; MIN_ACTIVE="#c98a0e"
MAX_COLOR="#28c840"; MAX_HOVER="#52e86a"; MAX_ACTIVE="#19942c"
CLOSE_COLOR="#ff5f57"; CLOSE_HOVER="#ff8882"; CLOSE_ACTIVE="#cc362f"
# shellcheck disable=SC1090
[ -f "$CONF" ] && source "$CONF"

CURSOR_THEME="Refraction-Mac"
[ -d "/usr/share/icons/Refraction-Mac" ] || CURSOR_THEME="Bibata-Modern-Classic"
CURSOR_PX=16
BOX=$(( GTK_BUTTON_DIAMETER > 16 ? GTK_BUTTON_DIAMETER : 16 ))
SVG_CX=$(awk -v b="$BOX" 'BEGIN { printf "%.2f", b / 2.0 }')
SVG_R=$(awk -v d="$GTK_BUTTON_DIAMETER" 'BEGIN { printf "%.2f", (d - 1.0) / 2.0 }')
MARGIN_X=$(( (BUTTON_GAP - (BOX - GTK_BUTTON_DIAMETER)) / 2 ))
[ "$MARGIN_X" -lt 0 ] && MARGIN_X=0
OVERRIDE_MODE="${1:-}"

make_svg() {
  local FILE="$1" FILL="$2" FOP="$3" STROKE="$4" SOP="$5"
  cat << SVGEOF > "$FILE"
<svg xmlns="http://www.w3.org/2000/svg" width="${BOX}" height="${BOX}" viewBox="0 0 ${BOX} ${BOX}"><circle cx="${SVG_CX}" cy="${SVG_CX}" r="${SVG_R}" fill="${FILL}" fill-opacity="${FOP}" stroke="${STROKE}" stroke-opacity="${SOP}" stroke-width="1"/></svg>
SVGEOF
  chmod 644 "$FILE"
}

generate_svgs() {
  mkdir -p "$BTN_DIR"
  make_svg "$BTN_DIR/min.svg"            "$MIN_COLOR"   "1"    "#000000" "0.22"
  make_svg "$BTN_DIR/min-hover.svg"      "$MIN_HOVER"   "1"    "#000000" "0.34"
  make_svg "$BTN_DIR/min-active.svg"     "$MIN_ACTIVE"  "1"    "#000000" "0.45"
  make_svg "$BTN_DIR/max.svg"            "$MAX_COLOR"   "1"    "#000000" "0.22"
  make_svg "$BTN_DIR/max-hover.svg"      "$MAX_HOVER"   "1"    "#000000" "0.34"
  make_svg "$BTN_DIR/max-active.svg"     "$MAX_ACTIVE"  "1"    "#000000" "0.45"
  make_svg "$BTN_DIR/close.svg"          "$CLOSE_COLOR" "1"    "#000000" "0.22"
  make_svg "$BTN_DIR/close-hover.svg"    "$CLOSE_HOVER" "1"    "#000000" "0.34"
  make_svg "$BTN_DIR/close-active.svg"   "$CLOSE_ACTIVE" "1"   "#000000" "0.45"
  make_svg "$BTN_DIR/backdrop-dark.svg"  "#e2e8f0"      "0.22" "#e2e8f0" "0.12"
  make_svg "$BTN_DIR/backdrop-light.svg" "#1e293b"      "0.22" "#1e293b" "0.12"
}

write_gtk_dir() {
  local DIR="$1"
  local MODE="$2"
  local GTK_THEME="Adwaita-dark" DARK_FLAG=1 BD_SVG="backdrop-dark.svg"
  local TB_BG="#151b24" TB_INACT="#10151d" TB_FG="#e2e8f0" TB_BORDER="rgba(240, 244, 248, 0.10)"
  if [ "$MODE" = "light" ]; then
    GTK_THEME="Adwaita"; DARK_FLAG=0; BD_SVG="backdrop-light.svg"
    TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
  fi
  mkdir -p "$DIR"
  cat << INIEOF > "$DIR/settings.ini"
[Settings]
gtk-theme-name=${GTK_THEME}
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=Inter 10
gtk-application-prefer-dark-theme=${DARK_FLAG}
gtk-cursor-theme-name=${CURSOR_THEME}
gtk-cursor-theme-size=${CURSOR_PX}
gtk-decoration-layout=:minimize,maximize,close
INIEOF
  cat << CSSEOF > "$DIR/gtk.css"
headerbar, .titlebar {
  background-color: ${TB_BG};
  background-image: none;
  color: ${TB_FG};
  border-bottom: 1px solid ${TB_BORDER};
  box-shadow: none;
  min-height: ${TITLEBAR_HEIGHT}px;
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
  min-width: ${BOX}px;
  min-height: ${BOX}px;
  padding: 0;
  margin: 0 ${MARGIN_X}px;
  border: none;
  border-radius: 0;
  box-shadow: none;
  outline: none;
  background-color: transparent;
  background-position: center;
  background-repeat: no-repeat;
  background-size: contain;
  color: transparent;
  font-size: 0;
  -gtk-icon-source: none;
  -gtk-icon-shadow: none;
}
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover,
headerbar button.titlebutton:active, .titlebar button.titlebutton:active,
headerbar button.titlebutton:backdrop, .titlebar button.titlebutton:backdrop,
windowcontrols > button:hover, windowcontrols > button:active, windowcontrols > button:backdrop {
  border: none;
  box-shadow: none;
  outline: none;
  background-color: transparent;
  background-position: center;
  background-repeat: no-repeat;
  background-size: contain;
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
  background-image: url("file://${BTN_DIR}/min.svg");
}
headerbar button.titlebutton.minimize:hover, .titlebar button.titlebutton.minimize:hover, windowcontrols > button.minimize:hover {
  background-image: url("file://${BTN_DIR}/min-hover.svg");
}
headerbar button.titlebutton.minimize:active, .titlebar button.titlebutton.minimize:active, windowcontrols > button.minimize:active {
  background-image: url("file://${BTN_DIR}/min-active.svg");
}
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize, windowcontrols > button.maximize {
  background-image: url("file://${BTN_DIR}/max.svg");
}
headerbar button.titlebutton.maximize:hover, .titlebar button.titlebutton.maximize:hover, windowcontrols > button.maximize:hover {
  background-image: url("file://${BTN_DIR}/max-hover.svg");
}
headerbar button.titlebutton.maximize:active, .titlebar button.titlebutton.maximize:active, windowcontrols > button.maximize:active {
  background-image: url("file://${BTN_DIR}/max-active.svg");
}
headerbar button.titlebutton.close, .titlebar button.titlebutton.close, windowcontrols > button.close {
  background-image: url("file://${BTN_DIR}/close.svg");
}
headerbar button.titlebutton.close:hover, .titlebar button.titlebutton.close:hover, windowcontrols > button.close:hover {
  background-image: url("file://${BTN_DIR}/close-hover.svg");
}
headerbar button.titlebutton.close:active, .titlebar button.titlebutton.close:active, windowcontrols > button.close:active {
  background-image: url("file://${BTN_DIR}/close-active.svg");
}
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton,
windowcontrols:backdrop > button {
  background-image: url("file://${BTN_DIR}/${BD_SVG}");
}
headerbar:backdrop button.titlebutton.minimize:hover, .titlebar:backdrop button.titlebutton.minimize:hover, windowcontrols:backdrop > button.minimize:hover {
  background-image: url("file://${BTN_DIR}/min.svg");
}
headerbar:backdrop button.titlebutton.maximize:hover, .titlebar:backdrop button.titlebutton.maximize:hover, windowcontrols:backdrop > button.maximize:hover {
  background-image: url("file://${BTN_DIR}/max.svg");
}
headerbar:backdrop button.titlebutton.close:hover, .titlebar:backdrop button.titlebutton.close:hover, windowcontrols:backdrop > button.close:hover {
  background-image: url("file://${BTN_DIR}/close.svg");
}
CSSEOF
}

sync_wayfire_deco() {
  local WF="$1"
  local MODE="$2"
  [ -f "$WF" ] || return 0
  local WF_ACT="0.082 0.106 0.141 1.0" WF_INACT="0.063 0.082 0.114 1.0"
  if [ "$MODE" = "light" ]; then
    WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
  fi
  local TMP
  TMP=$(mktemp "${WF}.XXXXXX")
  awk -v wfa="$WF_ACT" -v wfi="$WF_INACT" -v th="$TITLEBAR_HEIGHT" -v tf="$TITLE_FONT" '
    /^\[decoration\]/ { skip = 1; next }
    /^\[/ { skip = 0; print; next }
    skip { next }
    { print }
    END {
      print ""
      print "[decoration]"
      print "active_color = " wfa
      print "inactive_color = " wfi
      print "border_size = 1"
      print "title_height = " th
      print "font = " tf
      print "button_order = minimize maximize close"
      print "ignore_views = (app_id contains \"edge\") | (app_id contains \"Edge\") | (app_id contains \"msedge\") | (app_id contains \"brave\") | (app_id contains \"Brave\") | (app_id contains \"chromium\") | (app_id contains \"foot\")"
    }
  ' "$WF" > "$TMP"
  mv -f "$TMP" "$WF"
}

sync_one_home() {
  local H="$1"
  local MODE="$OVERRIDE_MODE"
  if [ -z "$MODE" ]; then
    MODE="dark"
    if [ -f "$H/.config/refraction/theme.json" ] && command -v jq >/dev/null 2>&1; then
      MODE=$(jq -r '.mode // "dark"' "$H/.config/refraction/theme.json" 2>/dev/null || echo "dark")
    fi
  fi
  write_gtk_dir "$H/.config/gtk-3.0" "$MODE"
  write_gtk_dir "$H/.config/gtk-4.0" "$MODE"
  sync_wayfire_deco "$H/.config/wayfire.ini" "$MODE"
}

if [ "$(id -u)" -eq 0 ]; then
  generate_svgs
  write_gtk_dir "/etc/gtk-3.0" "dark"
  write_gtk_dir "/etc/gtk-4.0" "dark"
  sync_one_home "/etc/skel"
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    sync_one_home "$uhome"
    chown -R "$uname:$uname" "$uhome/.config/gtk-3.0" "$uhome/.config/gtk-4.0" 2>/dev/null || true
    [ -f "$uhome/.config/wayfire.ini" ] && chown "$uname:$uname" "$uhome/.config/wayfire.ini" 2>/dev/null || true
  done < /etc/passwd
else
  sync_one_home "$HOME"
  MODE="$OVERRIDE_MODE"
  if [ -z "$MODE" ] && [ -f "$HOME/.config/refraction/theme.json" ] && command -v jq >/dev/null 2>&1; then
    MODE=$(jq -r '.mode // "dark"' "$HOME/.config/refraction/theme.json" 2>/dev/null || echo "dark")
  fi
  SCHEME="prefer-dark"
  [ "${MODE:-dark}" = "light" ] && SCHEME="prefer-light"
  gsettings set org.gnome.desktop.interface color-scheme "$SCHEME" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-theme "$CURSOR_THEME" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-size "$CURSOR_PX" 2>/dev/null || true
  gsettings set org.gnome.desktop.wm.preferences button-layout ":minimize,maximize,close" 2>/dev/null || true
fi
SYNCEOF
chmod 755 /usr/local/bin/refraction-sync-buttons

# ==============================================================================
# 2. Config-Driven Wayfire 0.9.0 Traffic-Light Decor Plugin (Atomic mv -f)
# ==============================================================================
if [ -f /usr/share/refraction/libdecoration.so ] && [ -d /usr/lib/x86_64-linux-gnu/wayfire ]; then
  echo "==> Atomically activating config-driven Wayfire traffic-light plugin..."
  dpkg-divert --package refraction-shell --add --rename \
    --divert /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.orig \
    /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so 2>/dev/null || true
  cp -f /usr/share/refraction/libdecoration.so /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new
  chmod 644 /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new
  mv -f /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so.refraction-new /usr/lib/x86_64-linux-gnu/wayfire/libdecoration.so
fi

# ==============================================================================
# 3. Supervise Native refraction-wm.service + Connectivity + BlueZ Battery1
# ==============================================================================
echo "==> Registering refraction-wm.service, BlueZ Battery1 & Liquid Glass Wi-Fi/BT..."
if [ -f /etc/systemd/user/refraction-session.target ] && [ -x /usr/bin/refraction-wm ]; then
  if ! grep -q "refraction-wm.service" /etc/systemd/user/refraction-session.target; then
    sed -i 's/^Wants=/Wants=refraction-wm.service /' /etc/systemd/user/refraction-session.target
  fi
fi

[ -d "/usr/share/icons/Refraction-Mac" ] || CURSOR_THEME="Bibata-Modern-Classic"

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
export XCURSOR_THEME=${CURSOR_THEME}
export XCURSOR_SIZE=${CURSOR_PX}
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity wifi "\$@"
EOF
  chmod 755 /usr/local/bin/refraction-wifi

  cat << EOF > /usr/local/bin/refraction-bluetooth
#!/bin/bash
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_SHELL_INTEGRATION=layer-shell
export XCURSOR_THEME=${CURSOR_THEME}
export XCURSOR_SIZE=${CURSOR_PX}
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity bluetooth "\$@"
EOF
  chmod 755 /usr/local/bin/refraction-bluetooth
fi

# ==============================================================================
# 4. Choice B Refraction-Mac Cursor Lock, Wrappers & Win11 Wayfire WM Bindings
# ==============================================================================
echo "==> Locking ${CURSOR_THEME} (${CURSOR_PX}px) cursor, browser wrappers & Win11 WM bindings..."
command -v xrdb >/dev/null 2>&1 || apt-get install -y --no-install-recommends x11-xserver-utils 2>/dev/null || true

sed -i '/^XCURSOR_THEME=/d; /^XCURSOR_SIZE=/d' /etc/environment 2>/dev/null || true
printf 'XCURSOR_THEME=%s\nXCURSOR_SIZE=%s\n' "${CURSOR_THEME}" "${CURSOR_PX}" >> /etc/environment

mkdir -p /etc/systemd/user.conf.d /etc/systemd/user/refraction-shell.service.d /usr/share/icons/default
printf '[Icon Theme]\nInherits=%s\n' "${CURSOR_THEME}" > /usr/share/icons/default/index.theme

cat << EOF > /etc/systemd/user.conf.d/99-refraction-cursor.conf
[Manager]
DefaultEnvironment="XCURSOR_THEME=${CURSOR_THEME}" "XCURSOR_SIZE=${CURSOR_PX}"
EOF

cat << EOF > /etc/systemd/user/refraction-shell.service.d/99-refraction-prio.conf
[Service]
Nice=-5
CPUWeight=200
IOSchedulingClass=best-effort
IOSchedulingPriority=0
KillMode=process
Environment=XCURSOR_THEME=${CURSOR_THEME}
Environment=XCURSOR_SIZE=${CURSOR_PX}
EOF

if [ -f /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override ]; then
  sed -i \
    -e "s/^cursor-theme=.*/cursor-theme='${CURSOR_THEME}'/" \
    -e "s/^cursor-size=.*/cursor-size=${CURSOR_PX}/" \
    /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
  glib-compile-schemas /usr/share/glib-2.0/schemas/ || true
fi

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
/usr/local/bin/refraction-sync-buttons "$MODE"
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
/usr/bin/refraction-ctl reload-theme 2>/dev/null || true
THEMEEOF
chmod 755 /usr/local/bin/refraction-apply-theme

if [ -f /usr/local/bin/refraction-session-start ]; then
  sed -i \
    -e "s|^export XCURSOR_THEME=.*|export XCURSOR_THEME=${CURSOR_THEME}|" \
    -e "s|^export XCURSOR_SIZE=.*|export XCURSOR_SIZE=${CURSOR_PX}|" \
    -e "s|cursor-theme '[^']*'|cursor-theme '${CURSOR_THEME}'|g" \
    -e "s|cursor-size [0-9]\+|cursor-size ${CURSOR_PX}|g" \
    /usr/local/bin/refraction-session-start
  if ! grep -q 'gsettings set org.gnome.desktop.interface cursor-size' /usr/local/bin/refraction-session-start; then
    sed -i "/^export XCURSOR_SIZE=/a gsettings set org.gnome.desktop.interface cursor-theme '${CURSOR_THEME}' 2>/dev/null || true; gsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true" \
      /usr/local/bin/refraction-session-start
  fi
fi

patch_browser_wrapper() {
  local F="$1"
  local IS_BROWSER="${2:-1}"
  [ -f "$F" ] || return 0
  local TMP
  TMP=$(mktemp "${F}.XXXXXX")
  awk -v cth="${CURSOR_THEME}" -v cpx="${CURSOR_PX}" -v isb="${IS_BROWSER}" '
    /# refraction-cursor-lock/ { next }
    /# refraction-prio-lock/ { next }
    NR == 1 {
      print
      print "export XCURSOR_THEME=" cth " # refraction-cursor-lock"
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

cat << 'GEMEOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
export XCURSOR_THEME=_CURSOR_THEME_ # refraction-cursor-lock
export XCURSOR_SIZE=_CURSOR_PX_ # refraction-cursor-lock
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
sed -i -e "s/_CURSOR_THEME_/${CURSOR_THEME}/g" -e "s/_CURSOR_PX_/${CURSOR_PX}/g" /usr/local/bin/refraction-gemini
chmod 755 /usr/local/bin/refraction-gemini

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
  if [ -f "$H/.bash_profile" ]; then
    sed -i \
      -e "s/export XCURSOR_THEME=.*/export XCURSOR_THEME=${CURSOR_THEME}/g" \
      -e "s/export XCURSOR_SIZE=[0-9]\+/export XCURSOR_SIZE=${CURSOR_PX}/g" \
      "$H/.bash_profile"
  fi
  sync_browser_and_pdf_chrome "$H"
  mkdir -p "$H/.icons/default"
  printf '[Icon Theme]\nInherits=%s\n' "${CURSOR_THEME}" > "$H/.icons/default/index.theme"
  printf 'Xcursor.theme: %s\nXcursor.size: %s\n' "${CURSOR_THEME}" "${CURSOR_PX}" > "$H/.Xresources"

  if [ -f "$H/.config/wayfire.ini" ]; then
    local WF_TMP
    WF_TMP=$(mktemp "$H/.config/wayfire.ini.XXXXXX")
    awk -v cth="${CURSOR_THEME}" -v cpx="${CURSOR_PX}" '
      function flush_missing(s) {
        if (s == "[input]") {
          if (!seen_cursor_theme) print "cursor_theme = " cth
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
          if (!seen_slot_l) print "slot_l = none"
          if (!seen_slot_r) print "slot_r = none"
          if (!seen_slot_c) print "slot_c = none"
          if (!seen_restore) print "restore = none"
        } else if (s == "[wm-actions]") {
          if (!seen_tmax) print "toggle_maximize = none"
        } else if (s == "[switcher]") {
          if (!seen_sw_dur) print "duration = 150ms sigmoid"
          if (!seen_sw_init) print "initial_animation = 130ms sigmoid"
        } else if (s == "[command]") {
          if (!seen_wm_l) { print "binding_wm_left = <super> KEY_LEFT"; print "command_wm_left = /usr/bin/refraction-wm-ctl left" }
          if (!seen_wm_r) { print "binding_wm_right = <super> KEY_RIGHT"; print "command_wm_right = /usr/bin/refraction-wm-ctl right" }
          if (!seen_wm_u) { print "binding_wm_up = <super> KEY_UP"; print "command_wm_up = /usr/bin/refraction-wm-ctl up" }
          if (!seen_wm_d) { print "binding_wm_down = <super> KEY_DOWN"; print "command_wm_down = /usr/bin/refraction-wm-ctl down" }
          if (!seen_wm_m) { print "binding_wm_max = <alt> KEY_F10"; print "command_wm_max = /usr/bin/refraction-wm-ctl max" }
          if (!seen_wm_z) { print "binding_wm_layouts = <super> KEY_Z"; print "command_wm_layouts = /usr/bin/refraction-wm-ctl layouts" }
        }
      }
      /^\[/ { flush_missing(sec); sec = $0; print; next }
      sec == "[input]" && /^cursor_theme[[:space:]]*=/ { print "cursor_theme = " cth; seen_cursor_theme=1; next }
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
      sec == "[grid]" && /^slot_l[[:space:]]*=/ { print "slot_l = none"; seen_slot_l=1; next }
      sec == "[grid]" && /^slot_r[[:space:]]*=/ { print "slot_r = none"; seen_slot_r=1; next }
      sec == "[grid]" && /^slot_c[[:space:]]*=/ { print "slot_c = none"; seen_slot_c=1; next }
      sec == "[grid]" && /^restore[[:space:]]*=/ { print "restore = none"; seen_restore=1; next }
      sec == "[wm-actions]" && /^toggle_maximize[[:space:]]*=/ { print "toggle_maximize = none"; seen_tmax=1; next }
      sec == "[switcher]" && /^duration[[:space:]]*=/ { print "duration = 150ms sigmoid"; seen_sw_dur=1; next }
      sec == "[switcher]" && /^initial_animation[[:space:]]*=/ { print "initial_animation = 130ms sigmoid"; seen_sw_init=1; next }
      sec == "[command]" && /^binding_taskview[[:space:]]*=/ { print "binding_taskview = <super> KEY_TAB | swipe-up 3"; next }
      sec == "[command]" && /^binding_showdesk[[:space:]]*=/ { print "binding_showdesk = <super> KEY_D | swipe-down 3"; next }
      sec == "[command]" && /^binding_wm_left[[:space:]]*=/ { print "binding_wm_left = <super> KEY_LEFT"; seen_wm_l=1; next }
      sec == "[command]" && /^command_wm_left[[:space:]]*=/ { print "command_wm_left = /usr/bin/refraction-wm-ctl left"; next }
      sec == "[command]" && /^binding_wm_right[[:space:]]*=/ { print "binding_wm_right = <super> KEY_RIGHT"; seen_wm_r=1; next }
      sec == "[command]" && /^command_wm_right[[:space:]]*=/ { print "command_wm_right = /usr/bin/refraction-wm-ctl right"; next }
      sec == "[command]" && /^binding_wm_up[[:space:]]*=/ { print "binding_wm_up = <super> KEY_UP"; seen_wm_u=1; next }
      sec == "[command]" && /^command_wm_up[[:space:]]*=/ { print "command_wm_up = /usr/bin/refraction-wm-ctl up"; next }
      sec == "[command]" && /^binding_wm_down[[:space:]]*=/ { print "binding_wm_down = <super> KEY_DOWN"; seen_wm_d=1; next }
      sec == "[command]" && /^command_wm_down[[:space:]]*=/ { print "command_wm_down = /usr/bin/refraction-wm-ctl down"; next }
      sec == "[command]" && /^binding_wm_max[[:space:]]*=/ { print "binding_wm_max = <alt> KEY_F10"; seen_wm_m=1; next }
      sec == "[command]" && /^command_wm_max[[:space:]]*=/ { print "command_wm_max = /usr/bin/refraction-wm-ctl max"; next }
      sec == "[command]" && /^binding_wm_layouts[[:space:]]*=/ { print "binding_wm_layouts = <super> KEY_Z"; seen_wm_z=1; next }
      sec == "[command]" && /^command_wm_layouts[[:space:]]*=/ { print "command_wm_layouts = /usr/bin/refraction-wm-ctl layouts"; next }
      { print }
      END { flush_missing(sec) }
    ' "$H/.config/wayfire.ini" > "$WF_TMP"
    mv -f "$WF_TMP" "$H/.config/wayfire.ini"
  fi
}

sync_home_cursor_and_motion "/etc/skel"

if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    sync_home_cursor_and_motion "$uhome"
    chown "$uname:$uname" "$uhome/.Xresources" "$uhome/.bash_profile" "$uhome/.config/wayfire.ini" 2>/dev/null || true
    chown -R "$uname:$uname" "$uhome/.icons" "$uhome/.local/share/refraction-gemini" 2>/dev/null || true
    [ -d "$uhome/.config/BraveSoftware" ] && chown -R "$uname:$uname" "$uhome/.config/BraveSoftware" 2>/dev/null || true
    [ -d "$uhome/.config/microsoft-edge" ] && chown -R "$uname:$uname" "$uhome/.config/microsoft-edge" 2>/dev/null || true
    [ -d "$uhome/.config/SumatraPDF" ] && chown -R "$uname:$uname" "$uhome/.config/SumatraPDF" 2>/dev/null || true
    if [ -d "/run/user/$uid" ]; then
      LIVE_XD=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|' || true)
      su - "$uname" -c "
        export XDG_RUNTIME_DIR=/run/user/$uid
        export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus
        export DISPLAY='${LIVE_XD}'
        export XCURSOR_THEME=${CURSOR_THEME}
        export XCURSOR_SIZE=${CURSOR_PX}
        gsettings set org.gnome.desktop.interface cursor-theme '${CURSOR_THEME}' 2>/dev/null || true
        gsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true
        gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close' 2>/dev/null || true
        dbus-update-activation-environment --systemd XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true
        systemctl --user set-environment XCURSOR_THEME=${CURSOR_THEME} XCURSOR_SIZE=${CURSOR_PX} 2>/dev/null || true
        systemctl --user daemon-reload 2>/dev/null || true
        systemctl --user try-restart xdg-desktop-portal-gtk.service 2>/dev/null || true
        systemctl --user restart refraction-wm.service 2>/dev/null || true
        [ -n \"\$DISPLAY\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"\$HOME/.Xresources\" >/dev/null 2>&1 || true
      " >/dev/null 2>&1 || true
    fi
  done < /etc/passwd
fi

# Push calibrated 12px SVGs & Wayfire [decoration] across /etc, /etc/skel & all users
/usr/local/bin/refraction-sync-buttons

bash "$SCRIPT_DIR/02-hardware-adapt.sh"
bash "$SCRIPT_DIR/03-boot-policy.sh"

echo "${OS_VER}" > /etc/refraction/version
rm -f "$IN_PROGRESS"
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
