#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Layer 1: Universal Core OS (C++20 Shell, Browsers, Wayfire, GTK, OTA CLI)
# Strictly NEVER touches GRUB, Plymouth, initramfs, or storage/fstab tuning.
# ==============================================================================
OS_VER="${OS_VER:-2.9.6.1}"
SHELL_DEB_VER="${SHELL_DEB_VER:-2.9.6}"
PKG_NAME="refraction-shell_${SHELL_DEB_VER}_amd64.deb"
REPO="${REPO:-XeeksSID/refraction-os}"
SKEL_CFG="${SKEL_CFG:-/etc/skel/.config}"
MODE_FLAG="${MODE_FLAG:-iso}"
DEB_TMP="/tmp/${PKG_NAME}"

echo "==> [Layer 1/3] Applying universal desktop, C++20 shell, browsers & session..."

mkdir -p \
  "$SKEL_CFG/refraction" "$SKEL_CFG/gtk-3.0" "$SKEL_CFG/gtk-4.0" \
  /etc/systemd/user /etc/systemd/user/refraction-shell.service.d \
  /etc/brave/policies/managed /etc/opt/edge/policies/managed \
  /etc/refraction /usr/local/bin /usr/local/lib/refraction \
  /usr/share/icons/default /usr/share/xdg-desktop-portal

# 1. Remove Legacy Bars/Daemons Without Ever Touching user-setup or live-config
apt-mark manual user-setup live-boot live-config live-config-systemd sudo 2>/dev/null || true
apt-get purge -y \
  waybar sway-notification-center wf-shell wofi wlogout greetd preload celluloid \
  2>/dev/null || true

