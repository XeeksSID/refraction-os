#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Refraction OS Master Orchestrator (Single Source of Truth: ISO + OTA)
# ==============================================================================
export OS_VER="2.9.6.1"
export SHELL_DEB_VER="2.9.6"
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

# Resolve primary non-root user on installed systems
USER_NAME="${REFRACTION_USER:-}"
if [ -z "$USER_NAME" ] && [ "$MODE_FLAG" = "ota" ]; then
  USER_NAME=$(awk -F: '$3 >= 1000 && $3 < 65000 && $6 ~ /^\/home\// { print $1; exit }' /etc/passwd || true)
fi
USER_HOME="${REFRACTION_HOME:-}"
if [ -z "$USER_HOME" ] && [ -n "$USER_NAME" ]; then
  USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6 || true)
fi
export USER_NAME USER_HOME

# Load local machine policy if present (never overwritten by OTA)
mkdir -p /etc/refraction /var/backups/refraction /usr/local/sbin
MACHINE_CONF="/etc/refraction/machine.conf"
if [ ! -f "$MACHINE_CONF" ] && [ "$MODE_FLAG" = "ota" ]; then
  cat << 'EOF' > "$MACHINE_CONF"
CHANNEL=stable
BOOT_LOCKED=false
EOF
fi
CHANNEL="stable"
BOOT_LOCKED="false"
if [ -f "$MACHINE_CONF" ]; then
  # shellcheck disable=SC1090
  source "$MACHINE_CONF"
fi
export CHANNEL BOOT_LOCKED MACHINE_CONF

echo "=== [Refraction OS v${OS_VER}] Unified Apply (mode=${MODE_FLAG}, channel=${CHANNEL}, boot_locked=${BOOT_LOCKED}) ==="

# Atomic config backup + instant rollback helper before modifying a live laptop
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
    /etc/default/grub.d/99-refraction-boot.cfg \
    /etc/sysctl.d/99-refraction-perf.conf \
    /etc/tlp.d/99-refraction-snappy.conf \
    /etc/udev/rules.d/60-refraction-hdd-scheduler.rules \
    /etc/refraction/version \
    /usr/local/bin; do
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

# Execute the 3 isolated layers in order
bash "$SCRIPT_DIR/01-core-os.sh"
bash "$SCRIPT_DIR/02-hardware-adapt.sh"
bash "$SCRIPT_DIR/03-boot-policy.sh"

echo "${OS_VER}" > /etc/refraction/version
echo "=== [Refraction OS v${OS_VER}] All 3 layers applied cleanly ==="
