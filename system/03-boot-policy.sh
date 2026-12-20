#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Layer 3: Guarded Boot Layer (Silent GRUB 10_linux Without Console Blank,
#          LZ4 Compact Initramfs, Zero-Text tty1 Auto-Login & BOOT_LOCKED=true)
# ==============================================================================
MODE_FLAG="${MODE_FLAG:-iso}"
UNLOCK_BOOT="${UNLOCK_BOOT:-false}"
BOOT_LOCKED="${BOOT_LOCKED:-false}"
CHANNEL="${CHANNEL:-stable}"
MACHINE_CONF="${MACHINE_CONF:-/etc/refraction/machine.conf}"
USER_NAME="${USER_NAME:-}"

echo "==> [Layer 3/3] Evaluating boot policy (mode=${MODE_FLAG}, boot_locked=${BOOT_LOCKED}, unlock=${UNLOCK_BOOT})..."

mkdir -p /etc/default/grub.d /etc/plymouth /etc/initramfs-tools/conf.d /usr/local/sbin

# Always install the post-install silent tty1 auto-login helper (never touches Live ISO chroot)
cat << 'EOF' > /usr/local/sbin/refraction-enable-autologin
#!/bin/bash
set -euo pipefail
TARGET_USER="${1:-}"
[ -n "$TARGET_USER" ] || exit 0
id "$TARGET_USER" >/dev/null 2>&1 || exit 0
TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)

mkdir -p /etc/systemd/system/getty@tty1.service.d
cat << AUTOLOGIN_EOF > /etc/systemd/system/getty@tty1.service.d/autologin.conf
[Service]
ExecStart=
ExecStart=-/sbin/agetty --skip-login --noclear --noissue --nonewline --login-options "-f ${TARGET_USER}" %I \$TERM
AUTOLOGIN_EOF

: > /etc/motd 2>/dev/null || true
if [ -n "$TARGET_HOME" ] && [ -d "$TARGET_HOME" ]; then
  touch "$TARGET_HOME/.hushlogin"
  chown "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.hushlogin" 2>/dev/null || true
fi
EOF
chmod 755 /usr/local/sbin/refraction-enable-autologin

# ISO chroot mode: stage BGRT ShowDelay=0 Plymouth cleanly (firstboot optimizes installed drive)
if [ "$MODE_FLAG" = "iso" ]; then
  PLY_THEME="refraction"
  [ -d /usr/share/plymouth/themes/bgrt ] && PLY_THEME="bgrt"
  cat << EOF > /etc/plymouth/plymouthd.conf
[Daemon]
Theme=${PLY_THEME}
ShowDelay=0
DeviceTimeout=4
EOF
  plymouth-set-default-theme -R "$PLY_THEME" 2>/dev/null || plymouth-set-default-theme "$PLY_THEME" 2>/dev/null || true
  echo "==> [Layer 3/3] ISO boot defaults staged (theme=${PLY_THEME}; firstboot will optimize & lock installed drive)."
  exit 0
fi

# Installed laptop (OTA): keep zero-text userspace tty1 auto-login healthy
if [ -n "$USER_NAME" ] && [ ! -d /run/live/medium ]; then
  /usr/local/sbin/refraction-enable-autologin "$USER_NAME"
  systemctl daemon-reload 2>/dev/null || true
fi

# Respect local machine boot shield unless explicitly unlocked
if [ "$BOOT_LOCKED" = "true" ] && [ "$UNLOCK_BOOT" != "true" ]; then
  echo "==> [Layer 3/3] BOOT_LOCKED=true — skipping GRUB, Plymouth & initramfs (clean boot protected)."
  exit 0
fi

echo "    Applying silent GRUB (quiet_boot=1, vt_handoff=0), UEFI framebuffer keep & compact LZ4 initramfs..."

# 1. Never pack early amdgpu into initramfs (prevents blank screen flash & bloated initrd)
if [ -f /etc/initramfs-tools/modules ]; then
  sed -i '/^[[:space:]]*amdgpu[[:space:]]*$/d' /etc/initramfs-tools/modules
fi

# 2. Silence "Loading Linux / Loading initial ramdisk" without triggering vt.handoff=7
if [ -f /etc/grub.d/10_linux ]; then
  sed -i -e 's/^quiet_boot="0"/quiet_boot="1"/' -e 's/^vt_handoff="1"/vt_handoff="0"/' /etc/grub.d/10_linux
fi

# 3. Hidden GRUB preserving UEFI native framebuffer (no console blank, no blue desktop-base flash)
cat << 'EOF' > /etc/default/grub.d/99-refraction-boot.cfg
GRUB_DEFAULT=0
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_BACKGROUND=""
GRUB_GFXPAYLOAD_LINUX=keep
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=0 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
EOF

# 4. Seamless ShowDelay=0 Plymouth
PLY_THEME="refraction"
if [ -d /usr/share/plymouth/themes/refraction-clean ]; then
  PLY_THEME="refraction-clean"
elif [ -d /usr/share/plymouth/themes/bgrt ]; then
  PLY_THEME="bgrt"
elif [ -d /usr/share/plymouth/themes/spinner ]; then
  PLY_THEME="spinner"
fi

cat << EOF > /etc/plymouth/plymouthd.conf
[Daemon]
Theme=${PLY_THEME}
ShowDelay=0
DeviceTimeout=4
EOF
plymouth-set-default-theme "$PLY_THEME" 2>/dev/null || true

# 5. Compact hardware-only initramfs (MODULES=dep + LZ4)
if ! command -v lz4 >/dev/null 2>&1; then
  apt-get update -qq || true
  apt-get install -y --no-install-recommends lz4 2>/dev/null || true
fi
COMP_ALGO="zstd"
command -v lz4 >/dev/null 2>&1 && COMP_ALGO="lz4"

rm -f /etc/initramfs-tools/conf.d/refraction-fastboot.conf
cat << EOF > /etc/initramfs-tools/conf.d/99-refraction-fastboot.conf
MODULES=dep
COMPRESS=${COMP_ALGO}
EOF

update-grub
if ! update-initramfs -u; then
  echo "    Fallback: rebuilding initramfs with MODULES=most..."
  rm -f /etc/initramfs-tools/conf.d/99-refraction-fastboot.conf
  update-initramfs -u
fi

# 6. Auto-lock boot layer so future desktop OTAs can never touch GRUB/Plymouth/initramfs
mkdir -p /etc/refraction
printf 'CHANNEL=%s\nBOOT_LOCKED=true\n' "$CHANNEL" > "$MACHINE_CONF"
echo "==> [Layer 3/3] Boot optimized (${COMP_ALGO}, MODULES=dep, quiet_boot=1, theme=${PLY_THEME}) & locked (BOOT_LOCKED=true)."