rm -rf \
  "$SKEL_CFG/waybar" "$SKEL_CFG/swaync" \
  /etc/xdg/autostart/*waybar* /etc/xdg/autostart/*swaync* \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/bin/refraction-start-swaync \
  /etc/systemd/user/refraction-osd.service \
  /etc/systemd/user/refraction-battery.service \
  /etc/systemd/user/refraction-topbar.service \
  /etc/systemd/user/refraction-dock.service \
  /etc/systemd/user/refraction-desktop-menu.service \
  /etc/systemd/user/refraction-clock.service \
  /etc/systemd/user/refraction-focus.service \
  /etc/systemd/user/refraction-launcher.service \
  /etc/systemd/user/refraction-swaync.service 2>/dev/null || true

# 2. Ensure Verified C++20 Shell (.deb v2.9.6) + Optional Window Shadows
CUR_SHELL_VER=$(dpkg-query -W -f='${Version}' refraction-shell 2>/dev/null || true)
if [ "$CUR_SHELL_VER" != "$SHELL_DEB_VER" ]; then
  echo "    Installing ${PKG_NAME} from GitHub Releases..."
  DEB_URL=$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: RefractionOS" \
    "https://api.github.com/repos/${REPO}/releases?per_page=100" \
    | jq -r --arg name "$PKG_NAME" '.[].assets[] | select(.name == $name) | .browser_download_url' \
    | head -n 1)
  if [ -z "$DEB_URL" ] || [ "$DEB_URL" = "null" ]; then
    echo "ERROR: Could not find ${PKG_NAME} in GitHub Releases."
    exit 1
  fi
  curl -fsSL "$DEB_URL" -o "$DEB_TMP"
  dpkg-deb --info "$DEB_TMP" >/dev/null
  apt-get update -qq
  apt-get install -y --allow-downgrades "$DEB_TMP"
  rm -f "$DEB_TMP"
else
  echo "    refraction-shell ${SHELL_DEB_VER} already installed."
fi

HAS_WINSHADOWS=0
if dpkg -s wayfire-plugin-winshadows >/dev/null 2>&1 || apt-get install -y --no-install-recommends wayfire-plugin-winshadows 2>/dev/null; then
  HAS_WINSHADOWS=1
fi

# 3. Wayland Portals & Zero AT-SPI Lag
grep -q '^NO_AT_BRIDGE=1' /etc/environment 2>/dev/null || echo 'NO_AT_BRIDGE=1' >> /etc/environment
cat << 'EOF' > /usr/share/xdg-desktop-portal/wayfire-portals.conf
[preferred]
default=gtk;wlr
org.freedesktop.impl.portal.Screencast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
EOF

# 4. Priority-Scheduled systemd --user Session (Shell gets Top BFQ Priority; Background Daemons Yield)
cat << 'EOF' > /etc/systemd/user/refraction-session.target
[Unit]
Description=Refraction OS Desktop Shell Target
Wants=refraction-shell.service refraction-polkit.service refraction-idle.service refraction-thunar.service
EOF

cat << 'EOF' > /etc/systemd/user/refraction-shell.service.d/99-refraction-prio.conf
[Service]
Nice=-5
IOSchedulingClass=best-effort
IOSchedulingPriority=0
EOF

cat << 'EOF' > /etc/systemd/user/refraction-thunar.service
[Unit]
Description=Thunar Fast-Open File Manager Daemon
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=10
IOSchedulingClass=idle
ExecStartPre=/bin/sleep 4
ExecStart=/usr/bin/thunar --daemon
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-polkit.service
[Unit]
Description=LXPolkit Authentication Agent
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=5
IOSchedulingClass=idle
ExecStart=/usr/bin/lxpolkit
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-idle.service
[Unit]
Description=Swayidle Auto-Lock & Sleep Lock
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=5
IOSchedulingClass=idle
ExecStart=/usr/bin/swayidle -w timeout 600 '/usr/local/bin/refraction-lock' before-sleep '/usr/local/bin/refraction-lock'
Restart=on-failure
RestartSec=2
EOF

# 5. Clean Managed Browser Policies (Zero First-Run Extension Stall) & Initial Preferences
cat << 'EOF' > /etc/brave/policies/managed/refraction.json
{
  "BraveRewardsDisabled": true,
  "BraveWalletDisabled": true,
  "BraveVPNDisabled": true,
  "BraveAIChatEnabled": false,
  "BraveNewsDisabled": true,
  "HighEfficiencyModeEnabled": true,
  "HighEfficiencyModeTimeBeforeDiscardInMinutes": 15,
  "MetricsReportingEnabled": false
}
EOF

cat << 'EOF' > /etc/opt/edge/policies/managed/refraction.json
{
  "StartupBoostEnabled": false,
  "BackgroundModeEnabled": false,
  "SleepingTabsEnabled": true,
  "SleepingTabsTimeout": 900,
  "HardwareAccelerationModeEnabled": true,
  "HideFirstRunExperience": true,
  "MetricsReportingEnabled": false
}
EOF

for bdir in /opt/brave.com/brave /opt/microsoft/msedge; do
  if [ -d "$bdir" ]; then
    printf '{"browser":{"custom_chrome_frame":true}}\n' > "$bdir/initial_preferences"
  fi
done

# 6. Pure Bash + jq Browser Wrappers (RAM-Adaptive Cache + Atomic custom_chrome_frame Guard)
cat << 'EOF' > /usr/local/bin/refraction-brave
#!/bin/bash
BRAVE_CACHE=134217728
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
CACHE_DIR="/dev/shm/refraction-cache-$USER/brave"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true

# Atomic pure-jq guard: ensures built-in tab-row buttons (zero Wayfire double-ribbon)
if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  BASE="$HOME/.config/BraveSoftware/Brave-Browser"
  mkdir -p "$BASE/Default"
  for fp in "$BASE/Default/Preferences" "$BASE"/Profile*/Preferences; do
    if [ -f "$fp" ]; then
      if [ "$(jq -r '.browser.custom_chrome_frame // false' "$fp" 2>/dev/null || echo false)" != "true" ]; then
        tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
      fi
    elif [ "$fp" = "$BASE/Default/Preferences" ]; then
      printf '{"browser":{"custom_chrome_frame":true}}\n' > "$fp"
    fi
  done
fi

/usr/bin/brave-browser \
  --ozone-platform=wayland --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$BRAVE_CACHE" "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
EDGE_CACHE=134217728
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
CACHE_DIR="/dev/shm/refraction-cache-$USER/edge"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true

# Atomic pure-jq guard: guarantees native — □ × controls on Edge XWayland windows
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  BASE="$HOME/.config/microsoft-edge"
  mkdir -p "$BASE/Default"
  for fp in "$BASE/Default/Preferences" "$BASE"/Profile*/Preferences; do
    if [ -f "$fp" ]; then
      if [ "$(jq -r '.browser.custom_chrome_frame // false' "$fp" 2>/dev/null || echo false)" != "true" ]; then
        tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
      fi
    elif [ "$fp" = "$BASE/Default/Preferences" ]; then
      printf '{"browser":{"custom_chrome_frame":true}}\n' > "$fp"
    fi
  done
fi

/usr/bin/microsoft-edge-stable \
  --ozone-platform=x11 --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$EDGE_CACHE" "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
GEMINI_CACHE=83886080
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/brave-browser \
  --ozone-platform=wayland --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$GEMINI_CACHE" \
  --user-data-dir="$HOME/.local/share/refraction-gemini" \
  --app=https://gemini.google.com --class=refraction-gemini "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "refraction-gemini" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-files
