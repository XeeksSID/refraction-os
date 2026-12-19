#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.9.6"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Unified Button Order & Browser Double-Ribbon Fix ==="

echo "==> [1/4] Locating & installing ${PKG_NAME}..."
DEB_URL=$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: RefractionOTA" \
  "https://api.github.com/repos/${REPO}/releases?per_page=15" \
  | jq -r --arg name "$PKG_NAME" '.[].assets[] | select(.name == $name) | .browser_download_url' \
  | head -n 1)

if [ -z "$DEB_URL" ] || [ "$DEB_URL" = "null" ]; then
  echo "ERROR: Could not find ${PKG_NAME} in GitHub Releases. Run the C++ build workflow for ${PKG_VER} first."
  exit 1
fi

curl -fsSL "$DEB_URL" -o "$DEB_TMP"
dpkg-deb --info "$DEB_TMP" >/dev/null
apt-get update -qq
apt-get install -y --allow-downgrades "$DEB_TMP"
rm -f "$DEB_TMP"

echo "==> [2/4] Removing double titlebar ribbon from Edge, Brave & Gemini profiles..."
pkill -u "$USER_NAME" -f "/opt/microsoft/msedge/msedge" 2>/dev/null || true
pkill -u "$USER_NAME" -f "/opt/brave.com/brave/brave" 2>/dev/null || true
sleep 1

shopt -s nullglob
for pref in \
  "$USER_HOME/.config/microsoft-edge/"*/Preferences \
  "$USER_HOME/.config/BraveSoftware/Brave-Browser/"*/Preferences \
  "$USER_HOME/.local/share/refraction-gemini/"*/Preferences; do
  [ -f "$pref" ] || continue
  if jq -c '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$pref" > "${pref}.tmp" 2>/dev/null; then
    mv "${pref}.tmp" "$pref"
  else
    rm -f "${pref}.tmp"
  fi
done
shopt -u nullglob

echo "==> [3/4] Locking GTK3/4 & GSettings globally to :minimize,maximize,close..."
cat << 'EOF' > /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
[org.gnome.desktop.wm.preferences]
button-layout=':minimize,maximize,close'

[org.gnome.desktop.interface]
cursor-theme='Bibata-Modern-Classic'
cursor-size=24
font-name='Inter 10'
EOF
glib-compile-schemas /usr/share/glib-2.0/schemas/ || true

for cfg_root in /etc "$SKEL_CFG" "$USER_CFG"; do
  for gtkver in gtk-3.0 gtk-4.0; do
    mkdir -p "$cfg_root/$gtkver"
    SFILE="$cfg_root/$gtkver/settings.ini"
    [ -f "$SFILE" ] || printf '[Settings]\n' > "$SFILE"
    sed -i '/^gtk-decoration-layout=/d' "$SFILE"
    printf 'gtk-decoration-layout=:minimize,maximize,close\n' >> "$SFILE"
  done
done

echo "==> [4/4] Fixing Wayfire [decoration] button order & excluding browsers/Terminal..."
MODE="dark"
if [ -f "$USER_CFG/refraction/theme.json" ]; then
  MODE=$(jq -r '.mode // "dark"' "$USER_CFG/refraction/theme.json" 2>/dev/null || echo "dark")
fi

if [ "$MODE" = "light" ]; then
  WF_ACT="0.922 0.894 0.855 1.0"
  WF_INACT="0.875 0.847 0.808 1.0"
else
  WF_ACT="0.082 0.106 0.141 1.0"
  WF_INACT="0.063 0.082 0.114 1.0"
fi

for wf in "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini"; do
  [ -f "$wf" ] || continue

  # Ensure client-side decorations are preferred in [core]
  sed -i '/^preferred_decoration_mode\s*=/d' "$wf"
  sed -i '/^\[core\]/a preferred_decoration_mode = client' "$wf"

  # Replace [decoration] cleanly with Windows button order + browser/terminal ignore_views
  awk '
    /^\[decoration\]/ { skip=1; next }
    /^\[/ { skip=0 }
    !skip { print }
  ' "$wf" > "${wf}.tmp" && mv "${wf}.tmp" "$wf"

  cat << EOF >> "$wf"

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 20
font = Inter Medium 9
button_order = minimize maximize close
ignore_views = (app_id contains "edge") | (app_id contains "Edge") | (app_id contains "msedge") | (app_id contains "brave") | (app_id contains "Brave") | (app_id contains "gemini") | (app_id contains "Gemini") | (app_id contains "chromium") | (app_id contains "foot")
EOF
done

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG" "$USER_HOME/.local/share/refraction-gemini" 2>/dev/null || true

su - "$USER_NAME" -c '
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"
  gsettings set org.gnome.desktop.wm.preferences button-layout ":minimize,maximize,close" 2>/dev/null || true
' || true

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now! ==="
