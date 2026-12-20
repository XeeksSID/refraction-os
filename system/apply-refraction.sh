#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS Master Orchestrator (Single Source of Truth: ISO + OTA)
# ==============================================================================
export OS_VER="2.9.6.10"
export SHELL_DEB_VER="2.9.6.10"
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

cat << 'EOF' > /usr/local/sbin/refraction-rollback
#!/bin/bash
set -euo pipefail
SNAP="/var/backups/refraction/last-good.tar.gz"
if [ ! -f "$SNAP" ]; then
  echo "No rollback snapshot found at $SNAP"
  exit 1
fi
echo "==> Restoring last known-good Refraction OS config snapshot..."
tar -xzf "$SNAP" -C /
systemctl daemon-reload 2>/dev/null || true
echo "==> Rollback complete. Reboot to apply restored configs."
EOF
chmod 755 /usr/local/sbin/refraction-rollback

if [ "$MODE_FLAG" = "ota" ]; then
  BACKUP_ITEMS=()
  for p in \
    /etc/skel/.config \
    /etc/systemd/user \
    /etc/refraction/version \
    /usr/local/bin \
    /usr/local/lib/refraction/refraction-studio.py; do
    [ -e "$p" ] && BACKUP_ITEMS+=("${p#/}")
  done
  if [ -n "$USER_HOME" ] && [ -d "$USER_HOME/.config" ]; then
    for up in wayfire.ini gtk-3.0 gtk-4.0; do
      [ -e "$USER_HOME/.config/$up" ] && BACKUP_ITEMS+=("${USER_HOME#/}/.config/$up")
    done
    [ -f "$USER_HOME/.bash_profile" ] && BACKUP_ITEMS+=("${USER_HOME#/}/.bash_profile")
  fi
  if [ "${#BACKUP_ITEMS[@]}" -gt 0 ]; then
    tar -czf /var/backups/refraction/last-good.tar.gz -C / "${BACKUP_ITEMS[@]}" 2>/dev/null || true
    echo "==> Saved rollback snapshot to /var/backups/refraction/last-good.tar.gz"
  fi
fi

bash "$SCRIPT_DIR/01-core-os.sh"

# Pure-Bash Uniform Crisp 16px Bibata Cursor Sync (Wayfire + GTK3/4 + GSettings + Qt6 + XWayland)
echo "==> Syncing uniform ${CURSOR_PX}px macOS-proportioned cursor across all toolkits..."
command -v xrdb >/dev/null 2>&1 || apt-get install -y --no-install-recommends x11-xserver-utils 2>/dev/null || true

if [ -f /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override ]; then
  sed -i "s/^cursor-size=.*/cursor-size=${CURSOR_PX}/" /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
  glib-compile-schemas /usr/share/glib-2.0/schemas/ || true
fi

if [ -f /usr/local/bin/refraction-apply-theme ]; then
  sed -i \
    -e "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" \
    -e "s/cursor-size [0-9]\+/cursor-size ${CURSOR_PX}/" \
    /usr/local/bin/refraction-apply-theme
fi

if [ -f /usr/local/bin/refraction-session-start ]; then
  sed -i "s/XCURSOR_SIZE:-[0-9]\+/XCURSOR_SIZE:-${CURSOR_PX}/g" /usr/local/bin/refraction-session-start
  if ! grep -q 'xrdb -merge' /usr/local/bin/refraction-session-start; then
    sed -i '/^export XCURSOR_SIZE=/a [ -f "$HOME/.Xresources" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge "$HOME/.Xresources" >/dev/null 2>&1 || true' \
      /usr/local/bin/refraction-session-start
  fi
fi

for gtkver in gtk-3.0 gtk-4.0; do
  [ -f "/etc/$gtkver/settings.ini" ] && sed -i "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" "/etc/$gtkver/settings.ini"
done

sync_cursor_home() {
  local H="$1"
  [ -d "$H" ] || return 0
  [ -f "$H/.bash_profile" ] && sed -i "s/export XCURSOR_SIZE=[0-9]\+/export XCURSOR_SIZE=${CURSOR_PX}/g" "$H/.bash_profile"
  for gtkver in gtk-3.0 gtk-4.0; do
    [ -f "$H/.config/$gtkver/settings.ini" ] && sed -i "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" "$H/.config/$gtkver/settings.ini"
  done
  if [ -f "$H/.config/wayfire.ini" ]; then
    local WF_TMP
    WF_TMP=$(mktemp "$H/.config/wayfire.ini.XXXXXX")
    sed "s/^cursor_size = .*/cursor_size = ${CURSOR_PX}/" "$H/.config/wayfire.ini" > "$WF_TMP"
    mv -f "$WF_TMP" "$H/.config/wayfire.ini"
  fi
  printf 'Xcursor.theme: Bibata-Modern-Classic\nXcursor.size: %s\n' "${CURSOR_PX}" > "$H/.Xresources"
}

sync_cursor_home "/etc/skel"

if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    sync_cursor_home "$uhome"
    chown "$uname:$uname" "$uhome/.Xresources" "$uhome/.bash_profile" "$uhome/.config/wayfire.ini" 2>/dev/null || true
    chown -R "$uname:$uname" "$uhome/.config/gtk-3.0" "$uhome/.config/gtk-4.0" 2>/dev/null || true

    if [ -d "/run/user/$uid" ]; then
      LIVE_XD=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|' || true)
      su - "$uname" -c "
        export XDG_RUNTIME_DIR=/run/user/$uid
        export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus
        export DISPLAY='${LIVE_XD}'
        export XCURSOR_SIZE=${CURSOR_PX}
        gsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true
        systemctl --user import-environment XCURSOR_SIZE 2>/dev/null || true
        [ -n \"\$DISPLAY\" ] && command -v xrdb >/dev/null 2>&1 && xrdb -merge \"\$HOME/.Xresources\" >/dev/null 2>&1 || true
      " >/dev/null 2>&1 || true
    fi
  done < /etc/passwd
fi

bash "$SCRIPT_DIR/02-hardware-adapt.sh"
bash "$SCRIPT_DIR/03-boot-policy.sh"

echo "${OS_VER}" > /etc/refraction/version
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