#!/bin/bash
export GDK_BACKEND=wayland
export NO_AT_BRIDGE=1
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
if ! timeout 2 /usr/bin/thunar "$@" >/dev/null 2>&1; then
  pkill -u "$USER" -f "thunar --daemon" 2>/dev/null || true
  sleep 0.15
  nohup /usr/bin/thunar "$@" >/dev/null 2>&1 &
fi
EOF

# 7. Native C++20 refraction-ctl Shims & Session Helpers
cat << 'EOF' > /usr/local/bin/refraction-launcher
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-start
EOF

cat << 'EOF' > /usr/local/bin/refraction-spotlight
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-spotlight
EOF

cat << 'EOF' > /usr/local/bin/refraction-taskview
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-taskview
EOF

cat << 'EOF' > /usr/local/bin/refraction-power
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-power
EOF

cat << 'EOF' > /usr/local/bin/refraction-sysmon
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-sysmon
EOF

cat << 'EOF' > /usr/local/bin/refraction-clipboard
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-clipboard
EOF

cat << 'EOF' > /usr/local/bin/refraction-control-center
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-control
EOF

cat << 'EOF' > /usr/local/bin/refraction-brightness
#!/bin/bash
case "${1:-}" in
  up)   exec /usr/bin/refraction-ctl brightness up ;;
  down) exec /usr/bin/refraction-ctl brightness down ;;
esac
EOF

cat << 'EOF' > /usr/local/bin/refraction-volume
#!/bin/bash
case "${1:-}" in
  up)   wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
  down) wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
  mute) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
esac
OUT=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || echo "Volume: 0.50")
PCT=$(awk '{printf "%d", $2 * 100 + 0.5}' <<< "$OUT")
MUTED=0
[[ "$OUT" == *"MUTED"* ]] && MUTED=1
exec /usr/bin/refraction-ctl osd volume "$PCT" "$MUTED"
EOF

cat << 'EOF' > /usr/local/bin/refraction-screenshot
#!/bin/bash
set -euo pipefail
MODE="${1:-area}"
SAVE_DIR="$HOME/Pictures/Screenshots"
mkdir -p "$SAVE_DIR"
FILE="$SAVE_DIR/Screenshot_$(date +%Y-%m-%d_%H-%M-%S).png"
if [ "$MODE" = "area" ]; then
  pgrep -x slurp >/dev/null && exit 0
  REGION=$(slurp -d -b '#0b121588' -c '#73a9c6ff' -s '#73a9c622' -w 2 || true)
  [ -z "$REGION" ] && exit 0
  grim -g "$REGION" "$FILE"
  LABEL="Snipped to Clipboard"
else
  grim "$FILE"
  LABEL="Full Screen Captured"
fi
wl-copy --type image/png < "$FILE"
notify-send -t 3000 "$LABEL" "Saved to Pictures/Screenshots (Ctrl+V to paste)" || true
EOF

cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
pgrep -x swaylock >/dev/null 2>&1 && exit 0
CFG="$HOME/.config/refraction/theme.json"
MODE="dark"; ACC="73a9c6"; WP=""
if [ -f "$CFG" ]; then
  MODE=$(jq -r '.mode // "dark"' "$CFG" 2>/dev/null || echo "dark")
  ACC=$(jq -r '.accent // "#73a9c6"' "$CFG" 2>/dev/null | tr -d '#')
  [ "${#ACC}" -ne 6 ] && ACC="73a9c6"
  for k in wallpaper_blur wallpaper; do
    cand=$(jq -r ".${k} // empty" "$CFG" 2>/dev/null || true)
    cand="${cand/#\~/$HOME}"
    if [ -n "$cand" ] && [ -f "$cand" ]; then WP="$cand"; break; fi
  done
fi
if [ -z "$WP" ]; then
  for cand in /usr/share/backgrounds/refraction/misty-forest-blur.png /usr/share/backgrounds/refraction/misty-forest.png; do
    [ -f "$cand" ] && WP="$cand" && break
  done
fi
if [ "$MODE" = "light" ]; then
  BG="f4efe8"; INSIDE="f6f1e9cc"; RING="1e293b44"; TEXT="1e293bff"
else
  BG="0d131a"; INSIDE="111720cc"; RING="f0f4f833"; TEXT="e2e8f0ff"
