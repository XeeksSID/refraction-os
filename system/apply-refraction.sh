#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS — Single Source of Truth (Used by BOTH ISO Build & Live OTA)
# ==============================================================================
PKG_VER="2.9.6"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
SKEL_CFG="/etc/skel/.config"

MODE_FLAG="iso"
for arg in "$@"; do
  case "$arg" in
    --mode=ota) MODE_FLAG="ota" ;;
    --mode=iso) MODE_FLAG="iso" ;;
  esac
done

USER_NAME="${REFRACTION_USER:-$(ls -1 /home 2>/dev/null | head -n 1 || true)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"

echo "=== [Refraction OS v${PKG_VER}] Applying Unified System State (mode=${MODE_FLAG}) ==="

mkdir -p \
  "$SKEL_CFG/refraction" "$SKEL_CFG/gtk-3.0" "$SKEL_CFG/gtk-4.0" \
  /etc/systemd/user /etc/systemd/user.conf.d /etc/systemd/journald.conf.d \
  /etc/sysctl.d /etc/tlp.d /etc/pipewire/pipewire.conf.d /etc/fonts \
  /etc/udev/rules.d /etc/polkit-1/rules.d /etc/sudoers.d \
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

# 2. Install Compiled C++20 Shell (.deb) + Optional Window Shadows
echo "==> [1/6] Installing ${PKG_NAME}..."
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

HAS_WINSHADOWS=0
if apt-get install -y --no-install-recommends wayfire-plugin-winshadows 2>/dev/null; then
  HAS_WINSHADOWS=1
fi

# 3. Hardware Tuning, Security Policies & Wayland Environment
echo "==> [2/6] Applying hardware tuning, Polkit, sudoers & portals..."

cat << 'EOF' > /etc/polkit-1/rules.d/50-refraction-hardware.rules
polkit.addRule(function(action, subject) {
  if (subject.local && subject.active) {
    if (
      action.id.indexOf("org.freedesktop.NetworkManager.") === 0 ||
      action.id.indexOf("org.bluez.") === 0 ||
      action.id.indexOf("org.blueman.") === 0 ||
      action.id.indexOf("org.freedesktop.udisks2.") === 0 ||
      action.id.indexOf("org.freedesktop.login1.") === 0
    ) {
      return polkit.Result.YES;
    }
  }
});
EOF

cat << 'EOF' > /etc/sudoers.d/refraction-ota
ALL ALL=(root) NOPASSWD: /usr/local/bin/refraction-apply-ota
EOF
chmod 440 /etc/sudoers.d/refraction-ota

cat << 'EOF' > /etc/sudoers.d/refraction-power
ALL ALL=(root) NOPASSWD: /usr/local/bin/refraction-power-action
EOF
chmod 440 /etc/sudoers.d/refraction-power

grep -q '^NO_AT_BRIDGE=1' /etc/environment 2>/dev/null || echo 'NO_AT_BRIDGE=1' >> /etc/environment
cat << 'EOF' > /usr/share/xdg-desktop-portal/wayfire-portals.conf
[preferred]
default=gtk;wlr
org.freedesktop.impl.portal.Screencast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
EOF

cat << 'EOF' > /etc/systemd/zram-generator.conf
[zram0]
zram-size = ram / 2
compression-algorithm = lz4
swap-priority = 100
EOF

cat << 'EOF' > /etc/sysctl.d/99-refraction-perf.conf
vm.swappiness = 100
vm.page-cluster = 0
vm.vfs_cache_pressure = 50
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.dirty_background_bytes = 16777216
vm.dirty_bytes = 48234496
kernel.sched_autogroup_enabled = 1
kernel.printk = 0 0 0 0
EOF

cat << 'EOF' > /etc/systemd/journald.conf.d/99-refraction-ram.conf
[Journal]
Storage=volatile
RuntimeMaxUse=32M
MaxRetentionSec=1day
EOF

cat << 'EOF' > /etc/systemd/user.conf.d/99-refraction-nice.conf
[Manager]
DefaultLimitNICE=-10
EOF

cat << 'EOF' > /etc/udev/rules.d/60-refraction-hdd-scheduler.rules
ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq"
EOF

cat << 'EOF' > /etc/udev/rules.d/90-refraction-backlight.rules
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF

cat << 'EOF' > /etc/pipewire/pipewire.conf.d/99-refraction-audio.conf
context.properties = {
  default.clock.min-quantum = 1024
}
EOF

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
fc-cache -f >/dev/null 2>&1 || true

cat << 'EOF' > /etc/tlp.d/99-refraction-snappy.conf
CPU_SCALING_GOVERNOR_ON_AC=performance
CPU_SCALING_GOVERNOR_ON_BAT=schedutil
CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=1
RADEON_DPM_PERF_LEVEL_ON_AC=auto
RADEON_DPM_PERF_LEVEL_ON_BAT=auto
SATA_LINKPWR_ON_AC=max_performance
SATA_LINKPWR_ON_BAT=med_power_with_dipm
DISK_APM_LEVEL_ON_AC="254 254"
DISK_APM_LEVEL_ON_BAT="192 192"
DISK_SPINDOWN_TIMEOUT_ON_AC="0 0"
DISK_SPINDOWN_TIMEOUT_ON_BAT="120 120"
RUNTIME_PM_ON_AC=on
EOF

for t in man-db.timer apt-daily-upgrade.timer; do
  systemctl disable "$t" 2>/dev/null || true
done

# 4. systemd --user Supervision, Wrappers & Browser Policies
echo "==> [3/6] Installing systemd --user units, browser wrappers & C++ shims..."

