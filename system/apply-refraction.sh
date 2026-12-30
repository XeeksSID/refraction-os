#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS 3.0.9 Master Orchestrator (Single Source of Truth: ISO + OTA)
# - Compact 40px Apple squircle Dock, Gemini app removed
# - SumatraPDF pre-launch fullscreen guard (/usr/local/bin/refraction-pdf)
# - Native Wayfire [grid]/[wm-actions]/[move] + Win+Z / Snap Assist / Divider WM
# - Single-file cursor.conf + window-buttons.conf applied after 01-core-os.sh
# ==============================================================================
export OS_VER="3.0.11"
export SHELL_DEB_VER="3.0.11"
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
      /etc/refraction/cursor.conf \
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
# 1. Remove Standalone Gemini Web App Completely
# ==============================================================================
echo "==> Removing standalone Gemini app..."
pkill -f "refraction-gemini" 2>/dev/null || true
rm -f /usr/local/bin/refraction-gemini \
      /usr/share/refraction/icons/gemini.svg \
      /usr/local/share/applications/refraction-gemini.desktop \
      /usr/share/applications/refraction-gemini.desktop \
      /etc/skel/.local/share/applications/refraction-gemini.desktop
rm -rf /etc/skel/.local/share/refraction-gemini /dev/shm/refraction-cache-*/gemini 2>/dev/null || true
if [ -d /usr/share/icons/Refraction-Mac ]; then
  rm -rf /usr/share/icons/Refraction-Mac
fi

# ==============================================================================
# 2. Single Source of Truth #1: /etc/refraction/cursor.conf + Sync Script
# ==============================================================================
echo "==> Installing OS-wide cursor.conf & refraction-sync-cursor..."
if [ -f "$SCRIPT_DIR/cursor.conf" ]; then
  cp -f "$SCRIPT_DIR/cursor.conf" /etc/refraction/cursor.conf
elif [ "$MODE_FLAG" = "ota" ] && curl -fsSL \
  -H "Accept: application/vnd.github.raw+json" \
  -H "User-Agent: RefractionOTA" \
  "https://api.github.com/repos/${REPO}/contents/system/cursor.conf" \
  -o /etc/refraction/cursor.conf.tmp 2>/dev/null; then
  mv -f /etc/refraction/cursor.conf.tmp /etc/refraction/cursor.conf
elif [ ! -f /etc/refraction/cursor.conf ]; then
  cat << 'EOF' > /etc/refraction/cursor.conf
CURSOR_THEME="Bibata-Modern-Classic"
CURSOR_PX=16
EOF
fi
chmod 644 /etc/refraction/cursor.conf

cat << 'CURSYNCEOF' > /usr/local/bin/refraction-sync-cursor
#!/bin/bash
set -euo pipefail

CONF="/etc/refraction/cursor.conf"
CURSOR_THEME="Bibata-Modern-Classic"
CURSOR_PX=16
if [ -f "$CONF" ]; then
  # shellcheck disable=SC1090
  source "$CONF"
fi

if [ ! -d "/usr/share/icons/${CURSOR_THEME}" ]; then
  if [ -d "/usr/share/icons/Bibata-Modern-Classic" ]; then
    CURSOR_THEME="Bibata-Modern-Classic"
  elif [ -d "/usr/share/icons/Adwaita" ]; then
    CURSOR_THEME="Adwaita"
  fi
fi

update_ini_cursor() {
  local INI="$1"
  [ -f "$INI" ] || return 0
  local TMP
  TMP=$(mktemp "${INI}.XXXXXX")
  awk -v cth="$CURSOR_THEME" -v cpx="$CURSOR_PX" '
    /^gtk-cursor-theme-name[[:space:]]*=/ { print "gtk-cursor-theme-name=" cth; s_n=1; next }
    /^gtk-cursor-theme-size[[:space:]]*=/ { print "gtk-cursor-theme-size=" cpx; s_s=1; next }
    { print }
    END {
      if (!s_n) print "gtk-cursor-theme-name=" cth
      if (!s_s) print "gtk-cursor-theme-size=" cpx
    }
  ' "$INI" > "$TMP"
  if ! cmp -s "$INI" "$TMP"; then mv -f "$TMP" "$INI"; else rm -f "$TMP"; fi
}