fi
ARGS=(
  -f -c "$BG" --font Inter --indicator-radius 92 --indicator-thickness 7
  --inside-color "$INSIDE" --ring-color "$RING" --key-hl-color "${ACC}ff"
  --bs-hl-color "f87171ff" --text-color "$TEXT" --line-color "00000000"
  --separator-color "00000000" --inside-ver-color "$INSIDE" --ring-ver-color "${ACC}ff"
  --text-ver-color "$TEXT" --inside-wrong-color "$INSIDE" --ring-wrong-color "f87171ff"
  --text-wrong-color "f87171ff" --ring-caps-lock-color "fbbf24ff" --text-caps-lock-color "fbbf24ff"
  --show-failed-attempts --ignore-empty-password
)
[ -n "$WP" ] && ARGS+=(-i "$WP" -s fill)
exec /usr/bin/swaylock "${ARGS[@]}"
EOF

cat << 'EOF' > /usr/local/bin/refraction-start-nightlight
#!/bin/bash
pkill -x wlsunset 2>/dev/null || true
CFG="$HOME/.config/refraction/theme.json"
if [ -f "$CFG" ] && [ "$(jq -r '.night_light // false' "$CFG" 2>/dev/null)" = "true" ]; then
  TEMP=$(jq -r '.night_temp // 4200' "$CFG" 2>/dev/null || echo 4200)
  exec wlsunset -T 6500 -t "$TEMP"
fi
EOF

cat << 'EOF' > /usr/local/bin/refraction-power-action
#!/bin/bash
set -euo pipefail
dmesg -n 1 2>/dev/null || true
if [ "${1:-poweroff}" = "reboot" ]; then
  exec systemctl reboot -i --no-block
else
  exec systemctl poweroff -i --no-block
fi
EOF

cat << 'EOF' > /usr/local/bin/refraction-shutdown-ui
#!/bin/bash
exec sudo /usr/local/bin/refraction-power-action "${1:-poweroff}"
EOF

cat << 'EOF' > /usr/local/bin/refraction-apply-theme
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
gtk-cursor-theme-size=24
gtk-decoration-layout=:minimize,maximize,close
INIEOF
  cat << CSSEOF > "$HOME/.config/$gtkver/gtk.css"
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 14px; min-height: 14px; padding: 0; margin: 0 4px; border-radius: 9999px; border: none; box-shadow: none; background-image: none; color: transparent; }
headerbar button.titlebutton image, .titlebar button.titlebutton image { -gtk-icon-transform: scale(0.65); }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.25); color: transparent; }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0, 0, 0, 0.78); background-image: none; box-shadow: none; opacity: 0.94; }
CSSEOF
done
if [ -f "$HOME/.config/wayfire.ini" ]; then
  sed -i "s|^active_color = .*|active_color = ${WF_ACT}|; s|^inactive_color = .*|inactive_color = ${WF_INACT}|" "$HOME/.config/wayfire.ini"
fi
gsettings set org.gnome.desktop.interface color-scheme "$SCHEME" 2>/dev/null || true
gsettings set org.gnome.desktop.wm.preferences button-layout ":minimize,maximize,close" 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
/usr/bin/refraction-ctl reload-theme 2>/dev/null || true
EOF

# Frame-0 wallpaper + non-blocking session startup (eliminates 26s post-login black screen)
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
WP="/usr/share/backgrounds/refraction/misty-forest.png"
if [ -f "$HOME/.config/refraction/theme.json" ]; then
  CAND=$(jq -r '.wallpaper // empty' "$HOME/.config/refraction/theme.json" 2>/dev/null || true)
  CAND="${CAND/#\~/$HOME}"
  [ -n "$CAND" ] && [ -f "$CAND" ] && WP="$CAND"
fi
pkill -x swaybg 2>/dev/null || true
swaybg -i "$WP" -m fill >/dev/null 2>&1 &

if [ -z "${WAYFIRE_SOCKET:-}" ]; then
  WAYFIRE_SOCKET=$(ls -1 /run/user/"$(id -u)"/wayfire-wayland-*.socket /tmp/wayfire-wayland-*.socket 2>/dev/null | tail -n 1 || true)
  export WAYFIRE_SOCKET
fi
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
export XCURSOR_THEME="${XCURSOR_THEME:-Bibata-Modern-Classic}"
export XCURSOR_SIZE="${XCURSOR_SIZE:-24}"

# Single non-blocking env propagation (dbus-update-activation-environment --systemd updates both D-Bus & systemd)
timeout 3 dbus-update-activation-environment --systemd \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD MESA_SHADER_CACHE_MAX_SIZE \
  XCURSOR_THEME XCURSOR_SIZE >/dev/null 2>&1 || \
  systemctl --user import-environment \
    WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
    XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true

(xdg-user-dirs-update >/dev/null 2>&1 || true) &