cat << 'EOF' > /etc/systemd/user/refraction-session.target
[Unit]
Description=Refraction OS Desktop Shell Target
Wants=refraction-shell.service refraction-thunar.service refraction-polkit.service refraction-idle.service
EOF

cat << 'EOF' > /etc/systemd/user/refraction-thunar.service
[Unit]
Description=Thunar Fast-Open File Manager Daemon
PartOf=refraction-session.target
[Service]
ExecStart=/usr/bin/thunar --daemon
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-polkit.service
[Unit]
Description=LXPolkit Authentication Agent
PartOf=refraction-session.target
[Service]
ExecStart=/usr/bin/lxpolkit
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-idle.service
[Unit]
Description=Swayidle Auto-Lock & Sleep Lock
PartOf=refraction-session.target
[Service]
ExecStart=/usr/bin/swayidle -w timeout 600 '/usr/local/bin/refraction-lock' before-sleep '/usr/local/bin/refraction-lock'
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/brave/policies/managed/refraction.json
{
  "BraveRewardsDisabled": true,
  "BraveWalletDisabled": true,
  "BraveVPNDisabled": true,
  "BraveAIChatEnabled": false,
  "BraveNewsDisabled": true,
  "HighEfficiencyModeEnabled": true,
  "HighEfficiencyModeTimeBeforeDiscardInMinutes": 15,
  "ExtensionInstallForcelist": [
    "omkfmpieigblcllmkgbflkikinpkodlk;https://clients2.google.com/service/update2/crx"
  ]
}
EOF

cat << 'EOF' > /etc/opt/edge/policies/managed/refraction.json
{
  "StartupBoostEnabled": false,
  "BackgroundModeEnabled": false,
  "SleepingTabsEnabled": true,
  "SleepingTabsTimeout": 900,
  "HardwareAccelerationModeEnabled": true
}
EOF

cat << 'EOF' > /usr/local/bin/refraction-brave
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/brave"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/brave-browser \
  --ozone-platform-hint=auto --password-store=basic --ignore-gpu-blocklist \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size=134217728 "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
CACHE_DIR="/dev/shm/refraction-cache-$USER/edge"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/microsoft-edge-stable \
  --ozone-platform=x11 --password-store=basic --ignore-gpu-blocklist \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size=134217728 "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/brave-browser \
  --ozone-platform-hint=auto --password-store=basic --ignore-gpu-blocklist \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size=83886080 \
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
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; min-height: 34px; padding: 0 10px; font-family: "Inter", sans-serif; font-weight: 500; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 13px; min-height: 13px; padding: 0; margin: 0 3px; border-radius: 999px; border: 1px solid rgba(0,0,0,0.22); box-shadow: none; background-image: none; color: transparent; -gtk-icon-shadow: none; transition: all 100ms ease; }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.22); border-color: transparent; color: transparent; }
headerbar:hover button.titlebutton, .titlebar:hover button.titlebutton { color: rgba(0,0,0,0.65); }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0,0,0,0.85); opacity: 0.94; }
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

cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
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
systemctl --user import-environment \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD MESA_SHADER_CACHE_MAX_SIZE \
  XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true
dbus-update-activation-environment --systemd \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  XCURSOR_THEME XCURSOR_SIZE >/dev/null 2>&1 || true
xdg-user-dirs-update 2>/dev/null || true
WP="/usr/share/backgrounds/refraction/misty-forest.png"
if [ -f "$HOME/.config/refraction/theme.json" ]; then
  CAND=$(jq -r '.wallpaper // empty' "$HOME/.config/refraction/theme.json" 2>/dev/null || true)
  CAND="${CAND/#\~/$HOME}"
  [ -n "$CAND" ] && [ -f "$CAND" ] && WP="$CAND"
fi
pkill -x swaybg 2>/dev/null || true
swaybg -i "$WP" -m fill >/dev/null 2>&1 &
sleep 0.15
systemctl --user daemon-reload 2>/dev/null || true
systemctl --user restart refraction-session.target 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
/usr/bin/refraction-warmer >/dev/null 2>&1 &
EOF

# 5. Clean Standalone Settings Apps (Bluetooth, Wi-Fi, Studio, Update Center)
echo "==> [4/6] Installing Bluetooth, Wi-Fi, Studio & Update Center..."

cat << 'EOF' > /usr/local/bin/refraction-bluetooth
#!/bin/bash
rfkill unblock bluetooth 2>/dev/null || true
bluetoothctl power on >/dev/null 2>&1 || true
exec blueman-manager "$@"
EOF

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

cat << 'EOF' > /usr/local/lib/refraction/refraction-wifi.py
#!/usr/bin/env python3
import re, subprocess, threading, gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GLib

