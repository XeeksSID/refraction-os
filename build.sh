#!/bin/bash
set -euo pipefail

ISO_VER="3.0.0"

echo "=== Cleaning previous build state & stale lb config ==="
lb clean --purge || true
rm -f config/binary config/bootstrap config/chroot config/common config/source
mkdir -p dist config/includes.chroot/usr/local/lib/refraction/system

echo "=== Injecting Modular Single Source of Truth (system/*) ==="
cp system/apply-refraction.sh \
   system/01-core-os.sh \
   system/02-hardware-adapt.sh \
   system/03-boot-policy.sh \
   system/window-buttons.conf \
   config/includes.chroot/usr/local/lib/refraction/system/
chmod 755 config/includes.chroot/usr/local/lib/refraction/system/*.sh
chmod 644 config/includes.chroot/usr/local/lib/refraction/system/window-buttons.conf

echo "=== Configuring Refraction OS v${ISO_VER} (Debian 13 Trixie) ==="
lb config \
  --distribution trixie \
  --architecture amd64 \
  --archive-areas "main contrib non-free non-free-firmware" \
  --binary-images iso-hybrid \
  --bootloaders "grub-efi grub-pc" \
  --debian-installer none \
  --iso-application "Refraction OS ${ISO_VER}" \
  --iso-publisher "Refraction OS Project" \
  --iso-volume "REFRACTION_OS_3" \
  --bootappend-live "boot=live components quiet splash loglevel=0 locales=en_IN.UTF-8 timezone=Asia/Kolkata keyboard-layouts=us hostname=refraction-os username=refraction"

echo "=== Building ISO ==="
lb build

echo "=== Post-Build Bootloader Verification Gate ==="
if ! grep -rnq "username=refraction" binary/boot/grub/ 2>/dev/null; then
  echo "BOOT GATE FAILED: 'username=refraction' not found in binary/boot/grub/!"
  ls -la binary/boot/grub/ || true
  exit 1
fi
echo "BOOT GATE PASSED: GRUB live entry verified with username=refraction."

echo "=== Packaging v${ISO_VER} artifacts ==="
ISO_FILE=$(ls -1 *.iso | head -n 1)
mv "$ISO_FILE" "dist/refraction-os-v${ISO_VER}-amd64.iso"
(cd dist && sha256sum "refraction-os-v${ISO_VER}-amd64.iso" > SHA256SUMS)
ls -lh dist/