update_wf_cursor() {
  local WF="$1"
  [ -f "$WF" ] || return 0
  local TMP
  TMP=$(mktemp "${WF}.XXXXXX")
  awk -v cth="$CURSOR_THEME" -v cpx="$CURSOR_PX" '
    function flush_in(s) {
      if (s == "[input]") {
        if (!s_t) print "cursor_theme = " cth
        if (!s_z) print "cursor_size = " cpx
      }
    }
    /^\[/ { flush_in(sec); sec=$0; if (sec=="[input]") h_in=1; print; next }
    sec == "[input]" && /^cursor_theme[[:space:]]*=/ { print "cursor_theme = " cth; s_t=1; next }
    sec == "[input]" && /^cursor_size[[:space:]]*=/ { print "cursor_size = " cpx; s_z=1; next }
    { print }
    END {
      flush_in(sec)
      if (!h_in) { print ""; print "[input]"; print "cursor_theme = " cth; print "cursor_size = " cpx }
    }
  ' "$WF" > "$TMP"
  if ! cmp -s "$WF" "$TMP"; then mv -f "$TMP" "$WF"; else rm -f "$TMP"; fi
}

sync_home_cursor() {
  local H="$1"
  [ -d "$H" ] || return 0
  mkdir -p "$H/.icons/default"
  printf '[Icon Theme]\nInherits=%s\n' "$CURSOR_THEME" > "$H/.icons/default/index.theme"
  printf 'Xcursor.theme: %s\nXcursor.size: %s\n' "$CURSOR_THEME" "$CURSOR_PX" > "$H/.Xresources"
  if [ -f "$H/.bash_profile" ]; then
    sed -i \
      -e "s|^export XCURSOR_THEME=.*|export XCURSOR_THEME=${CURSOR_THEME}|g" \
      -e "s|^export XCURSOR_SIZE=.*|export XCURSOR_SIZE=${CURSOR_PX}|g" \
      "$H/.bash_profile"
  fi
  for gv in gtk-3.0 gtk-4.0; do
    update_ini_cursor "$H/.config/$gv/settings.ini"
  done
  update_wf_cursor "$H/.config/wayfire.ini"
}

if [ "$(id -u)" -eq 0 ]; then
  mkdir -p /etc/systemd/user.conf.d \
           /etc/systemd/user/refraction-shell.service.d \
           /etc/systemd/user/refraction-wm.service.d \
           /usr/share/icons/default
  if [ -f /etc/environment ]; then
    sed -i '/^XCURSOR_THEME=/d; /^XCURSOR_SIZE=/d' /etc/environment
  fi
  printf 'XCURSOR_THEME=%s\nXCURSOR_SIZE=%s\n' "$CURSOR_THEME" "$CURSOR_PX" >> /etc/environment
  printf '[Icon Theme]\nInherits=%s\n' "$CURSOR_THEME" > /usr/share/icons/default/index.theme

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

  cat << EOF > /etc/systemd/user/refraction-wm.service.d/99-refraction-cursor.conf
[Service]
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

  for gv in gtk-3.0 gtk-4.0; do
    update_ini_cursor "/etc/$gv/settings.ini"
  done

  sync_home_cursor "/etc/skel"
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    sync_home_cursor "$uhome"
    chown "$uname:$uname" "$uhome/.Xresources" 2>/dev/null || true
    [ -f "$uhome/.bash_profile" ] && chown "$uname:$uname" "$uhome/.bash_profile" 2>/dev/null || true
    [ -f "$uhome/.config/wayfire.ini" ] && chown "$uname:$uname" "$uhome/.config/wayfire.ini" 2>/dev/null || true
    chown -R "$uname:$uname" "$uhome/.icons" 2>/dev/null || true
    for gv in gtk-3.0 gtk-4.0; do
      [ -f "$uhome/.config/$gv/settings.ini" ] && chown "$uname:$uname" "$uhome/.config/$gv/settings.ini" 2>/dev/null || true
    done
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
        dbus-update-activation-environment --systemd XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true
        systemctl --user set-environment XCURSOR_THEME=${CURSOR_THEME} XCURSOR_SIZE=${CURSOR_PX} 2>/dev/null || true
        systemctl --user daemon-reload 2>/dev/null || true
        systemctl --user try-restart xdg-desktop-portal-gtk.service 2>/dev/null || true
        [ -n \"\$DISPLAY\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"\$HOME/.Xresources\" >/dev/null 2>&1 || true
      " >/dev/null 2>&1 || true
    fi
  done < /etc/passwd
else
  sync_home_cursor "$HOME"
  gsettings set org.gnome.desktop.interface cursor-theme "$CURSOR_THEME" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-size "$CURSOR_PX" 2>/dev/null || true
  systemctl --user set-environment "XCURSOR_THEME=${CURSOR_THEME}" "XCURSOR_SIZE=${CURSOR_PX}" 2>/dev/null || true
  [ -n "${DISPLAY:-}" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge "$HOME/.Xresources" >/dev/null 2>&1 || true
fi
CURSYNCEOF
chmod 755 /usr/local/bin/refraction-sync-cursor

# ==============================================================================
# 3. Single Source of Truth #2: /etc/refraction/window-buttons.conf + SVG Sync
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
elif [ ! -f /etc/refraction/window-buttons.conf ]; then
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
CURSOR_CONF="/etc/refraction/cursor.conf"
BTN_DIR="/usr/share/refraction/buttons"
GTK_BUTTON_DIAMETER=12
BUTTON_DIAMETER=18
BUTTON_GAP=8
TITLEBAR_HEIGHT=28
TITLE_FONT="Inter 8.5"
MIN_COLOR="#febc2e"; MIN_HOVER="#ffd966"; MIN_ACTIVE="#c98a0e"
MAX_COLOR="#28c840"; MAX_HOVER="#52e86a"; MAX_ACTIVE="#19942c"
CLOSE_COLOR="#ff5f57"; CLOSE_HOVER="#ff8882"; CLOSE_ACTIVE="#cc362f"
CURSOR_THEME="Bibata-Modern-Classic"
CURSOR_PX=16

if [ -f "$CONF" ]; then . "$CONF"; fi
if [ -f "$CURSOR_CONF" ]; then . "$CURSOR_CONF"; fi
[ -d "/usr/share/icons/${CURSOR_THEME}" ] || CURSOR_THEME="Bibata-Modern-Classic"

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
  if ! cmp -s "$WF" "$TMP"; then mv -f "$TMP" "$WF"; else rm -f "$TMP"; fi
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
# 4. Config-Driven Wayfire 0.9.0 Traffic-Light Decor Plugin (Atomic mv -f)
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
# 5. Supervise Native refraction-wm.service + SumatraPDF Fullscreen Guard
# ==============================================================================
echo "==> Registering refraction-wm.service & SumatraPDF fullscreen guard..."
if [ -f /etc/systemd/user/refraction-session.target ] && [ -x /usr/bin/refraction-wm ]; then
  if ! grep -q "refraction-wm.service" /etc/systemd/user/refraction-session.target; then
    sed -i 's/^Wants=/Wants=refraction-wm.service /' /etc/systemd/user/refraction-session.target
  fi
fi

echo "==> Removing SumatraPDF permanently & wiring native SidPDF..."
pkill -f "sumatrapdf" 2>/dev/null || true
apt-get purge -y sumatrapdf 2>/dev/null || true
rm -f /usr/local/share/applications/sumatrapdf.desktop /usr/share/applications/sumatrapdf.desktop

if [ -x /usr/bin/sidpdf ]; then
  cat << 'EOF' > /usr/local/bin/refraction-pdf
#!/bin/bash
if [ -f /etc/refraction/cursor.conf ]; then . /etc/refraction/cursor.conf; fi # refraction-cursor-lock
export QT_QPA_PLATFORM=xcb
export XCURSOR_THEME="${CURSOR_THEME:-Bibata-Modern-Classic}" # refraction-cursor-lock
export XCURSOR_SIZE="${CURSOR_PX:-16}" # refraction-cursor-lock
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
[ -f "$HOME/.Xresources" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge "$HOME/.Xresources" >/dev/null 2>&1 || true # refraction-cursor-lock
exec /usr/bin/sidpdf "$@"
EOF
  chmod 755 /usr/local/bin/refraction-pdf

  cat << 'EOF' > /usr/local/share/applications/sidpdf.desktop
[Desktop Entry]
Version=1.0
Name=SidPDF
GenericName=Fast Native PDF Reader & Study Workspace
Exec=/usr/local/bin/refraction-pdf %U
Icon=/usr/share/refraction/icons/pdf.svg
Terminal=false
Type=Application
StartupWMClass=sidpdf
Categories=Office;Viewer;
MimeType=application/pdf;application/x-pdf;
EOF
  update-desktop-database /usr/local/share/applications 2>/dev/null || true
fi

# ==============================================================================
# 6. BlueZ Battery1, Dynamic-Cursor Wrappers & Theme Reloader
# ==============================================================================
echo "==> Configuring BlueZ Battery1, connectivity & dynamic cursor wrappers..."
command -v xrdb >/dev/null 2>&1 || apt-get install -y --no-install-recommends x11-xserver-utils 2>/dev/null || true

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
  cat << 'EOF' > /usr/local/bin/refraction-wifi
#!/bin/bash
if [ -f /etc/refraction/cursor.conf ]; then . /etc/refraction/cursor.conf; fi # refraction-cursor-lock
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_SHELL_INTEGRATION=layer-shell
export XCURSOR_THEME="${CURSOR_THEME:-Bibata-Modern-Classic}" # refraction-cursor-lock
export XCURSOR_SIZE="${CURSOR_PX:-16}" # refraction-cursor-lock
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity wifi "$@"
EOF
  chmod 755 /usr/local/bin/refraction-wifi

  cat << 'EOF' > /usr/local/bin/refraction-bluetooth
#!/bin/bash
if [ -f /etc/refraction/cursor.conf ]; then . /etc/refraction/cursor.conf; fi # refraction-cursor-lock
export QT_QPA_PLATFORM=wayland
export QT_WAYLAND_SHELL_INTEGRATION=layer-shell
export XCURSOR_THEME="${CURSOR_THEME:-Bibata-Modern-Classic}" # refraction-cursor-lock
export XCURSOR_SIZE="${CURSOR_PX:-16}" # refraction-cursor-lock
/usr/bin/refraction-ctl close-overlays >/dev/null 2>&1 || true
exec /usr/bin/refraction-connectivity bluetooth "$@"
EOF
  chmod 755 /usr/local/bin/refraction-bluetooth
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
  TMP_SS=$(mktemp /usr/local/bin/refraction-session-start.XXXXXX)
  awk '
    /# refraction-cursor-lock/ { next }
    NR == 1 {
      print
      print "if [ -f /etc/refraction/cursor.conf ]; then . /etc/refraction/cursor.conf; fi # refraction-cursor-lock"
      print "export XCURSOR_THEME=\"${CURSOR_THEME:-Bibata-Modern-Classic}\" # refraction-cursor-lock"
      print "export XCURSOR_SIZE=\"${CURSOR_PX:-16}\" # refraction-cursor-lock"
      next
    }
    {
      if ($0 ~ /^export XCURSOR_THEME=/) next
      if ($0 ~ /^export XCURSOR_SIZE=/) next
      gsub(/cursor-theme '\''[^'\'']*'\''/, "cursor-theme \"$XCURSOR_THEME\"")
      gsub(/cursor-size [0-9]+/, "cursor-size \"$XCURSOR_SIZE\"")
      print
    }
  ' /usr/local/bin/refraction-session-start > "$TMP_SS"
  mv -f "$TMP_SS" /usr/local/bin/refraction-session-start
  chmod 755 /usr/local/bin/refraction-session-start
fi

patch_browser_wrapper() {
  local F="$1"
  [ -f "$F" ] || return 0
  local TMP
  TMP=$(mktemp "${F}.XXXXXX")
  awk '
    /# refraction-cursor-lock/ { next }
    /# refraction-prio-lock/ { next }
    NR == 1 {
      print
      print "if [ -f /etc/refraction/cursor.conf ]; then . /etc/refraction/cursor.conf; fi # refraction-cursor-lock"
      print "export XCURSOR_THEME=\"${CURSOR_THEME:-Bibata-Modern-Classic}\" # refraction-cursor-lock"
      print "export XCURSOR_SIZE=\"${CURSOR_PX:-16}\" # refraction-cursor-lock"
      print "ionice -c 2 -n 1 -p $$ >/dev/null 2>&1 || true # refraction-prio-lock"
      next
    }
    /microsoft-edge-stable/ {
      print "[ -f \"$HOME/.Xresources\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"$HOME/.Xresources\" >/dev/null 2>&1 || true # refraction-cursor-lock"
    }
    {
      if ($0 ~ /--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization/ && $0 !~ /WaylandWindowDecorations/) {
        sub(/--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization/, "--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization,WaylandWindowDecorations")
      }
      if ($0 ~ /--enable-gpu-rasterization/ && $0 !~ /--enable-zero-copy/) {
        sub(/--enable-gpu-rasterization/, "--enable-gpu-rasterization --enable-zero-copy --disable-features=UseChromeOSDirectVideoDecoder")
      }
      print
    }
  ' "$F" > "$TMP"
  mv -f "$TMP" "$F"
  chmod 755 "$F"
}

patch_browser_wrapper /usr/local/bin/refraction-brave
patch_browser_wrapper /usr/local/bin/refraction-edge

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

  rm -rf "$H/.config/SumatraPDF" 2>/dev/null || true
  if [ -f "$H/.config/mimeapps.list" ]; then
    sed -i 's/sumatrapdf\.desktop/sidpdf.desktop/g; s/org\.gnome\.Evince\.desktop/sidpdf.desktop/g' "$H/.config/mimeapps.list"
    grep -q '^application/pdf=' "$H/.config/mimeapps.list" || printf 'application/pdf=sidpdf.desktop;\n' >> "$H/.config/mimeapps.list"
  fi
}

# ==============================================================================
# 7. Keep Native Wayfire [grid]/[wm-actions]/[move] + Wire Win+Z Snap Layouts
# ==============================================================================
sync_home_motion_and_snap() {
  local H="$1"
  [ -d "$H" ] || return 0
  sync_browser_and_pdf_chrome "$H"

  if [ -f "$H/.config/wayfire.ini" ]; then
    local WF_TMP
    WF_TMP=$(mktemp "$H/.config/wayfire.ini.XXXXXX")
    awk '
      function flush_missing(s) {
        if (s == "[blur]") {
          if (!s_kd) print "kawase_degrade = 4"
          if (!s_ki) print "kawase_iterations = 1"
          if (!s_ko) print "kawase_offset = 1.8"
        } else if (s == "[animate]") {
          if (!s_ao) print "open_animation = zoom"
          if (!s_ac) print "close_animation = zoom"
          if (!s_am) print "minimize_animation = zoom"
          if (!s_ad) print "duration = 220ms sigmoid"
          if (!s_as) print "startup_duration = 220"
        } else if (s == "[grid]") {
          if (!s_gl) print "slot_l = <super> KEY_LEFT"
          if (!s_gr) print "slot_r = <super> KEY_RIGHT"
          if (!s_gc) print "slot_c = <super> KEY_UP"
          if (!s_gd) print "restore = <super> KEY_DOWN"
          if (!s_gtl) print "slot_tl = <super> <shift> KEY_LEFT"
          if (!s_gtr) print "slot_tr = <super> <shift> KEY_RIGHT"
          if (!s_gbl) print "slot_bl = <super> <ctrl> KEY_LEFT"
          if (!s_gbr) print "slot_br = <super> <ctrl> KEY_RIGHT"
          if (!s_gdur) print "duration = 200ms sigmoid"
          if (!s_gtyp) print "type = crossfade"
        } else if (s == "[wm-actions]") {
          if (!s_tmax) print "toggle_maximize = <alt> KEY_F10"
          if (!s_min) print "minimize = <super> KEY_H"
        } else if (s == "[move]") {
          if (!s_msnap) print "enable_snap = true"
          if (!s_moff) print "enable_snap_off = true"
          if (!s_mjoin) print "join_views = false"
        } else if (s == "[switcher]") {
          if (!s_swd) print "duration = 150ms sigmoid"
          if (!s_swi) print "initial_animation = 130ms sigmoid"
        } else if (s == "[command]") {
          if (!s_wmb) print "binding_wm_layouts = <super> KEY_Z"
          if (!s_wmc) print "command_wm_layouts = /usr/bin/refraction-wm-ctl layouts"
        }
      }
      /^\[/ {
        flush_missing(sec); sec = $0
        if (sec == "[blur]") h_blur=1
        if (sec == "[animate]") h_anim=1
        if (sec == "[grid]") h_grid=1
        if (sec == "[wm-actions]") h_wm=1
        if (sec == "[move]") h_move=1
        if (sec == "[switcher]") h_sw=1
        if (sec == "[command]") h_cmd=1
        print; next
      }
      sec == "[core]" && /^plugins[[:space:]]*=/ {
        line = $0
        if (line !~ /(^|[[:space:]])grid([[:space:]]|$)/) line = line " grid"
        if (line !~ /(^|[[:space:]])wm-actions([[:space:]]|$)/) line = line " wm-actions"
        if (line !~ /(^|[[:space:]])move([[:space:]]|$)/) line = line " move"
        print line; next
      }
      sec == "[blur]" && /^kawase_degrade[[:space:]]*=/ { print "kawase_degrade = 4"; s_kd=1; next }
      sec == "[blur]" && /^kawase_iterations[[:space:]]*=/ { print "kawase_iterations = 1"; s_ki=1; next }
      sec == "[blur]" && /^kawase_offset[[:space:]]*=/ { print "kawase_offset = 1.8"; s_ko=1; next }
      sec == "[animate]" && /^open_animation[[:space:]]*=/ { print "open_animation = zoom"; s_ao=1; next }
      sec == "[animate]" && /^close_animation[[:space:]]*=/ { print "close_animation = zoom"; s_ac=1; next }
      sec == "[animate]" && /^minimize_animation[[:space:]]*=/ { print "minimize_animation = zoom"; s_am=1; next }
      sec == "[animate]" && /^duration[[:space:]]*=/ { print "duration = 220ms sigmoid"; s_ad=1; next }
      sec == "[animate]" && /^startup_duration[[:space:]]*=/ { print "startup_duration = 220"; s_as=1; next }
      sec == "[grid]" && /^slot_l[[:space:]]*=/ { print "slot_l = <super> KEY_LEFT"; s_gl=1; next }
      sec == "[grid]" && /^slot_r[[:space:]]*=/ { print "slot_r = <super> KEY_RIGHT"; s_gr=1; next }
      sec == "[grid]" && /^slot_c[[:space:]]*=/ { print "slot_c = <super> KEY_UP"; s_gc=1; next }
      sec == "[grid]" && /^restore[[:space:]]*=/ { print "restore = <super> KEY_DOWN"; s_gd=1; next }
      sec == "[grid]" && /^slot_tl[[:space:]]*=/ { print "slot_tl = <super> <shift> KEY_LEFT"; s_gtl=1; next }
      sec == "[grid]" && /^slot_tr[[:space:]]*=/ { print "slot_tr = <super> <shift> KEY_RIGHT"; s_gtr=1; next }
      sec == "[grid]" && /^slot_bl[[:space:]]*=/ { print "slot_bl = <super> <ctrl> KEY_LEFT"; s_gbl=1; next }
      sec == "[grid]" && /^slot_br[[:space:]]*=/ { print "slot_br = <super> <ctrl> KEY_RIGHT"; s_gbr=1; next }
      sec == "[grid]" && /^duration[[:space:]]*=/ { print "duration = 200ms sigmoid"; s_gdur=1; next }
      sec == "[grid]" && /^type[[:space:]]*=/ { print "type = crossfade"; s_gtyp=1; next }
      sec == "[wm-actions]" && /^toggle_maximize[[:space:]]*=/ { print "toggle_maximize = <alt> KEY_F10"; s_tmax=1; next }
      sec == "[wm-actions]" && /^minimize[[:space:]]*=/ { print "minimize = <super> KEY_H"; s_min=1; next }
      sec == "[move]" && /^enable_snap[[:space:]]*=/ { print "enable_snap = true"; s_msnap=1; next }
      sec == "[move]" && /^enable_snap_off[[:space:]]*=/ { print "enable_snap_off = true"; s_moff=1; next }
      sec == "[move]" && /^join_views[[:space:]]*=/ { print "join_views = false"; s_mjoin=1; next }
      sec == "[switcher]" && /^duration[[:space:]]*=/ { print "duration = 150ms sigmoid"; s_swd=1; next }
      sec == "[switcher]" && /^initial_animation[[:space:]]*=/ { print "initial_animation = 130ms sigmoid"; s_swi=1; next }
      sec == "[command]" && /^(binding|command)_wm_(left|right|up|down|max)[[:space:]]*=/ { next }
      sec == "[command]" && /^binding_wm_layouts[[:space:]]*=/ { print "binding_wm_layouts = <super> KEY_Z"; s_wmb=1; next }
      sec == "[command]" && /^command_wm_layouts[[:space:]]*=/ { print "command_wm_layouts = /usr/bin/refraction-wm-ctl layouts"; s_wmc=1; next }
      sec == "[command]" && /^binding_taskview[[:space:]]*=/ { print "binding_taskview = <super> KEY_TAB"; next }
      sec == "[command]" && /^binding_showdesk[[:space:]]*=/ { print "binding_showdesk = <super> KEY_D"; next }
      { print }
      END {
        flush_missing(sec)
        if (!h_blur) { print ""; print "[blur]"; flush_missing("[blur]") }
        if (!h_anim) { print ""; print "[animate]"; flush_missing("[animate]") }
        if (!h_grid) { print ""; print "[grid]"; flush_missing("[grid]") }
        if (!h_wm) { print ""; print "[wm-actions]"; flush_missing("[wm-actions]") }
        if (!h_move) { print ""; print "[move]"; flush_missing("[move]") }
        if (!h_sw) { print ""; print "[switcher]"; flush_missing("[switcher]") }
        if (!h_cmd) { print ""; print "[command]"; flush_missing("[command]") }
      }
    ' "$H/.config/wayfire.ini" > "$WF_TMP"
    if ! cmp -s "$H/.config/wayfire.ini" "$WF_TMP"; then mv -f "$WF_TMP" "$H/.config/wayfire.ini"; else rm -f "$WF_TMP"; fi
  fi
}

echo "==> Syncing native Wayfire snapping, browser chrome & removing Gemini data..."
sync_home_motion_and_snap "/etc/skel"

if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    rm -f "$uhome/.local/share/applications/refraction-gemini.desktop" 2>/dev/null || true
    rm -rf "$uhome/.local/share/refraction-gemini" 2>/dev/null || true
    sync_home_motion_and_snap "$uhome"
    [ -f "$uhome/.config/wayfire.ini" ] && chown "$uname:$uname" "$uhome/.config/wayfire.ini" 2>/dev/null || true
    [ -d "$uhome/.config/BraveSoftware" ] && chown -R "$uname:$uname" "$uhome/.config/BraveSoftware" 2>/dev/null || true
    [ -d "$uhome/.config/microsoft-edge" ] && chown -R "$uname:$uname" "$uhome/.config/microsoft-edge" 2>/dev/null || true
    [ -d "$uhome/.config/SumatraPDF" ] && chown -R "$uname:$uname" "$uhome/.config/SumatraPDF" 2>/dev/null || true
  done < /etc/passwd
fi

# Run single-source-of-truth generators LAST so cursor.conf & window-buttons.conf win over 01-core-os.sh
/usr/local/bin/refraction-sync-buttons
/usr/local/bin/refraction-sync-cursor

bash "$SCRIPT_DIR/02-hardware-adapt.sh"
bash "$SCRIPT_DIR/03-boot-policy.sh"

echo "==> Applying browser policies, RAM cache boost, DNS cache & kernel browser tuning..."
mkdir -p /etc/brave/policies/managed /etc/opt/edge/policies/managed /etc/NetworkManager/conf.d /etc/NetworkManager/dnsmasq.d /etc/fonts

cat << 'EOF' > /etc/brave/policies/managed/refraction-perf.json
{
  "BackgroundModeEnabled": false,
  "HighEfficiencyModeEnabled": true,
  "HighEfficiencyModeTimeBeforeDiscardInMinutes": 15,
  "QuicAllowed": true,
  "NetworkPredictionOptions": 0,
  "HardwareAccelerationModeEnabled": true,
  "MetricsReportingEnabled": false,
  "BraveRewardsDisabled": true,
  "BraveWalletDisabled": true,
  "BraveVPNDisabled": true
}
EOF

cat << 'EOF' > /etc/opt/edge/policies/managed/refraction-perf.json
{
  "BackgroundModeEnabled": false,
  "StartupBoostEnabled": false,
  "SleepingTabsEnabled": true,
  "SleepingTabsTimeout": 900,
  "EfficiencyModeEnabled": true,
  "QuicAllowed": true,
  "NetworkPredictionOptions": 0,
  "HardwareAccelerationModeEnabled": true,
  "HubsSidebarEnabled": false,
  "EdgeShoppingAssistantEnabled": false,
  "ShowRecommendationsEnabled": false
}
EOF

RAM_MB=$(awk '/MemTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 4096)
if [ "$RAM_MB" -ge 7500 ]; then
  cat << 'EOF' > /etc/refraction/mem-profile.env
BRAVE_CACHE=268435456
EDGE_CACHE=268435456
EOF
fi

cat << 'EOF' > /etc/sysctl.d/99-refraction-browser.conf
net.ipv4.tcp_fastopen = 3
vm.page-cluster = 0
vm.dirty_background_ratio = 5
vm.dirty_ratio = 15
EOF
sysctl --system >/dev/null 2>&1 || true

if command -v dnsmasq >/dev/null 2>&1 || apt-get install -y --no-install-recommends dnsmasq-base >/dev/null 2>&1; then
  printf '[main]\ndns=dnsmasq\n' > /etc/NetworkManager/conf.d/10-refraction-dns-cache.conf
  printf 'cache-size=4096\nmin-cache-ttl=300\n' > /etc/NetworkManager/dnsmasq.d/refraction-cache.conf
  [ "$MODE_FLAG" = "ota" ] && systemctl reload NetworkManager.service 2>/dev/null || true
fi

cat << 'EOF' > /etc/fonts/local.conf
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <match target="font">
    <edit name="antialias" mode="assign"><bool>true</bool></edit>
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
    <edit name="rgba" mode="assign"><const>rgb</const></edit>
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
  </match>
</fontconfig>
EOF

for t in man-db.timer apt-daily.timer apt-daily-upgrade.timer e2scrub_all.timer; do
  systemctl mask "$t" >/dev/null 2>&1 || true
done

echo "${OS_VER}" > /etc/refraction/version
rm -f "$IN_PROGRESS"
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