class WifiManager(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.set_wmclass("refraction-wifi", "refraction-wifi")
        self.set_default_size(420, 480); self.set_position(Gtk.WindowPosition.CENTER)
        hb = Gtk.HeaderBar(); hb.set_show_close_button(True); hb.set_title("Wi-Fi Networks")
        refresh_btn = Gtk.Button(label="Refresh"); refresh_btn.get_style_context().add_class("wifi-btn")
        refresh_btn.connect("clicked", lambda b: self.scan_async()); hb.pack_start(refresh_btn); self.set_titlebar(hb)
        self.apply_css()
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        for m in ("top", "bottom", "start", "end"): getattr(root, f"set_margin_{m}")(14)
        self.add(root)
        self.status_lbl = Gtk.Label(label="Scanning nearby networks...")
        self.status_lbl.set_xalign(0); self.status_lbl.set_line_wrap(True); self.status_lbl.get_style_context().add_class("wifi-sub")
        root.pack_start(self.status_lbl, False, False, 0)
        scroll = Gtk.ScrolledWindow(); scroll.set_vexpand(True); root.pack_start(scroll, True, True, 0)
        self.list_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6); scroll.add(self.list_box)
        self.pw_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        pw_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.pw_entry = Gtk.Entry(); self.pw_entry.set_visibility(False); self.pw_entry.set_placeholder_text("Enter Wi-Fi password")
        self.pw_entry.get_style_context().add_class("wifi-entry"); self.pw_entry.connect("activate", lambda e: self.do_connect_pw())
        pw_row.pack_start(self.pw_entry, True, True, 0)
        conn_btn = Gtk.Button(label="Connect"); conn_btn.get_style_context().add_class("wifi-primary")
        conn_btn.connect("clicked", lambda b: self.do_connect_pw()); pw_row.pack_end(conn_btn, False, False, 0)
        self.pw_box.pack_start(pw_row, False, False, 0)
        show_pw = Gtk.CheckButton(label="Show password")
        show_pw.connect("toggled", lambda cb: self.pw_entry.set_visibility(cb.get_active()))
        self.pw_box.pack_start(show_pw, False, False, 0); root.pack_end(self.pw_box, False, False, 0)
        self.selected_ssid = None; self.show_all(); self.pw_box.hide(); self.scan_async()

    def apply_css(self):
        p = Gtk.CssProvider()
        p.load_from_data(b"""
        window { background-color: #131922; color: #e2e8f0; font-family: "Inter", sans-serif; }
        .wifi-sub { font-size: 12px; color: rgba(220,227,238,0.68); }
        .wifi-row { background: rgba(240,244,248,0.05); border: 1px solid rgba(240,244,248,0.08); border-radius: 11px; padding: 10px 12px; color: #e2e8f0; box-shadow: none; }
        .wifi-row:hover { background: rgba(115,169,198,0.18); border-color: rgba(115,169,198,0.38); }
        .wifi-active { border-color: #73a9c6; background: rgba(115,169,198,0.16); }
        .wifi-btn { background: rgba(240,244,248,0.08); color: #e2e8f0; border: none; border-radius: 8px; padding: 4px 10px; box-shadow: none; }
        .wifi-entry { background: rgba(240,244,248,0.08); color: #e2e8f0; border: 1px solid #73a9c6; border-radius: 8px; padding: 6px 10px; }
        .wifi-primary { background: #73a9c6; color: #0e131a; font-weight: 600; border-radius: 8px; padding: 6px 14px; border: none; box-shadow: none; }
        """)
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def scan_async(self):
        self.status_lbl.set_text("Scanning nearby Wi-Fi networks..."); self.pw_box.hide()
        def worker():
            subprocess.run(["rfkill", "unblock", "wifi"], stderr=subprocess.DEVNULL)
            subprocess.run(["nmcli", "radio", "wifi", "on"], stderr=subprocess.DEVNULL)
            out = subprocess.run(["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "device", "wifi", "list", "--rescan", "yes"], capture_output=True, text=True).stdout
            nets, seen = [], set()
            for line in out.splitlines():
                parts = re.split(r"(?<!\\):", line)
                if len(parts) < 4: continue
                in_use = parts[0] == "*"; ssid = parts[1].replace("\\:", ":").strip()
                if not ssid or ssid in seen: continue
                seen.add(ssid); nets.append((in_use, ssid, parts[2], parts[3]))
            GLib.idle_add(self.render_networks, nets)
        threading.Thread(target=worker, daemon=True).start()

    def render_networks(self, nets):
        for c in self.list_box.get_children(): self.list_box.remove(c)
        if not nets:
            self.status_lbl.set_text("No Wi-Fi networks found. Click Refresh to scan again."); return False
        self.status_lbl.set_text(f"Found {len(nets)} network(s). Click one to connect:")
        for in_use, ssid, sig, sec in nets:
            btn = Gtk.Button(); btn.get_style_context().add_class("wifi-row")
            if in_use: btn.get_style_context().add_class("wifi-active")
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            lbl = Gtk.Label(label=ssid); lbl.set_xalign(0); row.pack_start(lbl, True, True, 0)
            tag = "Connected  •  " if in_use else ""
            meta = Gtk.Label(label=f"{tag}{sig}%{'  Secured' if sec else ''}")
            meta.get_style_context().add_class("wifi-sub"); row.pack_end(meta, False, False, 0)
            btn.add(row); btn.connect("clicked", self.on_select_net, ssid, sec); self.list_box.pack_start(btn, False, False, 0)
        self.list_box.show_all(); return False

    def on_select_net(self, btn, ssid, sec):
        self.selected_ssid = ssid
        if not sec: self.connect_async(ssid, None)
        else:
            self.pw_entry.set_text(""); self.pw_entry.set_placeholder_text(f"Password for {ssid}")
            self.pw_box.show_all(); self.pw_entry.grab_focus()

    def do_connect_pw(self):
        if self.selected_ssid: self.connect_async(self.selected_ssid, self.pw_entry.get_text())

    def connect_async(self, ssid, pw):
        self.status_lbl.set_text(f"Connecting to {ssid}..."); self.pw_box.hide()
        def worker():
            cmd = ["nmcli", "device", "wifi", "connect", ssid] + (["password", pw] if pw else [])
            res = subprocess.run(cmd, capture_output=True, text=True)
            msg = f"Connected to {ssid}." if res.returncode == 0 else f"Failed: {res.stderr.strip() or 'Check password'}"
            GLib.idle_add(self.status_lbl.set_text, msg)
            if res.returncode == 0: GLib.idle_add(self.scan_async)
        threading.Thread(target=worker, daemon=True).start()

if __name__ == "__main__":
    w = WifiManager(); w.connect("destroy", Gtk.main_quit); Gtk.main()
EOF

cat << 'EOF' > /usr/local/bin/refraction-wifi
#!/bin/bash
exec /usr/local/lib/refraction/refraction-wifi.py "$@"
EOF

cat << 'EOF' > /usr/local/lib/refraction/refraction-studio.py
#!/usr/bin/env python3
import json, os, shutil, subprocess, gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GdkPixbuf
from PIL import Image, ImageFilter

HOME = os.path.expanduser("~")
REF_DIR = os.path.join(HOME, ".config", "refraction")
THEME_FILE = os.path.join(REF_DIR, "theme.json")
BG_DIR = "/usr/share/backgrounds/refraction"

PRESETS = [
    {"id": "misty-forest", "name": "Misty Forest", "mode": "dark", "wallpaper": f"{BG_DIR}/misty-forest.png", "wallpaper_blur": f"{BG_DIR}/misty-forest-blur.png", "accent": "#73a9c6", "opacity": 0.82, "radius": 16},
    {"id": "warm-paper", "name": "Warm Paper", "mode": "light", "wallpaper": f"{BG_DIR}/warm-paper.png", "wallpaper_blur": f"{BG_DIR}/warm-paper-blur.png", "accent": "#8c6d46", "opacity": 0.84, "radius": 16},
    {"id": "midnight-oled", "name": "Midnight OLED", "mode": "dark", "wallpaper": f"{BG_DIR}/midnight-oled.png", "wallpaper_blur": f"{BG_DIR}/midnight-oled-blur.png", "accent": "#60a5fa", "opacity": 0.86, "radius": 14},
    {"id": "pastel-blossom", "name": "Pastel Blossom", "mode": "light", "wallpaper": f"{BG_DIR}/pastel-blossom.png", "wallpaper_blur": f"{BG_DIR}/pastel-blossom-blur.png", "accent": "#9b6b9e", "opacity": 0.80, "radius": 18},
]

class RefractionStudio(Gtk.Window):
    def __init__(self):
        super().__init__(title="Refraction Studio")
        self.set_wmclass("refraction-studio", "refraction-studio")
        self.set_default_size(760, 500); self.set_resizable(False); self.set_position(Gtk.WindowPosition.CENTER)
        hb = Gtk.HeaderBar(); hb.set_show_close_button(True); hb.set_title("Refraction Studio"); self.set_titlebar(hb)
        self.theme = self.load_theme(); self.apply_css()
        root = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0); self.add(root)
        sidebar = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6); sidebar.set_size_request(196, -1)
        sidebar.get_style_context().add_class("studio-sidebar"); root.pack_start(sidebar, False, False, 0)
        brand = Gtk.Label(label="Personalize"); brand.set_xalign(0); brand.get_style_context().add_class("studio-brand")
        sidebar.pack_start(brand, False, False, 0)
        self.stack = Gtk.Stack(); self.stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE); self.stack.set_transition_duration(120)
        self.nav_buttons = {}
        for key, label in (("appearance", "Themes & Wallpaper"), ("glass", "Glass & Mode"), ("widgets", "Desktop Widgets"), ("eyecare", "Night Shift")):
            btn = Gtk.Button(label=label); btn.get_child().set_xalign(0); btn.get_style_context().add_class("nav-btn")
            btn.connect("clicked", lambda b, k=key: self.set_active_nav(k))
            sidebar.pack_start(btn, False, False, 0); self.nav_buttons[key] = btn
        right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12); right.get_style_context().add_class("studio-main")
        root.pack_start(right, True, True, 0); right.pack_start(self.stack, True, True, 0)
        self.stack.add_named(self.build_appearance_page(), "appearance")
        self.stack.add_named(self.build_glass_page(), "glass")
        self.stack.add_named(self.build_widgets_page(), "widgets")
        self.stack.add_named(self.build_eyecare_page(), "eyecare")
        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        self.status_lbl = Gtk.Label(label=""); self.status_lbl.set_xalign(0); self.status_lbl.get_style_context().add_class("studio-sub")
        footer.pack_start(self.status_lbl, True, True, 0)
        apply_btn = Gtk.Button(label="Apply Live"); apply_btn.get_style_context().add_class("primary-btn")
        apply_btn.connect("clicked", self.on_apply); footer.pack_end(apply_btn, False, False, 0)
        right.pack_end(footer, False, False, 0); self.set_active_nav("appearance")

    def apply_css(self):
        p = Gtk.CssProvider()
        p.load_from_data(b"""
        window { background-color: #131922; color: #e2e8f0; font-family: "Inter", sans-serif; }
        .studio-sidebar { background-color: #0e131a; border-right: 1px solid rgba(240,244,248,0.08); padding: 18px 14px; }
        .studio-main { background-color: #131922; padding: 20px 24px; }
        .studio-brand { font-size: 13px; font-weight: 600; color: rgba(220,227,238,0.55); margin-bottom: 8px; padding-left: 8px; }
        .studio-sub { font-size: 12px; color: rgba(220,227,238,0.62); }
        .nav-btn { background: transparent; color: rgba(220,227,238,0.72); border: none; box-shadow: none; border-radius: 10px; padding: 9px 12px; font-size: 13px; }
        .nav-btn:hover { background: rgba(240,244,248,0.06); color: #e2e8f0; }
        .nav-active { background: rgba(115,169,198,0.22); color: #ffffff; font-weight: 500; }
        .preset-card { background: rgba(240,244,248,0.04); border: 1px solid rgba(240,244,248,0.09); border-radius: 13px; padding: 10px; box-shadow: none; }
        .preset-selected { border: 2px solid #73a9c6; background: rgba(115,169,198,0.16); }
        .row-card { background: rgba(240,244,248,0.04); border: 1px solid rgba(240,244,248,0.08); border-radius: 12px; padding: 12px 14px; }
        .secondary-btn { background: rgba(240,244,248,0.08); color: #e2e8f0; border: 1px solid rgba(240,244,248,0.10); border-radius: 10px; padding: 7px 14px; font-size: 12.5px; box-shadow: none; }
        .primary-btn { background: #73a9c6; color: #0e131a; border: none; border-radius: 10px; padding: 9px 22px; font-weight: 600; font-size: 13px; box-shadow: none; }
        switch { background: rgba(240,244,248,0.16); border: none; border-radius: 14px; min-width: 44px; min-height: 24px; }
        switch:checked { background: #73a9c6; }
        switch slider { background: #ffffff; border-radius: 50%; min-width: 18px; min-height: 18px; margin: 3px; }
        """)
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def load_theme(self):
        d = {"preset": "misty-forest", "mode": "dark", "wallpaper": f"{BG_DIR}/misty-forest.png", "wallpaper_blur": f"{BG_DIR}/misty-forest-blur.png", "opacity": 0.82, "radius": 16, "accent": "#73a9c6", "show_clock": True, "show_focus": True, "night_light": False, "night_temp": 4200}
        if os.path.exists(THEME_FILE):
            try: d.update(json.load(open(THEME_FILE, encoding="utf-8")))
            except Exception: pass
        return d

    def set_active_nav(self, key):
        self.stack.set_visible_child_name(key)
        for k, btn in self.nav_buttons.items():
            ctx = btn.get_style_context()
            ctx.add_class("nav-active") if k == key else ctx.remove_class("nav-active")

    def build_appearance_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        grid = Gtk.Grid(column_spacing=12, row_spacing=12); grid.set_column_homogeneous(True); self.preset_btns = {}
        for i, p in enumerate(PRESETS):
            btn = Gtk.Button(); btn.get_style_context().add_class("preset-card")
            inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
            if os.path.exists(p["wallpaper"]):
                try: inner.pack_start(Gtk.Image.new_from_pixbuf(GdkPixbuf.Pixbuf.new_from_file_at_scale(p["wallpaper"], 190, 96, False)), False, False, 0)
                except Exception: pass
            inner.pack_start(Gtk.Label(label=p["name"]), False, False, 0)
            btn.add(inner); btn.connect("clicked", self.on_select_preset, p)
            grid.attach(btn, i % 2, i // 2, 1, 1); self.preset_btns[p["id"]] = btn
        self.highlight_preset(self.theme.get("preset", "misty-forest")); box.pack_start(grid, False, False, 0)
        wp_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10); wp_row.get_style_context().add_class("row-card")
        self.wp_lbl = Gtk.Label(label=f"Wallpaper: {os.path.basename(self.theme['wallpaper'])}"); self.wp_lbl.set_xalign(0); self.wp_lbl.set_ellipsize(3)
        wp_row.pack_start(self.wp_lbl, True, True, 0)
        pick = Gtk.Button(label="Choose Image"); pick.get_style_context().add_class("secondary-btn"); pick.connect("clicked", self.on_pick_wallpaper)
        wp_row.pack_end(pick, False, False, 0); box.pack_start(wp_row, False, False, 0); return box

    def highlight_preset(self, pid):
        for k, btn in self.preset_btns.items():
            ctx = btn.get_style_context()
            ctx.add_class("preset-selected") if k == pid else ctx.remove_class("preset-selected")

    def on_select_preset(self, btn, p):
        self.theme.update(p)
        self.sc_opacity.set_value(int(p["opacity"] * 100)); self.sc_radius.set_value(p["radius"]); self.cb_mode.set_active_id(p["mode"])
        self.wp_lbl.set_text(f"Wallpaper: {os.path.basename(p['wallpaper'])}"); self.highlight_preset(p["id"]); self.on_apply(None)

    def on_pick_wallpaper(self, btn):
        dlg = Gtk.FileChooserDialog(title="Choose Wallpaper", parent=self, action=Gtk.FileChooserAction.OPEN)
        dlg.add_buttons(Gtk.STOCK_CANCEL, Gtk.ResponseType.CANCEL, Gtk.STOCK_OPEN, Gtk.ResponseType.OK)
        flt = Gtk.FileFilter(); flt.set_name("Images"); [flt.add_pattern(x) for x in ("*.png", "*.jpg", "*.jpeg", "*.webp")]; dlg.add_filter(flt)
        if dlg.run() == Gtk.ResponseType.OK:
            src = dlg.get_filename(); os.makedirs(REF_DIR, exist_ok=True)
            dst = os.path.join(REF_DIR, "custom-wallpaper.png"); blur_dst = os.path.join(REF_DIR, "custom-wallpaper-blur.png")
            shutil.copy2(src, dst)
            try: Image.open(src).convert("RGB").filter(ImageFilter.GaussianBlur(radius=22)).save(blur_dst)
            except Exception: blur_dst = dst
            self.theme.update({"preset": "custom", "wallpaper": dst, "wallpaper_blur": blur_dst})
            self.wp_lbl.set_text(f"Wallpaper: {os.path.basename(src)}"); self.highlight_preset(""); self.on_apply(None)
        dlg.destroy()

    def build_glass_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sc_opacity = self.add_slider(box, "Glass Opacity (%)", 60, 96, 2, int(self.theme.get("opacity", 0.82) * 100))
        self.sc_radius = self.add_slider(box, "Corner Radius (px)", 10, 22, 1, self.theme.get("radius", 16))
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10); row.get_style_context().add_class("row-card")
        lbl = Gtk.Label(label="Appearance Mode"); lbl.set_xalign(0); row.pack_start(lbl, True, True, 0)
        self.cb_mode = Gtk.ComboBoxText(); self.cb_mode.append("dark", "Dark Glass"); self.cb_mode.append("light", "Warm Paper Light")
        self.cb_mode.set_active_id(self.theme.get("mode", "dark")); row.pack_end(self.cb_mode, False, False, 0)
        box.pack_start(row, False, False, 0); return box

    def build_widgets_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sw_clock = self.add_toggle(box, "Show Desktop Clock", self.theme.get("show_clock", True))
        self.sw_focus = self.add_toggle(box, "Show Focus Checklist Card", self.theme.get("show_focus", True))
        return box

    def build_eyecare_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sw_night = self.add_toggle(box, "Enable Night Shift (Blue-Light Filter)", self.theme.get("night_light", False))
        self.sc_temp = self.add_slider(box, "Warmth Temperature (K)", 3200, 5200, 100, self.theme.get("night_temp", 4200))
        return box

    def add_slider(self, parent, title, low, high, step, val):
        c = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4); c.get_style_context().add_class("row-card")
        l = Gtk.Label(label=title); l.set_xalign(0); c.pack_start(l, False, False, 0)
        sc = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, low, high, step); sc.set_value(val); sc.set_digits(0)
        c.pack_start(sc, False, False, 0); parent.pack_start(c, False, False, 0); return sc

    def add_toggle(self, parent, title, active):
        r = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10); r.get_style_context().add_class("row-card")
        l = Gtk.Label(label=title); l.set_xalign(0); r.pack_start(l, True, True, 0)
        sw = Gtk.Switch(); sw.set_active(bool(active)); sw.set_valign(Gtk.Align.CENTER); r.pack_end(sw, False, False, 0)
        parent.pack_start(r, False, False, 0); return sw

    def on_apply(self, btn):
        self.theme.update({
            "opacity": round(self.sc_opacity.get_value() / 100.0, 2),
            "radius": int(self.sc_radius.get_value()),
            "mode": self.cb_mode.get_active_id() or "dark",
            "show_clock": self.sw_clock.get_active(),
            "show_focus": self.sw_focus.get_active(),
            "night_light": self.sw_night.get_active(),
            "night_temp": int(self.sc_temp.get_value()),
        })
        os.makedirs(REF_DIR, exist_ok=True)
        with open(THEME_FILE, "w", encoding="utf-8") as f: json.dump(self.theme, f, indent=2)
        subprocess.Popen(["/usr/local/bin/refraction-apply-theme"])
        self.status_lbl.set_text("Applied live.")

