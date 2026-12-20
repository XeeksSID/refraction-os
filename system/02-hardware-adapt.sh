#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Layer 2: Hardware-Adaptive Kernel, Storage, NTFS, Memory, Audio & Services
# Auto-detects HDD (ROTA=1) vs SSD (ROTA=0) and RAM size at runtime.
# Strictly NEVER touches GRUB, Plymouth, or initramfs.
# ==============================================================================
MODE_FLAG="${MODE_FLAG:-iso}"

echo "==> [Layer 2/3] Running hardware-adaptive kernel, storage, NTFS & service tuning..."

mkdir -p \
  /etc/polkit-1/rules.d /etc/sudoers.d /etc/systemd/journald.conf.d \
  /etc/systemd/coredump.conf.d /etc/systemd/user.conf.d /etc/sysctl.d \
  /etc/udev/rules.d /etc/modprobe.d /etc/pipewire/pipewire.conf.d \
  /etc/fonts /etc/tlp.d /etc/tmpfiles.d /etc/refraction

# 1. Blacklist strict kernel ntfs3 so udisks2/Thunar always mount Windows NTFS cleanly via ntfs-3g
cat << 'EOF' > /etc/modprobe.d/99-refraction-ntfs.conf
blacklist ntfs3
EOF

# 2. Wallpaper path compatibility symlink
mkdir -p /usr/share/refraction /usr/share/backgrounds/refraction
if [ ! -e /usr/share/refraction/wallpapers ]; then
  ln -s /usr/share/backgrounds/refraction /usr/share/refraction/wallpapers
fi

# 3. Polkit & Scoped Passwordless Sudoers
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

