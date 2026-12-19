#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.9.7"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Apple Liquid Glass, Dock Wave, Centered Control Center & Universal Traffic Lights ==="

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

echo "==> [2/4] Enabling GTK traffic-light window controls across Brave, Edge & Gemini..."
pkill -u "$USER_NAME" -f "/opt/microsoft/msedge/msedge" 2>/dev/null || true
pkill -u "$USER_NAME" -f "/opt/brave.com/brave/brave" 2>/dev/null || true
sleep 1

shopt -s nullglob
for pref in \
  "$USER_HOME/.config/microsoft-edge/"*/Preferences \
  "$USER_HOME/.config/BraveSoftware/Brave-Browser/"*/Preferences \
  "$USER_HOME/.local/share/refraction-gemini/"*/Preferences; do
  [ -f "$pref" ] || continue
  if jq -c '
      .browser = ((.browser // {}) + {"custom_chrome_frame": true})
      | .extensions = ((.extensions // {}) + {"theme": (((.extensions // {}).theme // {}) + {"system_theme": 1, "id": ""})})
    ' "$pref" > "${pref}.tmp" 2>/dev/null; then
    mv "${pref}.tmp" "$pref"
  else
    rm -f "${pref}.tmp"
  fi
done
shopt -u nullglob

echo "==> [3/4] Installing macOS hover-symbol Traffic Lights CSS (GTK3 & GTK4)..."
MODE="dark"
if [ -f "$USER_CFG/refraction/theme.json" ]; then
  MODE=$(jq -r '.mode // "dark"' "$USER_CFG/refraction/theme.json" 2>/dev/null || echo "dark")
fi

if [ "$MODE" = "light" ]; then
  TB_BG="#ebe4da"
  TB_INACT="#dfd8ce"
  TB_FG="#1e293b"
  TB_BORDER="rgba(30, 41, 59, 0.14)"
else
  TB_BG="#151b24"
  TB_INACT="#10151d"
  TB_FG="#e2e8f0"
  TB_BORDER="rgba(240, 244, 248, 0.10)"
fi

for cfg_root in "$SKEL_CFG" "$USER_CFG"; do
  for gtkver in gtk-3.0 gtk-4.0; do
    mkdir -p "$cfg_root/$gtkver"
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
    border: 1px solid rgba(0, 0, 0, 0.22);
    box-shadow: none;
    background-image: none;
    color: transparent;
    -gtk-icon-shadow: none;
    transition: all 100ms ease;
}

headerbar button.titlebutton.minimize,
.titlebar button.titlebutton.minimize {
    background-color: #febc2e;
}
headerbar button.titlebutton.maximize,
.titlebar button.titlebutton.maximize {
    background-color: #28c840;
}
headerbar button.titlebutton.close,
.titlebar button.titlebutton.close {
    background-color: #ff5f57;
}

headerbar:backdrop button.titlebutton,
.titlebar:backdrop button.titlebutton {
    background-color: alpha(${TB_FG}, 0.22);
    border-color: transparent;
    color: transparent;
}

headerbar:hover button.titlebutton,
.titlebar:hover button.titlebutton {
    color: rgba(0, 0, 0, 0.65);
}

headerbar button.titlebutton:hover,
.titlebar button.titlebutton:hover {
    color: rgba(0, 0, 0, 0.85);
    opacity: 0.94;
}
EOF
  done
done

echo "==> [4/4] Enabling artifact-free Wayfire GPU Kawase blur strictly on fullscreen modal overlays..."
for wf in "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini"; do
  [ -f "$wf" ] || continue

  awk '
    /^\[blur\]/ { skip=1; next }
    /^\[/ { skip=0 }
    !skip { print }
  ' "$wf" > "${wf}.tmp" && mv "${wf}.tmp" "$wf"

  cat << 'EOF' >> "$wf"

[blur]
method = kawase
kawase_degrade = 3
kawase_iterations = 2
kawase_offset = 2.5
blur_by_default = (app_id is "refraction-control-center") | (app_id is "refraction-launcher") | (app_id is "refraction-spotlight") | (app_id is "refraction-taskview") | (app_id is "refraction-power") | (app_id is "refraction-sysmon") | (app_id is "refraction-clipboard")
EOF
done

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG" "$USER_HOME/.local/share/refraction-gemini" 2>/dev/null || true

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now! ==="