if __name__ == "__main__":
    w = RefractionStudio(); w.connect("destroy", Gtk.main_quit); w.show_all(); Gtk.main()
EOF

cat << 'EOF' > /usr/local/bin/refraction-studio
#!/bin/bash
exec /usr/local/lib/refraction/refraction-studio.py "$@"
EOF

cat << 'EOF' > /usr/local/lib/refraction/refraction-update.py
#!/usr/bin/env python3
import json, os, pwd, subprocess, tempfile, threading, urllib.request, gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GLib

REPO = "XeeksSID/refraction-os"
VER_PATH = "/etc/refraction/version"
API_HEADERS = {"Accept": "application/vnd.github.raw+json", "User-Agent": "RefractionUpdate/2.9.6"}

def parse_ver(v):
    try: return tuple(int(x) for x in str(v).strip().lstrip("v").split("."))
    except Exception: return (0, 0, 0)

def read_ver():
    try: return open(VER_PATH, encoding="utf-8").read().strip() or "2.9.6"
    except Exception: return "2.9.6"

class RefractionUpdateCenter(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.set_wmclass("refraction-update", "refraction-update")
        self.set_default_size(540, 460); self.set_position(Gtk.WindowPosition.CENTER)
        hb = Gtk.HeaderBar(); hb.set_show_close_button(True); hb.set_title("Refraction Update"); self.set_titlebar(hb)
        self.apply_css(); self.manifest = None; self.running = False
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        for m in ("top", "bottom", "start", "end"): getattr(root, f"set_margin_{m}")(16)
        self.add(root)
        card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6); card.get_style_context().add_class("up-card")
        root.pack_start(card, False, False, 0)
        top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.status_title = Gtk.Label(label=f"Refraction OS  v{read_ver()}"); self.status_title.set_xalign(0); self.status_title.get_style_context().add_class("up-title")
        top.pack_start(self.status_title, True, True, 0)
        self.check_btn = Gtk.Button(label="Check for Updates"); self.check_btn.get_style_context().add_class("up-primary")
        self.check_btn.connect("clicked", self.on_check); top.pack_end(self.check_btn, False, False, 0)
        card.pack_start(top, False, False, 0)
        self.status_sub = Gtk.Label(label="Checking for Refraction OS updates..."); self.status_sub.set_xalign(0); self.status_sub.set_line_wrap(True); self.status_sub.get_style_context().add_class("up-sub")
        card.pack_start(self.status_sub, False, False, 0)
        self.patch_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8); self.patch_card.get_style_context().add_class("up-patch")
        self.patch_title = Gtk.Label(label=""); self.patch_title.set_xalign(0); self.patch_title.get_style_context().add_class("up-title")
        self.patch_notes = Gtk.Label(label=""); self.patch_notes.set_xalign(0); self.patch_notes.set_line_wrap(True); self.patch_notes.get_style_context().add_class("up-sub")
        self.install_btn = Gtk.Button(label="Download & Install"); self.install_btn.get_style_context().add_class("up-primary"); self.install_btn.connect("clicked", self.on_install_ota)
        pa = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL); pa.pack_end(self.install_btn, False, False, 0)
        for w in (self.patch_title, self.patch_notes, pa): self.patch_card.pack_start(w, False, False, 0)
        root.pack_start(self.patch_card, False, False, 0)
        self.progress = Gtk.ProgressBar(); self.progress.set_pulse_step(0.08); root.pack_start(self.progress, False, False, 0)
        sc = Gtk.ScrolledWindow(); sc.set_vexpand(True); sc.get_style_context().add_class("up-log-wrap")
        self.log_view = Gtk.TextView(); self.log_view.set_editable(False); self.log_view.set_cursor_visible(False); self.log_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR); self.log_view.get_style_context().add_class("up-log")
        self.log_buf = self.log_view.get_buffer(); sc.add(self.log_view); root.pack_start(sc, True, True, 0)
        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.apt_btn = Gtk.Button(label="Update System, Drivers & Browsers"); self.apt_btn.get_style_context().add_class("up-secondary"); self.apt_btn.connect("clicked", self.on_apt_upgrade)
        footer.pack_start(self.apt_btn, False, False, 0)
        self.reboot_btn = Gtk.Button(label="Restart Now"); self.reboot_btn.get_style_context().add_class("up-danger"); self.reboot_btn.connect("clicked", lambda b: subprocess.Popen(["/usr/local/bin/refraction-shutdown-ui", "reboot"]))
        footer.pack_end(self.reboot_btn, False, False, 0); root.pack_end(footer, False, False, 0)
        self.show_all(); self.patch_card.hide(); self.progress.hide(); self.reboot_btn.hide()
        GLib.idle_add(self.on_check, None)

    def apply_css(self):
        p = Gtk.CssProvider()
        p.load_from_data(b"""
        window { background-color: #131922; color: #e2e8f0; font-family: "Inter", sans-serif; }
        .up-card { background: rgba(240,244,248,0.04); border: 1px solid rgba(240,244,248,0.09); border-radius: 13px; padding: 14px; }
        .up-patch { background: rgba(115,169,198,0.12); border: 1px solid rgba(115,169,198,0.42); border-radius: 13px; padding: 14px; }
        .up-title { font-size: 14px; font-weight: 600; color: #f1f5f9; }
        .up-sub { font-size: 12px; color: rgba(220,227,238,0.72); }
        .up-primary { background: #73a9c6; color: #0e131a; font-weight: 600; border-radius: 9px; padding: 7px 14px; border: none; box-shadow: none; }
        .up-secondary { background: rgba(240,244,248,0.08); color: #e2e8f0; border: 1px solid rgba(240,244,248,0.10); border-radius: 9px; padding: 7px 14px; box-shadow: none; }
        .up-danger { background: #ef4444; color: #ffffff; font-weight: 600; border-radius: 9px; padding: 7px 14px; border: none; box-shadow: none; }
        .up-log-wrap { border: 1px solid rgba(240,244,248,0.08); border-radius: 10px; }
        .up-log, .up-log text { background-color: #0d1219; color: #cbd5e1; font-family: "JetBrains Mono", monospace; font-size: 11.5px; padding: 8px; }
        """)
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def append_log(self, txt):
        self.log_buf.insert(self.log_buf.get_end_iter(), txt)
        m = self.log_buf.create_mark(None, self.log_buf.get_end_iter(), False)
        self.log_view.scroll_to_mark(m, 0.0, True, 0.0, 1.0); return False

    def set_busy(self, busy, msg=None):
        self.running = busy
        for b in (self.check_btn, self.install_btn, self.apt_btn): b.set_sensitive(not busy)
        if msg: self.status_sub.set_text(msg)
        if busy: self.progress.show(); GLib.timeout_add(90, self.pulse)
        else: self.progress.hide()
        return False

    def pulse(self):
        if not self.running: return False
        self.progress.pulse(); return True

    def on_check(self, btn):
        self.patch_card.hide(); self.set_busy(True, "Checking official update channel..."); self.log_buf.set_text("")
        def worker():
            url = f"https://api.github.com/repos/{REPO}/contents/ota/manifest.json"
            try:
                data = json.loads(urllib.request.urlopen(urllib.request.Request(url, headers=API_HEADERS), timeout=15).read().decode("utf-8"))
                self.manifest = data; cur = read_ver(); latest = str(data.get("version", cur)).strip()
                GLib.idle_add(self.show_result, cur, latest, data)
            except Exception as e:
                GLib.idle_add(self.append_log, f"Check failed: {e}\n")
                GLib.idle_add(self.set_busy, False, "Could not reach update server. Check Wi-Fi.")
        threading.Thread(target=worker, daemon=True).start()

    def show_result(self, cur, latest, data):
        self.set_busy(False); self.status_title.set_text(f"Refraction OS  v{cur}")
        if parse_ver(latest) > parse_ver(cur):
            notes = data.get("changelog", "System updates.")
            if isinstance(notes, list): notes = "\n".join(f"• {x}" for x in notes)
            if data.get("requires_reboot"): notes += "\n\nRestart required after installation."
            self.patch_title.set_text(f"{data.get('title', f'Update v{latest}')}  (v{latest})")
            self.patch_notes.set_text(notes); self.patch_card.show_all()
            self.status_sub.set_text(f"Update v{latest} is ready to install.")
        else:
            self.status_sub.set_text(f"You're up to date (v{cur}).")
            self.append_log(f"Installed: v{cur} | Latest: v{latest}\n")
        return False

    def stream(self, cmd, done_cb):
        def worker():
            rc = 1
            try:
                proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
                for line in proc.stdout: GLib.idle_add(self.append_log, line)
                rc = proc.wait()
            except Exception as e: GLib.idle_add(self.append_log, f"\nError: {e}\n")
            GLib.idle_add(done_cb, rc)
        threading.Thread(target=worker, daemon=True).start()

    def on_install_ota(self, btn):
        if not self.manifest: return
        latest = str(self.manifest.get("version", read_ver())).strip()
        needs_reboot = bool(self.manifest.get("requires_reboot", False))
        self.set_busy(True, f"Downloading & installing v{latest}..."); self.log_buf.set_text("")
        def worker():
            url = f"https://api.github.com/repos/{REPO}/contents/ota/update.sh"
            try:
                data = urllib.request.urlopen(urllib.request.Request(url, headers=API_HEADERS), timeout=20).read()
                tf = tempfile.NamedTemporaryFile(delete=False, suffix=".sh"); tf.write(data); tf.close(); tmp = tf.name
            except Exception as e:
                GLib.idle_add(self.append_log, f"Download failed: {e}\n"); GLib.idle_add(self.set_busy, False, "Download failed."); return
            user = pwd.getpwuid(os.getuid()).pw_name; home = os.path.expanduser("~")
            def done(rc):
                try: os.remove(tmp)
                except Exception: pass
                self.set_busy(False)
                if rc == 0:
                    self.status_title.set_text(f"Refraction OS  v{read_ver()}"); self.patch_card.hide()
                    self.status_sub.set_text(f"Installed v{latest}." + (" Restart to finish." if needs_reboot else ""))
                    if needs_reboot: self.reboot_btn.show()
                else:
                    self.status_sub.set_text(f"Update v{latest} failed (exit {rc}).")
            self.stream(["sudo", "/usr/local/bin/refraction-apply-ota", "--ota", tmp, latest, user, home], done)
        threading.Thread(target=worker, daemon=True).start()

    def on_apt_upgrade(self, btn):
        self.set_busy(True, "Updating Debian system packages, drivers & browsers..."); self.log_buf.set_text("")
        def done(rc):
            self.set_busy(False)
            self.status_sub.set_text("System packages & browsers are up to date." if rc == 0 else f"Upgrade finished with errors (exit {rc}).")
            if rc == 0: self.reboot_btn.show()
        self.stream(["sudo", "/usr/local/bin/refraction-apply-ota", "--apt"], done)

