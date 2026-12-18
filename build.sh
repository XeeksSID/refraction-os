#!/bin/bash
set -euo pipefail

echo "=== Cleaning previous build state ==="
lb clean --purge || true
mkdir -p dist

echo "=== Configuring Refraction OS (Debian 13 Trixie) ==="
lb config \
  --distribution trixie \
  --architecture amd64 \
  --archive-areas "main contrib non-free non-free-firmware" \
  --binary-images iso-hybrid \
  --bootloaders "grub-efi grub-pc" \
  --debian-installer none \
  --iso-application "Refraction OS" \
  --iso-publisher "Refraction Study OS Project" \
  --iso-volume "REFRACTION_OS" \
  --bootappend-live "boot=live components quiet splash loglevel=0 locales=en_IN.UTF-8 timezone=Asia/Kolkata username=refraction hostname=refraction-os"

echo "=== Building ISO ==="
lb build

echo "=== Packaging artifacts ==="
ISO_FILE=$(ls -1 *.iso | head -n 1)
mv "$ISO_FILE" dist/refraction-os-amd64.iso
(cd dist && sha256sum refraction-os-amd64.iso > SHA256SUMS)
ls -lh dist/