systemctl --user daemon-reload 2>/dev/null || true
systemctl --user restart --no-block refraction-session.target 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &

# Defer warmer 15s at idle I/O priority so it never steals disk seeks during login
(sleep 15; exec ionice -c 3 nice -n 19 /usr/bin/refraction-warmer) >/dev/null 2>&1 &
EOF

# 8. Pure-Bash Channel-Aware OTA Engine (Supports beta/stable + Boot Lock Control)
cat << 'EOF' > /usr/local/bin/refraction-apply-ota
#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
MODE="${1:-}"
if [ "$MODE" = "--ota" ]; then
  SCRIPT="${2:-}"; NEW_VER="${3:-}"; TARGET_USER="${4:-refraction}"; TARGET_HOME="${5:-/home/refraction}"
  [ -n "$SCRIPT" ] && [ -f "$SCRIPT" ] || { echo "Error: Missing update script."; exit 1; }
  export REFRACTION_USER="$TARGET_USER" REFRACTION_HOME="$TARGET_HOME"
  chmod +x "$SCRIPT"
  echo "==> Running Refraction OS patch (target version: ${NEW_VER:-custom})..."
  bash "$SCRIPT"
  if [ -n "$NEW_VER" ]; then mkdir -p /etc/refraction; echo "$NEW_VER" > /etc/refraction/version; fi
  echo "==> Patch completed successfully."
  exit 0
fi
if [ "$MODE" = "--apt" ]; then
  echo "==> Checking Debian, Browser & Driver repositories..."
  apt-get update
  apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade
  apt-get -y autoremove && apt-get clean
  echo "==> All system packages, drivers & browsers are up to date."
  exit 0
fi
exit 1
EOF

cat << 'EOF' > /usr/local/bin/refraction-ota
#!/bin/bash
set -euo pipefail
REPO="XeeksSID/refraction-os"
CONF="/etc/refraction/machine.conf"
VER_FILE="/etc/refraction/version"
API_HDR=(-H "Accept: application/vnd.github.raw+json" -H "User-Agent: RefractionOTA")

CHANNEL="stable"
BOOT_LOCKED="true"
[ -f "$CONF" ] && source "$CONF"

save_conf() {
  mkdir -p /etc/refraction
  printf 'CHANNEL=%s\nBOOT_LOCKED=%s\n' "$CHANNEL" "$BOOT_LOCKED" > "$CONF"
}

manifest_path() {
  if [ "$CHANNEL" = "beta" ]; then echo "ota/manifest-beta.json"; else echo "ota/manifest.json"; fi
}

CMD="${1:-status}"
case "$CMD" in
  status|check)
    CUR=$(cat "$VER_FILE" 2>/dev/null || echo "unknown")
    MP=$(manifest_path)
    JSON=$(curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/${MP}")
    LATEST=$(jq -r '.version // "unknown"' <<< "$JSON")
    TITLE=$(jq -r '.title // ""' <<< "$JSON")
    echo "Installed : v${CUR}"
    echo "Channel   : ${CHANNEL} (${MP})"
    echo "Boot Lock : ${BOOT_LOCKED}"
    echo "Latest    : v${LATEST} — ${TITLE}"
    ;;
  channel)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota channel beta|stable"; exit 1; }
    NEW_CH="${2:-}"
    [[ "$NEW_CH" =~ ^(beta|stable)$ ]] || { echo "Usage: sudo refraction-ota channel beta|stable"; exit 1; }
    CHANNEL="$NEW_CH"
    save_conf
    echo "Switched update channel to: ${CHANNEL}"
    ;;
  lock-boot)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
    BOOT_LOCKED="true"; save_conf; echo "BOOT_LOCKED=true (GRUB/Plymouth/initramfs protected)."
    ;;
  unlock-boot)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
    BOOT_LOCKED="false"; save_conf; echo "BOOT_LOCKED=false (next upgrade may update boot layer, then auto-relocks)."
    ;;
  upgrade)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota upgrade [--unlock-boot]"; exit 1; }
    EXTRA_FLAG=""
    [ "${2:-}" = "--unlock-boot" ] && EXTRA_FLAG="--unlock-boot"
    MP=$(manifest_path)
    JSON=$(curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/${MP}")
    LATEST=$(jq -r '.version' <<< "$JSON")
    echo "==> Fetching update v${LATEST} (${CHANNEL} channel)..."
    TMP_UPD=$(mktemp /tmp/refraction-ota-XXXXXX.sh)
    trap 'rm -f "$TMP_UPD"' EXIT
    curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/ota/update.sh" -o "$TMP_UPD"
    chmod 755 "$TMP_UPD"
    TARGET_USER="${SUDO_USER:-$(awk -F: '$3 >= 1000 && $3 < 65000 && $6 ~ /^\/home\// { print $1; exit }' /etc/passwd || true)}"
    TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6 || echo "/home/$TARGET_USER")
    REFRACTION_USER="$TARGET_USER" REFRACTION_HOME="$TARGET_HOME" bash "$TMP_UPD" $EXTRA_FLAG
    ;;
  rollback)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota rollback"; exit 1; }
    exec /usr/local/sbin/refraction-rollback
    ;;
  *)
    echo "Usage: refraction-ota {status|channel beta|stable|lock-boot|unlock-boot|upgrade [--unlock-boot]|rollback}"
    exit 1
    ;;