if __name__ == "__main__":
    w = RefractionUpdateCenter(); w.connect("destroy", Gtk.main_quit); Gtk.main()
EOF

cat << 'EOF' > /usr/local/bin/refraction-update
#!/bin/bash
exec /usr/local/lib/refraction/refraction-update.py "$@"
EOF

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
  /usr/local/bin/refraction-wifi /usr/local/bin/refraction-studio /usr/local/bin/refraction-update \
  /usr/local/lib/refraction/refraction-wifi.py /usr/local/lib/refraction/refraction-studio.py \
  /usr/local/lib/refraction/refraction-update.py

# 6. Cursor, GTK Traffic Lights, .bash_profile & Wayfire Config (Skel + Live User on OTA)
echo "==> [5/6] Syncing desktop configs, Bibata cursor & Wayfire..."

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
  local GTK_THEME="Adwaita-dark" DARK_FLAG=1 TB_BG="#151b24" TB_INACT="#10151d" TB_FG="#e2e8f0" TB_BORDER="rgba(240, 244, 248, 0.10)" WF_ACT="0.082 0.106 0.141 1.0" WF_INACT="0.063 0.082 0.114 1.0"
  if [ "$THEME_MODE" = "light" ]; then
    GTK_THEME="Adwaita"; DARK_FLAG=0; TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"; WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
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
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; min-height: 34px; padding: 0 10px; font-family: "Inter", sans-serif; font-weight: 500; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 13px; min-height: 13px; padding: 0; margin: 0 3px; border-radius: 999px; border: 1px solid rgba(0, 0, 0, 0.22); box-shadow: none; background-image: none; color: transparent; -gtk-icon-shadow: none; transition: all 100ms ease; }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.22); border-color: transparent; color: transparent; }
headerbar:hover button.titlebutton, .titlebar:hover button.titlebutton { color: rgba(0, 0, 0, 0.65); }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0, 0, 0, 0.85); opacity: 0.94; }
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
kawase_iterations = 2
kawase_offset = 2.0

