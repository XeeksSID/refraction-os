#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS 3.0.1 Master Orchestrator (Single Source of Truth: ISO + OTA)
# ==============================================================================
export OS_VER="3.0.1"
export SHELL_DEB_VER="3.0.1"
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
# System-Wide Zero-Ribbon macOS Traffic Lights, Cursor Lock & Tactile Motion
# ==============================================================================
echo "==> Locking ${CURSOR_PX}px cursor, system-wide macOS traffic lights, gestures & browser priority..."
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

if [ -f /usr/local/bin/refraction-apply-theme ]; then
  sed -i \
    -e "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" \
    -e "s/cursor-size [0-9]\+/cursor-size ${CURSOR_PX}/" \
    /usr/local/bin/refraction-apply-theme
fi

if [ -f /usr/local/bin/refraction-session-start ]; then
  sed -i \
    -e "s|^export XCURSOR_THEME=.*|export XCURSOR_THEME=Bibata-Modern-Classic|" \
    -e "s|^export XCURSOR_SIZE=.*|export XCURSOR_SIZE=${CURSOR_PX}|" \
    /usr/local/bin/refraction-session-start
  if ! grep -q 'gsettings set org.gnome.desktop.interface cursor-size' /usr/local/bin/refraction-session-start; then
    sed -i "/^export XCURSOR_SIZE=/a gsettings set org.gnome.desktop.interface cursor-theme 'Bibata-Modern-Classic' 2>/dev/null || true; gsettings set org.gnome.desktop.interface cursor-size ${CURSOR_PX} 2>/dev/null || true" \
      /usr/local/bin/refraction-session-start
  else
    sed -i "s/cursor-size [0-9]\+/cursor-size ${CURSOR_PX}/g" /usr/local/bin/refraction-session-start
  fi
fi

# Patch browser & PDF wrappers: 16px cursor, browser Nice=+5/ionice isolation, & WaylandWindowDecorations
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
      if (isb == "1" && $0 ~ /--enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization/ && $0 !~ /WaylandWindowDecorations/ && FILENAME !~ /refraction-edge/) {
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
patch_browser_wrapper /usr/local/bin/refraction-gemini 1
patch_browser_wrapper /usr/local/bin/refraction-pdf 0

for gtkver in gtk-3.0 gtk-4.0; do
  [ -f "/etc/$gtkver/settings.ini" ] && sed -i "s/^gtk-cursor-theme-size=.*/gtk-cursor-theme-size=${CURSOR_PX}/" "/etc/$gtkver/settings.ini"
done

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
    min-height: 32px;
    padding: 0 10px;
    font-family: "Inter", sans-serif;
    font-weight: 500;
}
headerbar:backdrop, .titlebar:backdrop {
    background-color: ${TB_INACT};
    color: alpha(${TB_FG}, 0.60);
}
headerbar button.titlebutton, .titlebar button.titlebutton {
    min-width: 13px;
    min-height: 13px;
    padding: 0;
    margin: 0 3.5px;
    border-radius: 999px;
    border: 1px solid rgba(0, 0, 0, 0.24);
    box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.22);
    background-image: none;
    color: transparent;
    -gtk-icon-shadow: none;
    transition: all 120ms cubic-bezier(0.32, 0.72, 0, 1);
}
headerbar button.titlebutton image, .titlebar button.titlebutton image {
    opacity: 0;
    transition: opacity 110ms ease;
}
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize {
    background-color: #febc2e;
    border-color: rgba(180, 120, 0, 0.38);
}
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize {
    background-color: #28c840;
    border-color: rgba(16, 130, 32, 0.38);
}
headerbar button.titlebutton.close, .titlebar button.titlebutton.close {
    background-color: #ff5f57;
    border-color: rgba(190, 42, 34, 0.38);
}
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton {
    background-color: alpha(${TB_FG}, 0.20);
    border-color: alpha(${TB_FG}, 0.10);
    box-shadow: none;
    color: transparent;
}
headerbar:hover button.titlebutton, .titlebar:hover button.titlebutton,
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover {
    color: rgba(0, 0, 0, 0.72);
}
headerbar:hover button.titlebutton image, .titlebar:hover button.titlebutton image,
headerbar button.titlebutton:hover image, .titlebar button.titlebutton:hover image {
    opacity: 0.78;
}
headerbar button.titlebutton:active, .titlebar button.titlebutton:active {
    opacity: 0.78;
}
CSSEOF
  done
}

# Sync Chromium GTK theme (system_theme=1 -> macOS traffic lights) + custom_chrome_frame=true (zero ribbon)
sync_browser_and_pdf_chrome() {
  local H="$1"
  command -v jq >/dev/null 2>&1 || return 0

  # Ensure Gemini PWA profile exists with GTK traffic lights + zero extra ribbon
  local GEM_PREF="$H/.local/share/refraction-gemini/Default/Preferences"
  mkdir -p "$(dirname "$GEM_PREF")"
  if [ ! -f "$GEM_PREF" ]; then
    printf '{"browser":{"custom_chrome_frame":true},"extensions":{"theme":{"system_theme":1}}}\n' > "$GEM_PREF"
  fi

  local pref
  for pref in \
    "$H/.config/BraveSoftware/Brave-Browser/Default/Preferences" \
    "$H"/.config/BraveSoftware/Brave-Browser/Profile*/Preferences \
    "$H/.config/microsoft-edge/Default/Preferences" \
    "$H"/.config/microsoft-edge/Profile*/Preferences \
    "$GEM_PREF"; do
    [ -f "$pref" ] || continue
    local PTMP
    PTMP=$(mktemp "${pref}.XXXXXX")
    if jq -c '.browser.custom_chrome_frame = true | .extensions.theme.system_theme = 1' "$pref" > "$PTMP" 2>/dev/null && [ -s "$PTMP" ]; then
      mv -f "$PTMP" "$pref"
    else
      rm -f "$PTMP"
    fi
  done

  # Ensure SumatraPDF preserves visible caption controls on Linux
  local SUM_CFG="$H/.config/SumatraPDF/SumatraPDF-settings.txt"
  if [ -f "$SUM_CFG" ]; then
    if grep -q '^ShowCaption[[:space:]]*=' "$SUM_CFG"; then
      sed -i 's/^ShowCaption[[:space:]]*=.*/ShowCaption = true/' "$SUM_CFG"
    fi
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

  mkdir -p "$H/.icons/default"
  printf '[Icon Theme]\nInherits=Bibata-Modern-Classic\n' > "$H/.icons/default/index.theme"

  if [ -f "$H/.config/wayfire.ini" ]; then
    local WF_TMP
    WF_TMP=$(mktemp "$H/.config/wayfire.ini.XXXXXX")
    awk -v cpx="${CURSOR_PX}" '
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
      /^\[/ {
        flush_missing(sec)
        sec = $0
        print
        next
      }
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
      END { flush_missing(sec) }
    ' "$H/.config/wayfire.ini" > "$WF_TMP"
    mv -f "$WF_TMP" "$H/.config/wayfire.ini"
  fi
  printf 'Xcursor.theme: Bibata-Modern-Classic\nXcursor.size: %s\n' "${CURSOR_PX}" > "$H/.Xresources"
}

sync_home_cursor_and_motion "/etc/skel"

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
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
