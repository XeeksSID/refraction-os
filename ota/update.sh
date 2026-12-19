#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.9.0"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Zero-Python Win10 Peek, MacBook Chrome, Cursor & TaskMon Fix ==="

echo "==> [1/6] Ensuring jq, grim, Bibata macOS cursor & Wayfire Window Shadows..."
apt-get update -qq
apt-get install -y --no-install-recommends jq grim wl-clipboard bibata-cursor-theme wayfire-plugin-winshadows

echo "==> [2/6] Locating & installing ${PKG_NAME} from GitHub Releases..."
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
apt-get install -y --allow-downgrades "$DEB_TMP"
rm -f "$DEB_TMP"

echo "==> [3/6] Installing cute macOS-style cursor (Bibata-Modern-Classic) system-wide..."
mkdir -p /usr/share/icons/default
cat << 'EOF' > /usr/share/icons/default/index.theme
[Icon Theme]
Inherits=Bibata-Modern-Classic
EOF

for prof in /etc/skel/.bash_profile "$USER_HOME/.bash_profile"; do
  if [ -f "$prof" ]; then
    sed -i '/XCURSOR_THEME=/d' "$prof"
    sed -i '/export XCURSOR_SIZE=/i \  export XCURSOR_THEME=Bibata-Modern-Classic' "$prof"
  fi
done

echo "==> [4/6] Applying MacBook Traffic-Light Buttons & Opaque System-Color Titlebars (GTK3/4)..."
cat << 'EOF' > /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
[org.gnome.desktop.wm.preferences]
button-layout='close,minimize,maximize:'

[org.gnome.desktop.interface]
cursor-theme='Bibata-Modern-Classic'
cursor-size=24
font-name='Inter 10'
EOF
glib-compile-schemas /usr/share/glib-2.0/schemas/ || true

MODE="dark"
if [ -f "$USER_CFG/refraction/theme.json" ]; then
  MODE=$(jq -r '.mode // "dark"' "$USER_CFG/refraction/theme.json" 2>/dev/null || echo "dark")
fi

if [ "$MODE" = "light" ]; then
  TB_BG="#ebe4da"
  TB_INACT="#dfd8ce"
  TB_FG="#1e293b"
  TB_BORDER="rgba(30, 41, 59, 0.14)"
  WF_ACT="#ebe4daff"
  WF_INACT="#dfd8ceff"
else
  TB_BG="#151b24"
  TB_INACT="#10151d"
  TB_FG="#e2e8f0"
  TB_BORDER="rgba(240, 244, 248, 0.10)"
  WF_ACT="#151b24ff"
  WF_INACT="#10151dff"
fi

for cfg_root in "$SKEL_CFG" "$USER_CFG"; do
  for gtkver in gtk-3.0 gtk-4.0; do
    mkdir -p "$cfg_root/$gtkver"

    # Update settings.ini cursor + font
    SFILE="$cfg_root/$gtkver/settings.ini"
    [ -f "$SFILE" ] || printf '[Settings]\n' > "$SFILE"
    sed -i '/^gtk-cursor-theme-name=/d; /^gtk-cursor-theme-size=/d; /^gtk-decoration-layout=/d' "$SFILE"
    printf 'gtk-cursor-theme-name=Bibata-Modern-Classic\ngtk-cursor-theme-size=24\ngtk-decoration-layout=close,minimize,maximize:\n' >> "$SFILE"

    # Opaque system-color titlebars + real MacBook Red/Yellow/Green traffic-light buttons
    cat << EOF > "$cfg_root/$gtkver/gtk.css"
headerbar, .titlebar {
    background-color: ${TB_BG};
    background-image: none;
    color: ${TB_FG};
    border-bottom: 1px solid ${TB_BORDER};
    box-shadow: none;
    min-height: 34px;
    padding: 0 10px;
    font-family: "Inter", sans-serif;
    font-weight: 500;
}

headerbar:backdrop, .titlebar:backdrop {
    background-color: ${TB_INACT};
    color: alpha(${TB_FG}, 0.65);
}

headerbar button.titlebutton,
.titlebar button.titlebutton {
    min-width: 13px;
    min-height: 13px;
    padding: 0;
    margin: 0 3px;
    border-radius: 999px;
    border: 1px solid rgba(0, 0, 0, 0.20);
    box-shadow: none;
    background-image: none;
    color: transparent;
    -gtk-icon-shadow: none;
}

headerbar button.titlebutton.close,
.titlebar button.titlebutton.close {
    background-color: #ff5f57;
}
headerbar button.titlebutton.minimize,
.titlebar button.titlebutton.minimize {
    background-color: #febc2e;
}
headerbar button.titlebutton.maximize,
.titlebar button.titlebutton.maximize {
    background-color: #28c840;
}

headerbar:backdrop button.titlebutton,
.titlebar:backdrop button.titlebutton {
    background-color: alpha(${TB_FG}, 0.22);
    border-color: transparent;
}

headerbar button.titlebutton:hover,
.titlebar button.titlebutton:hover {
    color: rgba(0, 0, 0, 0.72);
    opacity: 0.92;
}
EOF
  done
done

echo "==> [5/6] Configuring opaque Wayfire titlebars, MacBook order, drop shadows & Win+D..."
for wf in "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini"; do
  [ -f "$wf" ] || continue

  # Enable winshadows plugin in [core] if not already enabled
  if ! grep -q 'winshadows' "$wf"; then
    sed -i 's/^plugins = \(.*\)$/plugins = \1 winshadows/' "$wf"
  fi

  # Remove old [decoration] and [winshadows] sections and write clean opaque system-color ones
  awk '
    /^\[decoration\]/ { skip=1; next }
    /^\[winshadows\]/ { skip=1; next }
    /^\[/ { skip=0 }
    !skip { print }
  ' "$wf" > "${wf}.tmp" && mv "${wf}.tmp" "$wf"

  # Set Bibata-Modern-Classic cursor in [input]
  sed -i '/^cursor_theme\s*=/d; /^cursor_size\s*=/d' "$wf"
  sed -i '/^\[input\]/a cursor_theme = Bibata-Modern-Classic\ncursor_size = 24' "$wf"

  # Wire Win+D Show Desktop in [command]
  sed -i '/^binding_showdesk\s*=/d; /^command_showdesk\s*=/d' "$wf"
  sed -i '/^\[command\]/a binding_showdesk = <super> KEY_D\ncommand_showdesk = /usr/bin/refraction-ctl show-desktop' "$wf"

  cat << EOF >> "$wf"

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 28
font = Inter Medium 10
button_order = close minimize maximize

[winshadows]
enabled_views = type is "toplevel" & floating is true
shadow_color = #00000088
shadow_radius = 28
vertical_offset = 6
horizontal_offset = 0
glow_intensity = 0.0
EOF
done

echo "==> [6/6] Fixing ownership & applying live gsettings..."
chown -R "$USER_NAME:$USER_NAME" "$USER_CFG" "$USER_HOME/.bash_profile" 2>/dev/null || true

su - "$USER_NAME" -c '
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"
  gsettings set org.gnome.desktop.wm.preferences button-layout "close,minimize,maximize:" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-theme "Bibata-Modern-Classic" 2>/dev/null || true
  gsettings set org.gnome.desktop.interface cursor-size 24 2>/dev/null || true
' || true

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now to apply all MacBook/Win10 upgrades! ==="