# 4. RAM-Adaptive LZ4 ZRAM + /dev/shm Browser Cache Sizing
MEM_MB=$(awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' /proc/meminfo 2>/dev/null || echo 8192)
if [ "$MEM_MB" -ge 8500 ]; then
  cat << 'EOF' > /etc/refraction/mem-profile.env
BRAVE_CACHE=201326592
EDGE_CACHE=201326592
GEMINI_CACHE=100663296
EOF
else
  cat << 'EOF' > /etc/refraction/mem-profile.env
BRAVE_CACHE=134217728
EDGE_CACHE=134217728
GEMINI_CACHE=83886080
EOF
fi

cat << 'EOF' > /etc/systemd/zram-generator.conf
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = lz4
swap-priority = 100
EOF

# 5. Low-Latency Desktop Memory, Zero-Compaction-Stutter, MGLRU & BBR Wi-Fi Sysctl
cat << 'EOF' > /etc/sysctl.d/99-refraction-perf.conf
vm.swappiness = 100
vm.page-cluster = 0
vm.vfs_cache_pressure = 50
vm.compaction_proactiveness = 0
vm.min_free_kbytes = 65536
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.dirty_background_bytes = 16777216
vm.dirty_bytes = 48234496
vm.dirty_writeback_centisecs = 1500
vm.dirty_expire_centisecs = 3000
kernel.sched_autogroup_enabled = 1
kernel.printk = 0 0 0 0
net.core.default_qdisc = fq_codel
net.ipv4.tcp_congestion_control = bbr
EOF

# Disable core dumps to disk (prevents 10+ second HDD freezes if a browser tab crashes)
cat << 'EOF' > /etc/systemd/coredump.conf.d/99-refraction.conf
[Coredump]
Storage=none
ProcessSizeMax=0
EOF

# Enable Multi-Gen LRU (MGLRU) on Linux 6.x for smarter foreground tab/PDF memory retention
cat << 'EOF' > /etc/tmpfiles.d/refraction-mglru.conf
w /sys/kernel/mm/lru_gen/enabled - - - - y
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

# 6. Storage-Adaptive Tuning (HDD BFQ + nr_requests=64 vs SSD Native Scheduler)
cat << 'EOF' > /etc/udev/rules.d/60-refraction-hdd-scheduler.rules
ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq", ATTR{queue/nr_requests}="64", ATTR{queue/read_ahead_kb}="1024"
EOF

cat << 'EOF' > /etc/udev/rules.d/90-refraction-backlight.rules
ACTION=="add", SUBSYSTEM=="backlight", RUN+="/bin/chgrp video /sys/class/backlight/%k/brightness", RUN+="/bin/chmod g+w /sys/class/backlight/%k/brightness"
EOF

HAS_HDD=0
for rot in /sys/block/sd*/queue/rotational; do
  [ -f "$rot" ] && [ "$(cat "$rot" 2>/dev/null || echo 0)" = "1" ] && HAS_HDD=1
done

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

cat << 'EOF' > /etc/tmpfiles.d/refraction-cpu.conf
w /sys/devices/system/cpu/cpufreq/schedutil/rate_limit_us - - - - 1000
EOF

# 7. Anti-Crackle PipeWire Audio & Crisp ClearType-Grade Subpixel Fontconfig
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

# 8. Enable AppArmor Binary Policy Cache
if [ -f /etc/apparmor/parser.conf ]; then
  sed -i 's/^#[[:space:]]*write-cache/write-cache/' /etc/apparmor/parser.conf
  grep -q '^write-cache' /etc/apparmor/parser.conf || echo 'write-cache' >> /etc/apparmor/parser.conf
  grep -q '^Optimize=compress-fast' /etc/apparmor/parser.conf || echo 'Optimize=compress-fast' >> /etc/apparmor/parser.conf
fi

# 9. Mask Boot-Stalling & Disk-Thrashing Background Services
for unit in \
  blueman-mechanism.service \
  e2scrub_reap.service \
  e2scrub_all.timer \
  NetworkManager-wait-online.service \
  ModemManager.service; do
  systemctl mask "$unit" 2>/dev/null || true
done

for t in man-db.timer apt-daily-upgrade.timer apt-daily.timer; do
  systemctl disable "$t" 2>/dev/null || true
done

# 10. Live-Machine Hardware Sync (Root ext4 noatime,commit=60 + MGLRU + BBR + Live Queue Apply)
if [ "$MODE_FLAG" = "ota" ]; then
  modprobe -r ntfs3 2>/dev/null || true
  modprobe tcp_bbr 2>/dev/null || true
  [ -w /sys/kernel/mm/lru_gen/enabled ] && echo y > /sys/kernel/mm/lru_gen/enabled 2>/dev/null || true

  if [ -f /etc/fstab ]; then
    TMP_FSTAB=$(mktemp /tmp/refraction-fstab.XXXXXX)
    awk '
      BEGIN { OFS="\t" }
      /^[[:space:]]*#/ || NF < 6 { print; next }
      $2 == "/" && $3 == "ext4" {
        n = split($4, a, ",")
        out = ""
        has_noatime = 0
        for (i = 1; i <= n; i++) {
          if (a[i] == "relatime" || a[i] ~ /^commit=/) continue
          if (a[i] == "noatime") has_noatime = 1
          out = (out == "" ? a[i] : out "," a[i])
        }
        if (!has_noatime) out = (out == "" ? "noatime" : out ",noatime")
        out = out ",commit=60"
        $4 = out
      }
      { print }
    ' /etc/fstab > "$TMP_FSTAB"
    if [ -s "$TMP_FSTAB" ] && grep -qE '[[:space:]]/[[:space:]]+ext4[[:space:]]' "$TMP_FSTAB"; then
      if ! cmp -s /etc/fstab "$TMP_FSTAB"; then
        cp "$TMP_FSTAB" /etc/fstab
        mount -o remount,noatime,commit=60 / 2>/dev/null || true
      fi
    fi
    rm -f "$TMP_FSTAB"
  fi

  if [ "$HAS_HDD" = "1" ]; then
    for dev in /sys/block/sd*; do
      if [ -f "$dev/queue/rotational" ] && [ "$(cat "$dev/queue/rotational" 2>/dev/null)" = "1" ]; then
        echo bfq > "$dev/queue/scheduler" 2>/dev/null || true
        echo 64 > "$dev/queue/nr_requests" 2>/dev/null || true
        echo 1024 > "$dev/queue/read_ahead_kb" 2>/dev/null || true
      fi
    done
  else
    systemctl enable fstrim.timer 2>/dev/null || true
  fi

  sysctl -q -p /etc/sysctl.d/99-refraction-perf.conf 2>/dev/null || true
  systemctl restart systemd-journald.service 2>/dev/null || true
  systemctl restart tlp.service 2>/dev/null || true
fi

echo "==> [Layer 2/3] Complete (RAM=${MEM_MB}MB, HDD=${HAS_HDD})."