esac
EOF

# 9. Zero-Python Native Settings Wrappers (Preserves Existing GUI Helpers on Installed Laptops)
cat << 'EOF' > /usr/local/bin/refraction-bluetooth
#!/bin/bash
/usr/sbin/rfkill unblock bluetooth 2>/dev/null || true
bluetoothctl power on >/dev/null 2>&1 || true
if command -v blueman-manager >/dev/null 2>&1; then
  exec blueman-manager "$@"
fi
exec foot --app-id=refraction-bluetooth -T "Bluetooth" bluetoothctl
EOF

if [ ! -x /usr/local/bin/refraction-wifi ]; then
  cat << 'EOF' > /usr/local/bin/refraction-wifi
#!/bin/bash
/usr/sbin/rfkill unblock wifi 2>/dev/null || true
exec foot --app-id=refraction-wifi -T "Wi-Fi Networks" nmtui-connect
EOF
fi

if [ ! -x /usr/local/bin/refraction-update ]; then
  cat << 'EOF' > /usr/local/bin/refraction-update
#!/bin/bash
exec foot --app-id=refraction-update -T "Refraction Update" bash -c 'refraction-ota status; echo ""; read -rp "Install update now? [y/N] " ans; [[ "$ans" =~ ^[Yy]$ ]] && sudo refraction-ota upgrade; read -rp "Press Enter to close..."'
EOF
fi

if [ ! -x /usr/local/bin/refraction-studio ]; then
  cat << 'EOF' > /usr/local/bin/refraction-studio
#!/bin/bash
exec foot --app-id=refraction-studio -T "Refraction Theme" bash -c 'echo "Edit ~/.config/refraction/theme.json and run refraction-apply-theme"; cat ~/.config/refraction/theme.json 2>/dev/null; read -rp "Press Enter to close..."'
EOF
fi

chmod 755 \
  /usr/local/bin/refraction-brave /usr/local/bin/refraction-edge \
  /usr/local/bin/refraction-gemini /usr/local/bin/refraction-files \
  /usr/local/bin/refraction-launcher /usr/local/bin/refraction-spotlight \
  /usr/local/bin/refraction-taskview /usr/local/bin/refraction-power \
  /usr/local/bin/refraction-sysmon /usr/local/bin/refraction-clipboard \
  /usr/local/bin/refraction-control-center /usr/local/bin/refraction-brightness \
  /usr/local/bin/refraction-volume /usr/local/bin/refraction-screenshot \
  /usr/local/bin/refraction-lock /usr/local/bin/refraction-start-nightlight \
  /usr/local/bin/refraction-power-action /usr/local/bin/refraction-shutdown-ui \
  /usr/local/bin/refraction-apply-theme /usr/local/bin/refraction-session-start \
  /usr/local/bin/refraction-bluetooth /usr/local/bin/refraction-apply-ota \
  /usr/local/bin/refraction-ota /usr/local/bin/refraction-wifi \
  /usr/local/bin/refraction-studio /usr/local/bin/refraction-update

# 10. Cursor, GTK Traffic Lights, .bash_profile & Untruncated Wayfire Config
cat << 'EOF' > /usr/share/icons/default/index.theme
[Icon Theme]
Inherits=Bibata-Modern-Classic
EOF

cat << 'EOF' > /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
[org.gnome.desktop.wm.preferences]
button-layout=':minimize,maximize,close'
[org.gnome.desktop.interface]
cursor-theme='Bibata-Modern-Classic'
cursor-size=24
font-name='Inter 10'
color-scheme='prefer-dark'
EOF
glib-compile-schemas /usr/share/glib-2.0/schemas/ || true

