#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.9.5"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Native C++ Control Center, Peek Fix, Opaque Titlebars & Unified Motion ==="

echo "==> [1/5] Locating & installing ${PKG_NAME}..."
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

echo "==> [2/5] Retiring legacy GTK swaync in favor of native C++20 Control Center & Notifications..."
if [ -f /etc/systemd/user/refraction-session.target ]; then
  sed -i 's/\brefraction-swaync\.service\b//g; s/  */ /g' /etc/systemd/user/refraction-session.target
fi
rm -f /etc/systemd/user/refraction-swaync.service
pkill -x swaync 2>/dev/null || true

cat << 'EOF' > /usr/local/bin/refraction-control-center
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-control
EOF
chmod 755 /usr/local/bin/refraction-control-center

echo "==> [3/5] Ensuring direct non-root sysfs backlight write permission & fast brightness keys..."
cat << 'EOF' > /etc/udev/rules.d/90-refraction-backlight.rules
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF
usermod -aG video "$USER_NAME" 2>/dev/null || true
udevadm control --reload-rules 2>/dev/null || true
udevadm trigger --subsystem-match=backlight 2>/dev/null || true

cat << 'EOF' > /usr/local/bin/refraction-brightness
#!/bin/bash
case "${1:-}" in
  up)   exec /usr/bin/refraction-ctl brightness up ;;
  down) exec /usr/bin/refraction-ctl brightness down ;;
esac
EOF
chmod 755 /usr/local/bin/refraction-brightness

echo "==> [4/5] Fixing Wayfire opaque titlebar colors (native float RGBA) & crisp 150ms motion..."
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

  awk '
    /^\[(decoration|winshadows|animate|switcher)\]/ { skip=1; next }
    /^\[/ { skip=0 }
    !skip { print }
  ' "$wf" > "${wf}.tmp" && mv "${wf}.tmp" "$wf"

  sed -i 's|refraction-brightness up|/usr/local/bin/refraction-brightness up|g; s|refraction-brightness down|/usr/local/bin/refraction-brightness down|g' "$wf"

  cat << EOF >> "$wf"

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 20
font = Inter Medium 9
button_order = close minimize maximize

[winshadows]
enabled_views = type is "toplevel" & floating is true
shadow_color = 0.0 0.0 0.0 0.52
shadow_radius = 28
vertical_offset = 6
horizontal_offset = 0
glow_intensity = 0.0

[animate]
open_animation = zoom
close_animation = fade
duration = 150
startup_duration = 150
enabled_for = (type is "toplevel" | (type is "x-or" & focussable is true))

[switcher]
next_view = <alt> KEY_TAB
prev_view = <alt> <shift> KEY_TAB
duration = 120
initial_animation = 100
view_thumbnail_scale = 1.0
EOF
done

echo "==> [5/5] Restoring ownership..."
chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now! ==="