[animate]
open_animation = zoom
close_animation = fade
duration = 150
startup_duration = 150
enabled_for = (type is "toplevel" | (type is "x-or" & focussable is true))

[place]
mode = center

[switcher]
next_view = <alt> KEY_TAB
prev_view = <alt> <shift> KEY_TAB
duration = 120
initial_animation = 100
view_thumbnail_scale = 1.0

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 20
font = Inter Medium 9
button_order = minimize maximize close
ignore_views = (app_id contains "edge") | (app_id contains "Edge") | (app_id contains "msedge") | (app_id contains "brave") | (app_id contains "Brave") | (app_id contains "gemini") | (app_id contains "Gemini") | (app_id contains "chromium") | (app_id contains "foot")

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

if [ "$MODE_FLAG" = "ota" ] && [ -n "$USER_NAME" ] && [ -d "$USER_HOME" ]; then
  rm -rf "$USER_CFG/waybar" "$USER_CFG/swaync" 2>/dev/null || true
  write_desktop_profile "$USER_HOME" "1"
  chown -R "$USER_NAME:$USER_NAME" "$USER_CFG" "$USER_HOME/.bash_profile" 2>/dev/null || true
  usermod -aG video "$USER_NAME" 2>/dev/null || true
fi

gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Dark 2>/dev/null || true
echo "${PKG_VER}" > /etc/refraction/version
echo "==> [6/6] Refraction OS v${PKG_VER} unified state applied cleanly."