write_desktop_profile() {
  local TARGET_HOME="$1"
  local TARGET_CFG="$TARGET_HOME/.config"
  local PRESERVE_THEME="$2"
  mkdir -p "$TARGET_CFG/refraction" "$TARGET_CFG/gtk-3.0" "$TARGET_CFG/gtk-4.0"

  cat << 'EOF' > "$TARGET_HOME/.bash_profile"
[ -f ~/.profile ] && . ~/.profile
[ -f ~/.bashrc ] && . ~/.bashrc
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ]; then
  export XDG_CURRENT_DESKTOP=wayfire
  export XDG_SESSION_TYPE=wayland
  export GDK_BACKEND=wayland
  export MOZ_ENABLE_WAYLAND=1
  export NO_AT_BRIDGE=1
  export LIBVA_DRIVER_NAME=radeonsi
  export VDPAU_DRIVER=radeonsi
  export AMD_VULKAN_ICD=RADV
  export MESA_SHADER_CACHE_MAX_SIZE=2G
  export XCURSOR_THEME=Bibata-Modern-Classic
  export XCURSOR_SIZE=24
  clear
  if nice -n -5 true 2>/dev/null; then
    nice -n -5 wayfire >/dev/null 2>&1
  else
    wayfire >/dev/null 2>&1
  fi
  systemctl --user stop refraction-session.target >/dev/null 2>&1 || true
  exit 0
fi
EOF

  if [ "$PRESERVE_THEME" != "1" ] || [ ! -f "$TARGET_CFG/refraction/theme.json" ]; then
    cat << 'EOF' > "$TARGET_CFG/refraction/theme.json"
{
  "preset": "misty-forest",
  "mode": "dark",
  "wallpaper": "/usr/share/backgrounds/refraction/misty-forest.png",
  "wallpaper_blur": "/usr/share/backgrounds/refraction/misty-forest-blur.png",
  "opacity": 0.82,
  "radius": 16,
  "accent": "#73a9c6",
  "show_clock": true,
  "show_focus": true,
  "night_light": false,
  "night_temp": 4200
}
EOF
  fi

  local THEME_MODE="dark"
  THEME_MODE=$(jq -r '.mode // "dark"' "$TARGET_CFG/refraction/theme.json" 2>/dev/null || echo "dark")
  local GTK_THEME="Adwaita-dark" DARK_FLAG=1 TB_BG="#151b24" TB_INACT="#10151d" TB_FG="#e2e8f0" TB_BORDER="rgba(240, 244, 248, 0.10)"
  local WF_ACT="0.082 0.106 0.141 1.0" WF_INACT="0.063 0.082 0.114 1.0"
  if [ "$THEME_MODE" = "light" ]; then
    GTK_THEME="Adwaita"; DARK_FLAG=0; TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
    WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
  fi

  for gtkver in gtk-3.0 gtk-4.0; do
    cat << EOF > "$TARGET_CFG/$gtkver/settings.ini"
[Settings]
gtk-theme-name=${GTK_THEME}
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=Inter 10
gtk-application-prefer-dark-theme=${DARK_FLAG}
gtk-cursor-theme-name=Bibata-Modern-Classic
gtk-cursor-theme-size=24
gtk-decoration-layout=:minimize,maximize,close
EOF
    cat << EOF > "$TARGET_CFG/$gtkver/gtk.css"
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 14px; min-height: 14px; padding: 0; margin: 0 4px; border-radius: 9999px; border: none; box-shadow: none; background-image: none; color: transparent; }
headerbar button.titlebutton image, .titlebar button.titlebutton image { -gtk-icon-transform: scale(0.65); }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.25); color: transparent; }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0, 0, 0, 0.78); background-image: none; box-shadow: none; opacity: 0.94; }
EOF
  done

  local WF_PLUGINS="foreign-toplevel alpha animate autostart blur command decoration grid ipc ipc-rules move place resize switcher vswitch window-rules wm-actions"
  [ "$HAS_WINSHADOWS" = "1" ] && WF_PLUGINS="${WF_PLUGINS} winshadows"

  cat << EOF > "$TARGET_CFG/wayfire.ini"
[core]
plugins = ${WF_PLUGINS}
preferred_decoration_mode = client
xwayland = true

[autostart]
autostart_wf_shell = false
session = /usr/local/bin/refraction-session-start

[input]
natural_scroll = true
tap_to_click = true
disable_while_typing = true
mouse_accel_profile = adaptive
cursor_theme = Bibata-Modern-Classic
cursor_size = 24

[blur]
method = kawase
kawase_degrade = 3
kawase_iterations = 1
kawase_offset = 2.0

[animate]
open_animation = fade
close_animation = fade
minimize_animation = fade
duration = 115
startup_duration = 120
enabled_for = (type is "toplevel" | (type is "x-or" & focussable is true))

[place]
mode = center

[switcher]
next_view = <alt> KEY_TAB
prev_view = <alt> <shift> KEY_TAB
duration = 95
initial_animation = 80
view_thumbnail_scale = 1.0

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 20
font = Inter Medium 9
button_order = minimize maximize close
ignore_views = (app_id contains "brave") | (app_id contains "Brave") | (app_id contains "edge") | (app_id contains "Edge") | (app_id contains "msedge") | (app_id contains "gemini") | (app_id contains "chromium") | (app_id contains "foot") | (app_id contains "refraction-") | (app_id contains "sumatra") | (app_id contains "Sumatra")

[winshadows]
enabled_views = type is "toplevel" & floating is true
shadow_color = 0.0 0.0 0.0 0.52
shadow_radius = 28
vertical_offset = 6
horizontal_offset = 0
glow_intensity = 0.0

[grid]
slot_l = <super> KEY_LEFT
slot_r = <super> KEY_RIGHT
slot_c = <super> KEY_UP
restore = <super> KEY_DOWN

[wm-actions]
toggle_maximize = <alt> KEY_F10
minimize = <super> KEY_H

[command]
binding_launcher = <super>
command_launcher = /usr/local/bin/refraction-launcher
binding_spotlight = <alt> KEY_SPACE
command_spotlight = /usr/local/bin/refraction-spotlight
binding_taskview = <super> KEY_TAB
command_taskview = /usr/local/bin/refraction-taskview
binding_clipboard = <super> KEY_V
command_clipboard = /usr/local/bin/refraction-clipboard
binding_showdesk = <super> KEY_D
command_showdesk = /usr/bin/refraction-ctl show-desktop
binding_sysmon = <ctrl> <shift> KEY_ESC
command_sysmon = /usr/local/bin/refraction-sysmon
binding_cad = <ctrl> <alt> KEY_DELETE
command_cad = /usr/local/bin/refraction-sysmon
binding_terminal = <super> KEY_ENTER
command_terminal = foot
binding_lock = <super> KEY_L
command_lock = /usr/local/bin/refraction-lock
binding_ss_area = KEY_SYSRQ
command_ss_area = /usr/local/bin/refraction-screenshot area
binding_ss_area_alt = KEY_PRINT
command_ss_area_alt = /usr/local/bin/refraction-screenshot area
binding_ss_win = <super> <shift> KEY_S
command_ss_win = /usr/local/bin/refraction-screenshot area
binding_ss_full = <shift> KEY_SYSRQ
command_ss_full = /usr/local/bin/refraction-screenshot full
binding_ss_full_alt = <shift> KEY_PRINT
command_ss_full_alt = /usr/local/bin/refraction-screenshot full
binding_vol_up = KEY_VOLUMEUP
command_vol_up = /usr/local/bin/refraction-volume up
binding_vol_down = KEY_VOLUMEDOWN
command_vol_down = /usr/local/bin/refraction-volume down
binding_vol_mute = KEY_MUTE
command_vol_mute = /usr/local/bin/refraction-volume mute
binding_brt_up = KEY_BRIGHTNESSUP
command_brt_up = /usr/local/bin/refraction-brightness up
binding_brt_down = KEY_BRIGHTNESSDOWN
command_brt_down = /usr/local/bin/refraction-brightness down
EOF
}

write_desktop_profile "/etc/skel" "0"
for gtkver in gtk-3.0 gtk-4.0; do
  mkdir -p "/etc/$gtkver"
  cp "$SKEL_CFG/$gtkver/settings.ini" "/etc/$gtkver/settings.ini"
done

# Sync all real user accounts on OTA (preserving theme.json & patching browser Preferences via jq)
if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    rm -rf "$uhome/.config/waybar" "$uhome/.config/swaync" 2>/dev/null || true
    write_desktop_profile "$uhome" "1"
    usermod -aG video "$uname" 2>/dev/null || true

    pkill -u "$uname" -f "/opt/microsoft/msedge/msedge" 2>/dev/null || true
    pkill -u "$uname" -f "/opt/brave.com/brave/brave" 2>/dev/null || true
    sleep 0.4
    for fp in \
      "$uhome"/.config/microsoft-edge/*/Preferences \
      "$uhome"/.config/BraveSoftware/Brave-Browser/*/Preferences; do
      [ -f "$fp" ] || continue
      tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
    done
    chown -R "$uname:$uname" "$uhome/.config" "$uhome/.bash_profile" 2>/dev/null || true
  done < /etc/passwd
fi

gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Dark 2>/dev/null || true
echo "==> [Layer 1/3] Complete."
