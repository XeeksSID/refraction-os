#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v2.0.0] Architectural Consolidation, Peek Fix & HDD Protection ==="

mkdir -p "$USER_CFG/refraction" "$USER_CFG/waybar" "$USER_CFG/gtk-3.0" "$USER_CFG/gtk-4.0" \
         "$SKEL_CFG/refraction" "$SKEL_CFG/waybar" \
         /usr/local/lib/refraction /etc/systemd/user /etc/systemd/journald.conf.d \
         /etc/sysctl.d /etc/tmpfiles.d /etc/tlp.d /usr/lib/systemd/system-sleep

# ------------------------------------------------------------------------------
# 1. Layer 1: HDD Protection, LZ4 ZRAM, Volatile Journald & Safe Post-Sleep APM
# ------------------------------------------------------------------------------
echo "==> [1/6] Configuring HDD-safe memory, LZ4 ZRAM, RAM logs & sleep hooks..."

# Remove duplicate preload daemon to eliminate background HDD actuator thrashing
systemctl disable --now preload.service 2>/dev/null || true
apt-get purge -y preload 2>/dev/null || true

# Switch ZRAM from CPU-heavy zstd to sub-millisecond lz4
cat << 'EOF' > /etc/systemd/zram-generator.conf
[zram0]
zram-size = ram
compression-algorithm = lz4
swap-priority = 100
EOF

cat << 'EOF' > /etc/sysctl.d/99-refraction-perf.conf
# Balanced LZ4 ZRAM + 8 GB RAM + 5400 RPM HDD anti-freeze tuning
vm.swappiness = 100
vm.page-cluster = 0
vm.vfs_cache_pressure = 50
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.dirty_background_bytes = 16777216
vm.dirty_bytes = 48234496
EOF
sysctl -q -p /etc/sysctl.d/99-refraction-perf.conf || true

# Keep systemd journal strictly in RAM (eliminates continuous HDD log writes)
cat << 'EOF' > /etc/systemd/journald.conf.d/99-refraction-ram.conf
[Journal]
Storage=volatile
RuntimeMaxUse=32M
MaxRetentionSec=1day
EOF
systemctl restart systemd-journald.service 2>/dev/null || true

# Add noatime,commit=60 to root ext4 mount in /etc/fstab (batches metadata writes cleanly)
python3 - << 'PYEOF'
import os

fstab = "/etc/fstab"
if os.path.exists(fstab):
    with open(fstab, "r", encoding="utf-8") as f:
        lines = f.readlines()
    changed = False
    out = []
    for line in lines:
        s = line.strip()
        if s and not s.startswith("#"):
            parts = s.split()
            if len(parts) >= 6 and parts[1] == "/" and parts[2] == "ext4":
                opts = [o for o in parts[3].split(",") if o != "relatime" and not o.startswith("commit=")]
                if "noatime" not in opts:
                    opts.append("noatime")
                opts.append("commit=60")
                new_opts = ",".join(opts)
                if new_opts != parts[3]:
                    parts[3] = new_opts
                    line = "\t".join(parts) + "\n"
                    changed = True
        out.append(line)
    if changed:
        with open(fstab, "w", encoding="utf-8") as f:
            f.writelines(out)
PYEOF

# Gentle battery standby (10 min) + zero aggressive head-parking on AC
cat << 'EOF' > /etc/tlp.d/99-refraction-snappy.conf
CPU_SCALING_GOVERNOR_ON_AC=schedutil
CPU_SCALING_GOVERNOR_ON_BAT=schedutil
CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=1
RADEON_DPM_STATE_ON_AC=performance
RADEON_DPM_PERF_LEVEL_ON_AC=auto
RADEON_DPM_STATE_ON_BAT=balanced
SATA_LINKPWR_ON_AC=max_performance
SATA_LINKPWR_ON_BAT=med_power_with_dipm
DISK_APM_LEVEL_ON_AC="254 254"
DISK_APM_LEVEL_ON_BAT="192 192"
DISK_SPINDOWN_TIMEOUT_ON_AC="0 0"
DISK_SPINDOWN_TIMEOUT_ON_BAT="120 120"
RUNTIME_PM_ON_AC=on
EOF
systemctl restart tlp.service 2>/dev/null || true

# Post-sleep hook to reapply HDD APM & BFQ scheduler after waking from Suspend
cat << 'EOF' > /usr/lib/systemd/system-sleep/99-refraction-hdd-apm
#!/bin/bash
if [ "${1:-}" = "post" ]; then
  command -v tlp >/dev/null 2>&1 && tlp start >/dev/null 2>&1 || true
  for dev in /sys/block/sd*; do
    if [ -f "$dev/queue/rotational" ] && [ "$(cat "$dev/queue/rotational")" = "1" ]; then
      echo bfq > "$dev/queue/scheduler" 2>/dev/null || true
      echo 1024 > "$dev/queue/read_ahead_kb" 2>/dev/null || true
    fi
  done
fi
exit 0
EOF
chmod 755 /usr/lib/systemd/system-sleep/99-refraction-hdd-apm

# Browser wrappers: RAM disk cache + automatic /dev/shm cleanup when last window exits
cat << 'EOF' > /usr/local/bin/refraction-brave
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/brave"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/brave-browser \
  --ozone-platform-hint=auto \
  --password-store=basic \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-oop-rasterization \
  --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" \
  --disk-cache-size=209715200 \
  "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF
chmod +x /usr/local/bin/refraction-brave

cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/edge"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/microsoft-edge-stable \
  --ozone-platform=x11 \
  --password-store=basic \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-oop-rasterization \
  --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" \
  --disk-cache-size=209715200 \
  "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF
chmod +x /usr/local/bin/refraction-edge

cat << 'EOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
/usr/bin/brave-browser \
  --ozone-platform-hint=auto \
  --password-store=basic \
  --ignore-gpu-blocklist \
  --enable-gpu-rasterization \
  --enable-oop-rasterization \
  --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" \
  --disk-cache-size=157286400 \
  --user-data-dir="$HOME/.local/share/refraction-gemini" \
  --app=https://gemini.google.com \
  --class=refraction-gemini \
  "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "refraction-gemini" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF
chmod +x /usr/local/bin/refraction-gemini

# Idle-aware Once-Per-Boot RAM Warmer (450 MB cap, pauses instantly on user HDD activity)
cat << 'EOF' > /usr/local/lib/refraction/refraction-preloader.py
#!/usr/bin/env python3
import glob
import json
import os
import sys
import time

USAGE_FILE = os.path.expanduser("~/.local/share/refraction/app-usage.json")
MAX_CACHE_BYTES = 450 * 1024 * 1024  # Gentle 450 MB cap for sequential warming
MIN_AVAIL_MB = 2048

DEFAULT_COUNTS = {"brave": 10, "edge": 8, "thunar": 7, "evince": 6, "vlc": 5}

CORE_SYSTEM_GLOBS = [
    "/usr/lib/x86_64-linux-gnu/dri/radeonsi_dri.so",
    "/usr/lib/x86_64-linux-gnu/libgtk-3.so*",
    "/usr/lib/x86_64-linux-gnu/libgdk-3.so*",
    "/usr/lib/x86_64-linux-gnu/libcairo.so*",
    "/usr/share/fonts/**/Inter*Regular*.ttf",
]

APP_FILES = {
    "brave": [
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak",
        "/opt/brave.com/brave/icudtl.dat",
        "/opt/brave.com/brave/v8_context_snapshot.bin",
    ],
    "edge": [
        "/opt/microsoft/msedge/msedge",
        "/opt/microsoft/msedge/resources.pak",
        "/opt/microsoft/msedge/icudtl.dat",
        "/opt/microsoft/msedge/v8_context_snapshot.bin",
    ],
    "gemini": [
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak",
    ],
    "vlc": [
        "/usr/bin/vlc",
        "/usr/lib/x86_64-linux-gnu/libvlc.so*",
        "/usr/lib/x86_64-linux-gnu/libvlccore.so*",
    ],
    "evince": [
        "/usr/bin/evince",
        "/usr/lib/x86_64-linux-gnu/libpoppler-glib.so*",
    ],
    "thunar": [
        "/usr/bin/thunar",
    ],
}


def record_launch(app_key):
    key = app_key.strip().lower()
    if not key:
        return
    os.makedirs(os.path.dirname(USAGE_FILE), exist_ok=True)
    data = dict(DEFAULT_COUNTS)
    if os.path.exists(USAGE_FILE):
        try:
            with open(USAGE_FILE, "r", encoding="utf-8") as f:
                loaded = json.load(f)
                if isinstance(loaded, dict):
                    data.update(loaded)
        except Exception:
            pass
    data[key] = int(data.get(key, 0)) + 1
    try:
        with open(USAGE_FILE, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
    except Exception:
        pass


def get_available_ram_mb():
    try:
        with open("/proc/meminfo", "r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    return int(line.split()[1]) // 1024
    except Exception:
        pass
    return 0


def read_disk_sectors():
    total = 0
    try:
        with open("/proc/diskstats", "r", encoding="utf-8") as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 10 and parts[2] == "sda":
                    # read sectors (col 5) + write sectors (col 9)
                    total = int(parts[5]) + int(parts[9])
                    break
    except Exception:
        pass
    return total


def wait_until_disk_idle(required_idle_sec=20, max_wait_sec=240):
    start = time.monotonic()
    idle_streak = 0
    prev = read_disk_sectors()
    while (time.monotonic() - start) < max_wait_sec:
        time.sleep(2.0)
        cur = read_disk_sectors()
        if abs(cur - prev) < 32:
            idle_streak += 2
            if idle_streak >= required_idle_sec:
                return True
        else:
            idle_streak = 0
        prev = cur
    return False


def warm_file(path, budget_left):
    if budget_left <= 0 or not os.path.isfile(path):
        return 0
    read_bytes = 0
    try:
        size = os.path.getsize(path)
        if size <= 0 or size > budget_left:
            return 0
        fd = os.open(path, os.O_RDONLY)
        try:
            chunk = 1024 * 1024
            while read_bytes < size:
                before = read_disk_sectors()
                buf = os.read(fd, chunk)
                if not buf:
                    break
                read_bytes += len(buf)
                after = read_disk_sectors()
                # If external disk I/O jumped well above our 1 MB read (~2048 sectors), yield politely
                if (after - before) > 5120:
                    time.sleep(1.5)
                else:
                    time.sleep(0.015)
        finally:
            os.close(fd)
    except Exception:
        pass
    return read_bytes


def run_once():
    # Let boot & login finish completely before touching disk
    time.sleep(25)
    if not wait_until_disk_idle(required_idle_sec=18, max_wait_sec=240):
        return
    if get_available_ram_mb() < MIN_AVAIL_MB:
        return

    counts = dict(DEFAULT_COUNTS)
    if os.path.exists(USAGE_FILE):
        try:
            with open(USAGE_FILE, "r", encoding="utf-8") as f:
                loaded = json.load(f)
                if isinstance(loaded, dict):
                    counts.update(loaded)
        except Exception:
            pass

    ranked = sorted(counts.items(), key=lambda kv: kv[1], reverse=True)
    top_apps = [k for k, _ in ranked if k in APP_FILES][:3]

    targets, seen = [], set()
    for pat in CORE_SYSTEM_GLOBS:
        for p in glob.glob(pat, recursive=True):
            rp = os.path.realpath(p)
            if rp not in seen and os.path.isfile(rp):
                seen.add(rp)
                targets.append(rp)

    for app in top_apps:
        for pat in APP_FILES.get(app, []):
            for p in glob.glob(pat):
                rp = os.path.realpath(p)
                if rp not in seen and os.path.isfile(rp):
                    seen.add(rp)
                    targets.append(rp)

    budget = MAX_CACHE_BYTES
    for p in targets:
        if budget <= 0 or get_available_ram_mb() < (MIN_AVAIL_MB - 256):
            break
        budget -= warm_file(p, budget)


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--record":
        record_launch(sys.argv[2])
        sys.exit(0)
    run_once()
EOF
chmod +x /usr/local/lib/refraction/refraction-preloader.py

# ------------------------------------------------------------------------------
# 2. Layer 2: Unified Shared Theme Engine (/usr/local/lib/refraction/refraction_theme.py)
# ------------------------------------------------------------------------------
echo "==> [2/6] Installing shared theme engine & syncing Dark/Light UI..."

cat << 'EOF' > /usr/local/lib/refraction/refraction_theme.py
#!/usr/bin/env python3
import json
import os

THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")


def hex_to_rgb(h, default=(0.451, 0.663, 0.776)):
    try:
        s = str(h).strip().lstrip("#")
        if len(s) == 6:
            return (int(s[0:2], 16) / 255.0, int(s[2:4], 16) / 255.0, int(s[4:6], 16) / 255.0)
    except Exception:
        pass
    return default


def load_theme():
    t = {
        "mode": "dark",
        "opacity": 0.80,
        "radius": 18,
        "accent": "#73a9c6",
        "night_light": False,
        "night_temp": 4200,
        "wallpaper": "/usr/share/refraction/wallpapers/misty-forest.png",
        "wallpaper_blur": "/usr/share/refraction/wallpapers/misty-forest-blur.png",
    }
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                t.update(json.load(f))
        except Exception:
            pass
    return t


def get_palette():
    t = load_theme()
    is_light = str(t.get("mode", "dark")).lower() == "light"
    accent = t.get("accent", "#73a9c6")
    ar, ag, ab = hex_to_rgb(accent)
    rad = max(10, min(22, int(t.get("radius", 18))))
    op = max(0.58, min(0.96, float(t.get("opacity", 0.80))))

    if is_light:
        return {
            "is_light": True,
            "accent": accent,
            "accent_rgb": (ar, ag, ab),
            "accent_fg": "#ffffff",
            "radius": rad,
            "opacity": op,
            "win_bg": "#f4efe8",
            "header_bg": "#ebe4da",
            "glass_rgb": (0.965, 0.945, 0.915),
            "glass_css": f"rgba(246, 241, 233, {min(0.96, op + 0.14):.2f})",
            "card_css": "rgba(30, 41, 59, 0.05)",
            "card_hover_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.18)",
            "card_active_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.30)",
            "border_css": "rgba(30, 41, 59, 0.14)",
            "border_rgb": (0.12, 0.16, 0.22),
            "fg": "#1e293b",
            "fg_rgb": (0.118, 0.161, 0.231),
            "sub": "rgba(30, 41, 59, 0.64)",
            "input_bg": "rgba(30, 41, 59, 0.06)",
            "log_bg": "#e7dfd4",
            "log_fg": "#1e293b",
            "scrim_css": "rgba(244, 239, 232, 0.56)",
            "raw": t,
        }
    return {
        "is_light": False,
        "accent": accent,
        "accent_rgb": (ar, ag, ab),
        "accent_fg": "#0d131a",
        "radius": rad,
        "opacity": op,
        "win_bg": "#131922",
        "header_bg": "#0e131a",
        "glass_rgb": (0.068, 0.092, 0.128),
        "glass_css": f"rgba(17, 23, 32, {min(0.96, op + 0.14):.2f})",
        "card_css": "rgba(240, 244, 248, 0.05)",
        "card_hover_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.18)",
        "card_active_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.32)",
        "border_css": "rgba(240, 244, 248, 0.12)",
        "border_rgb": (0.94, 0.96, 0.98),
        "fg": "#e2e8f0",
        "fg_rgb": (0.91, 0.94, 0.97),
        "sub": "rgba(220, 227, 238, 0.68)",
        "input_bg": "rgba(240, 244, 248, 0.07)",
        "log_bg": "#0d1219",
        "log_fg": "#cbd5e1",
        "scrim_css": "rgba(10, 14, 20, 0.56)",
        "raw": t,
    }
EOF
chmod 644 /usr/local/lib/refraction/refraction_theme.py

# Update Refraction Update Center to use shared Dark/Light theme palette
python3 - << 'PYEOF'
import os
import re

p = "/usr/local/lib/refraction/refraction-update.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "import refraction_theme" not in src:
        src = src.replace("import gi", "import refraction_theme\nimport gi", 1)
    new_apply = '''    def apply_css(self):
        p = refraction_theme.get_palette()
        ar, ag, ab = [int(c * 255) for c in p["accent_rgb"]]
        provider = Gtk.CssProvider()
        css = f"""
        window {{ background-color: {p['win_bg']}; color: {p['fg']}; font-family: "Inter", sans-serif; }}
        headerbar {{ background: {p['header_bg']}; color: {p['fg']}; border-bottom: 1px solid {p['border_css']}; box-shadow: none; }}
        .up-card {{ background: {p['card_css']}; border: 1px solid {p['border_css']}; border-radius: 13px; padding: 14px; }}
        .up-patch {{ background: rgba({ar},{ag},{ab},0.13); border: 1px solid rgba({ar},{ag},{ab},0.42); border-radius: 13px; padding: 14px; }}
        .up-title {{ font-size: 14.5px; font-weight: 600; color: {p['fg']}; }}
        .up-sub {{ font-size: 12px; color: {p['sub']}; }}
        .up-entry {{ background: {p['input_bg']}; color: {p['fg']}; border: 1px solid {p['border_css']}; border-radius: 8px; padding: 5px 10px; font-size: 12.5px; }}
        .up-entry:focus {{ border-color: {p['accent']}; }}
        .up-primary {{ background: {p['accent']}; color: {p['accent_fg']}; font-weight: 600; border-radius: 9px; padding: 7px 14px; border: none; box-shadow: none; font-size: 12.5px; transition: opacity 110ms ease; }}
        .up-primary:hover {{ opacity: 0.90; }}
        .up-primary:active {{ opacity: 0.78; }}
        .up-secondary {{ background: {p['input_bg']}; color: {p['fg']}; border: 1px solid {p['border_css']}; border-radius: 9px; padding: 7px 14px; box-shadow: none; font-size: 12.5px; transition: background-color 110ms ease; }}
        .up-secondary:hover {{ background: {p['card_hover_css']}; }}
        .up-danger {{ background: #ef4444; color: #ffffff; font-weight: 600; border-radius: 9px; padding: 7px 14px; border: none; box-shadow: none; font-size: 12.5px; }}
        .up-log-wrap {{ border: 1px solid {p['border_css']}; border-radius: 10px; }}
        .up-log, .up-log text {{ background-color: {p['log_bg']}; color: {p['log_fg']}; font-family: "JetBrains Mono", monospace; font-size: 11.5px; padding: 8px; }}
        progressbar trough {{ background: {p['input_bg']}; border-radius: 4px; min-height: 5px; }}
        progressbar progress {{ background: {p['accent']}; border-radius: 4px; }}
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
'''
    src = re.sub(
        r"    def apply_css\(self\):[\s\S]*?(?=\n    def )",
        new_apply,
        src,
        count=1,
    )
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# Fix Refraction Studio theme-reload flock collision (signal live services instead of spawning duplicates)
python3 - << 'PYEOF'
import os

p = "/usr/local/bin/refraction-apply-theme"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    old_block = '''    subprocess.Popen(
        ["/usr/local/lib/refraction/refraction-autohide.py"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )'''
    new_block = '''    for proc in ("refraction-dock.py", "refraction-autohide.py", "refraction-osd.py", "refraction-desktop-menu.py"):
        subprocess.run(["pkill", "-SIGHUP", "-f", proc], stderr=subprocess.DEVNULL)'''
    if old_block in src:
        src = src.replace(old_block, new_block)
    elif "refraction-osd.py" not in src:
        src = src.replace(
            'pkill -SIGHUP -f refraction-dock.py',
            'pkill -SIGHUP -f refraction-dock.py; pkill -SIGHUP -f refraction-autohide.py; pkill -SIGHUP -f refraction-osd.py',
        )
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 3. Layer 3: Bulletproof Taskbar & Peek (3 Static Input States, Protected Bridge)
# ------------------------------------------------------------------------------
echo "==> [3/6] Upgrading Dock, Peek physics, Top Island & Start Menu..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-dock.py
#!/usr/bin/env python3
import configparser
import fcntl
import glob
import json
import math
import os
import re
import shlex
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
import cairo
import gi

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell, Pango, PangoCairo

ICON_DIR = "/usr/share/refraction/icons"
LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-dock.lock")

WIN_H = 204
PILL_H = 56
MARGIN_BOTTOM = 10
SLOT_W = 50
PAD_X = 12
SEP_W = 14
DESK_PEEK_W = 18
BASE_ICON = 34.0

PEEK_GAP = 10
PEEK_CARD_W = 196
PEEK_CARD_H = 88
PEEK_CARD_GAP = 8
PEEK_PAD = 8
PEEK_PANEL_H = PEEK_CARD_H + PEEK_PAD * 2

DWELL_OPEN_SEC = 0.24
DWELL_DESKTOP_SEC = 0.30
PEEK_GRACE_CLOSE_SEC = 0.28

PINNED = [
    {"key": "start", "name": "Start", "cmd": ["/usr/local/bin/refraction-launcher"], "icon": f"{ICON_DIR}/start.svg", "is_start": True},
    {"key": "brave", "name": "Brave", "cmd": ["/usr/local/bin/refraction-brave"], "icon": f"{ICON_DIR}/brave.png"},
    {"key": "edge", "name": "Microsoft Edge", "cmd": ["/usr/local/bin/refraction-edge"], "icon": f"{ICON_DIR}/edge.png"},
    {"key": "gemini", "name": "Gemini", "cmd": ["/usr/local/bin/refraction-gemini"], "icon": f"{ICON_DIR}/gemini.svg"},
    {"key": "evince", "name": "PDF Reader", "cmd": ["evince"], "icon": f"{ICON_DIR}/pdf.svg"},
    {"key": "vlc", "name": "VLC Media Player", "cmd": ["vlc"], "icon": f"{ICON_DIR}/video.svg"},
    {"key": "thunar", "name": "Files", "cmd": ["thunar"], "icon": f"{ICON_DIR}/files.svg"},
    {"key": "refraction-studio", "name": "Refraction Studio", "cmd": ["/usr/local/bin/refraction-studio"], "icon": f"{ICON_DIR}/studio.svg"},
]

BUILTIN_ICON_MAP = {
    "foot": "utilities-terminal",
    "refraction-update": "system-software-update",
    "refraction-wifi": "network-wireless",
    "refraction-bluetooth": "bluetooth-active",
    "pavucontrol": "audio-volume-high",
}


class Spring:
    __slots__ = ("val", "vel", "stiffness", "damping")

    def __init__(self, initial=0.0, stiffness=360.0, damping=30.0):
        self.val = float(initial)
        self.vel = 0.0
        self.stiffness = float(stiffness)
        self.damping = float(damping)

    def step(self, target, dt):
        disp = target - self.val
        if abs(disp) < 0.0015 and abs(self.vel) < 0.004:
            if self.val != target:
                self.val = float(target)
                self.vel = 0.0
                return True
            return False
        accel = disp * self.stiffness - self.vel * self.damping
        self.vel += accel * dt
        self.val += self.vel * dt
        return True


def find_wayfire_socket():
    sock = os.environ.get("WAYFIRE_SOCKET", "")
    if sock and os.path.exists(sock):
        return sock
    uid = os.getuid()
    for pat in (f"/run/user/{uid}/wayfire-wayland-*.socket", "/tmp/wayfire-wayland-*.socket"):
        m = sorted(glob.glob(pat))
        if m:
            return m[-1]
    return ""


def recv_exact(s, n):
    chunks, got = [], 0
    while got < n:
        c = s.recv(n - got)
        if not c:
            return None
        chunks.append(c)
        got += len(c)
    return b"".join(chunks)


def wf_call(method, data=None, timeout=0.35):
    sock_path = find_wayfire_socket()
    if not sock_path:
        return None
    s = None
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(timeout)
        s.connect(sock_path)
        req = {"method": method}
        if data is not None:
            req["data"] = data
        payload = json.dumps(req).encode("utf-8")
        s.sendall(struct.pack("<I", len(payload)) + payload)
        hdr = recv_exact(s, 4)
        if not hdr:
            return None
        length = struct.unpack("<I", hdr)[0]
        raw = recv_exact(s, length)
        if not raw:
            return None
        return json.loads(raw.decode("utf-8"))
    except Exception:
        return None
    finally:
        if s is not None:
            try:
                s.close()
            except Exception:
                pass


def match_pinned_key(app_id, title):
    a = (app_id or "").lower()
    t = (title or "").lower()
    if "gemini" in a or ("brave" in a and "gemini" in t):
        return "gemini"
    if "brave" in a:
        return "brave"
    if "edge" in a or "msedge" in a:
        return "edge"
    if "evince" in a or "document viewer" in t:
        return "evince"
    if "vlc" in a:
        return "vlc"
    if "thunar" in a:
        return "thunar"
    if "refraction-studio" in a or "refraction studio" in t:
        return "refraction-studio"
    return None


def normalize_app_key(app_id, title):
    a = (app_id or "").strip().lower()
    t = (title or "").strip().lower()
    if "refraction-update" in a or "refraction update" in t:
        return "refraction-update"
    if "refraction-wifi" in a or t == "wi-fi":
        return "refraction-wifi"
    if "refraction-bluetooth" in a or t == "bluetooth":
        return "refraction-bluetooth"
    if a:
        return a.split(".")[-1]
    return (t or "app")[:24]


def index_desktop_metadata():
    meta = {}
    for d in (
        os.path.expanduser("~/.local/share/applications"),
        "/usr/local/share/applications",
        "/usr/share/applications",
    ):
        for fp in glob.glob(os.path.join(d, "*.desktop")):
            cp = configparser.ConfigParser(interpolation=None)
            try:
                cp.read(fp, encoding="utf-8")
            except Exception:
                continue
            if not cp.has_section("Desktop Entry"):
                continue
            sec = cp["Desktop Entry"]
            name = sec.get("Name", "").strip()
            icon = sec.get("Icon", "").strip()
            exec_raw = sec.get("Exec", "").strip()
            wm = sec.get("StartupWMClass", "").strip().lower()
            stem = os.path.splitext(os.path.basename(fp))[0].lower()
            cmd = None
            if exec_raw:
                cleaned = re.sub(r"%[fFuUdDnNickvm]", "", exec_raw).strip()
                try:
                    cmd = shlex.split(cleaned)
                except Exception:
                    cmd = None
            info = {"name": name or stem.capitalize(), "icon": icon, "cmd": cmd}
            for k in filter(None, (stem, stem.split(".")[-1], wm, name.lower())):
                meta.setdefault(k, info)
    return meta


def rounded_rect(cr, x, y, w, h, r):
    r = max(0.0, min(r, w / 2.0, h / 2.0))
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2.0, 0.0)
    cr.arc(x + w - r, y + h - r, r, 0.0, math.pi / 2.0)
    cr.arc(x + r, y + h - r, r, math.pi / 2.0, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    cr.close_path()


class RefractionDock(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.pal = refraction_theme.get_palette()
        self.icon_theme = Gtk.IconTheme.get_default()
        self.pixbuf_cache = {}
        self.desktop_meta = {}
        threading.Thread(target=self.load_desktop_meta, daemon=True).start()

        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.set_title("refraction-dock")
        self.set_app_paintable(True)
        self.set_decorated(False)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.TOP)
        GtkLayerShell.set_exclusive_zone(self, 0)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.BOTTOM, True)
        GtkLayerShell.set_namespace(self, "refraction-dock")

        self.area = Gtk.DrawingArea()
        self.area.add_events(
            Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.ENTER_NOTIFY_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
            | Gdk.EventMask.BUTTON_RELEASE_MASK
        )
        self.area.connect("draw", self.on_draw)
        self.area.connect("motion-notify-event", self.on_motion)
        self.area.connect("enter-notify-event", self.on_enter)
        self.area.connect("leave-notify-event", self.on_leave)
        self.area.connect("button-press-event", self.on_press)
        self.area.connect("button-release-event", self.on_release)
        self.add(self.area)

        self.menu_css_provider = Gtk.CssProvider()
        self.apply_menu_css()

        self.items = []
        self.anim = {}
        self.hover_idx = -1
        self.hover_start_t = 0.0
        self.hover_desktop_sliver = False
        self.desktop_sliver_start_t = 0.0
        self.pressed_idx = -1
        self.pointer_inside = False
        self.dock_blocked = False
        self.manual_force_show = False
        self.peek_bar_until = 0.0
        self.hide_spring = Spring(0.0, stiffness=290.0, damping=29.0)
        self.menu_open = False
        self.cur_win_w = 0
        self.last_input_sig = None

        # Calm, rock-solid Taskbar Peek state
        self.peek_key = None
        self.peek_target_x = 430.0
        self.peek_alpha = Spring(0.0, stiffness=440.0, damping=34.0)
        self.peek_anchor_x = Spring(430.0, stiffness=460.0, damping=36.0)
        self.peek_close_at = 0.0
        self.peek_hover_card = -1
        self.peek_hover_close = -1

        # Desktop Peek state (far-right sliver)
        self.desktop_peek_vids = []
        self.desktop_locked_vids = []

        self.anim_timer_id = None
        self.last_frame_t = time.monotonic()

        self.views_lock = threading.Lock()
        self.raw_views = []

        self.rebuild_items()
        self.show_all()
        GLib.idle_add(self.update_input_region)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.reload_theme))

        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.poll_loop, daemon=True).start()

    def wake_anim(self):
        if self.anim_timer_id is None:
            self.last_frame_t = time.monotonic()
            self.anim_timer_id = GLib.timeout_add(16, self.on_frame)

    def load_desktop_meta(self):
        self.desktop_meta = index_desktop_metadata()

    def apply_menu_css(self):
        p = self.pal
        css = f"""
        menu {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: 12px;
            padding: 6px;
            color: {p['fg']};
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
        }}
        menuitem {{ border-radius: 8px; padding: 7px 14px; color: {p['fg']}; }}
        menuitem:hover {{ background-color: {p['card_hover_css']}; }}
        """
        self.menu_css_provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), self.menu_css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def reload_theme(self):
        self.pal = refraction_theme.get_palette()
        self.apply_menu_css()
        self.area.queue_draw()
        return False

    def on_manual_toggle(self):
        self.manual_force_show = not self.manual_force_show
        self.wake_anim()
        return False

    def get_anim(self, key):
        st = self.anim.get(key)
        if st is None:
            st = {
                "scale": Spring(1.0, stiffness=480.0, damping=30.0),
                "lift": Spring(0.0, stiffness=420.0, damping=28.0),
                "hover": Spring(0.0, stiffness=380.0, damping=32.0),
                "pill": Spring(0.0, stiffness=340.0, damping=28.0),
                "ripple": 0.0,
                "launch_t": 0.0,
            }
            self.anim[key] = st
        return st

    def get_pixbuf(self, icon_ref, app_key=""):
        cache_key = icon_ref or app_key
        if cache_key in self.pixbuf_cache:
            return self.pixbuf_cache[cache_key]

        pb = None
        if icon_ref and os.path.isabs(icon_ref) and os.path.exists(icon_ref):
            try:
                pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(icon_ref, 64, 64, True)
            except Exception:
                pb = None

        candidates = []
        if icon_ref and not os.path.isabs(icon_ref):
            candidates.append(icon_ref)
        if app_key in BUILTIN_ICON_MAP:
            candidates.append(BUILTIN_ICON_MAP[app_key])
        if app_key in self.desktop_meta and self.desktop_meta[app_key].get("icon"):
            candidates.append(self.desktop_meta[app_key]["icon"])
        if app_key:
            candidates.extend([app_key, app_key.lower()])
        candidates.append("application-x-executable")

        for name in candidates:
            if pb is not None:
                break
            if os.path.isabs(name) and os.path.exists(name):
                try:
                    pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(name, 64, 64, True)
                    break
                except Exception:
                    continue
            try:
                pb = self.icon_theme.load_icon(name, 64, Gtk.IconLookupFlags.FORCE_SIZE)
            except Exception:
                pb = None

        self.pixbuf_cache[cache_key] = pb
        return pb

    def sync_views_now(self):
        views = wf_call("window-rules/list-views")
        if not isinstance(views, list):
            return
        with self.views_lock:
            self.raw_views = views
        GLib.idle_add(self.rebuild_items)

    def event_watch_loop(self):
        while True:
            sock_path = find_wayfire_socket()
            if not sock_path:
                time.sleep(0.8)
                continue
            s = None
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(sock_path)
                payload = json.dumps({"method": "window-rules/events/watch"}).encode("utf-8")
                s.sendall(struct.pack("<I", len(payload)) + payload)
                self.sync_views_now()
                while True:
                    hdr = recv_exact(s, 4)
                    if not hdr:
                        break
                    length = struct.unpack("<I", hdr)[0]
                    if not recv_exact(s, length):
                        break
                    self.sync_views_now()
            except Exception:
                time.sleep(0.8)
            finally:
                if s is not None:
                    try:
                        s.close()
                    except Exception:
                        pass

    def poll_loop(self):
        while True:
            time.sleep(3.0)
            self.sync_views_now()

    def rebuild_items(self):
        with self.views_lock:
            views = list(self.raw_views)

        pinned_views = {p["key"]: [] for p in PINNED}
        unpinned_groups = {}
        unpinned_order = []
        dock_blocked = False
        dock_guard_y = self.sh - (PILL_H + MARGIN_BOTTOM + 6)

        for v in views:
            if not v.get("mapped"):
                continue
            vtype = v.get("type", "")
            vlayer = v.get("layer", "")
            if vtype and vtype != "toplevel":
                continue
            if vlayer and vlayer not in ("workspace", ""):
                continue

            if not v.get("minimized"):
                vg = v.get("geometry") or v.get("bbox") or {}
                vy, vw, vh = vg.get("y", 0), vg.get("width", 0), vg.get("height", 0)
                if v.get("fullscreen") or v.get("tiled-edges", 0) == 15:
                    dock_blocked = True
                elif vw >= int(self.sw * 0.90) and vh >= int(self.sh * 0.85):
                    dock_blocked = True
                elif vw > 0 and vh > 0 and (vy + vh) > dock_guard_y and vy < self.sh:
                    dock_blocked = True

            pkey = match_pinned_key(v.get("app-id", ""), v.get("title", ""))
            if pkey is not None:
                pinned_views[pkey].append(v)
            else:
                ukey = normalize_app_key(v.get("app-id", ""), v.get("title", ""))
                if ukey not in unpinned_groups:
                    unpinned_groups[ukey] = []
                    unpinned_order.append(ukey)
                unpinned_groups[ukey].append(v)

        self.dock_blocked = dock_blocked

        new_items = []
        for p in PINNED:
            vs = pinned_views[p["key"]]
            is_open = len(vs) > 0
            is_active = any(v.get("activated") and not v.get("minimized") for v in vs)
            is_min = is_open and all(v.get("minimized") for v in vs)
            tip = p["name"]
            if is_open:
                active_v = next((v for v in vs if v.get("activated")), vs[0])
                t = (active_v.get("title") or "").strip()
                if t and len(t) <= 34:
                    tip = t
                elif len(vs) > 1:
                    tip = f"{p['name']} ({len(vs)})"
            new_items.append({
                "key": p["key"], "name": p["name"], "tip": tip, "cmd": p["cmd"],
                "icon": p["icon"], "pinned": True, "is_start": p.get("is_start", False),
                "views": vs, "open": is_open, "active": is_active, "minimized": is_min,
            })

        for ukey in unpinned_order:
            vs = unpinned_groups[ukey]
            meta = self.desktop_meta.get(ukey, {})
            first_v = vs[0]
            app_name = meta.get("name") or (first_v.get("title") or ukey.capitalize())[:24]
            active_v = next((v for v in vs if v.get("activated")), first_v)
            tip = (active_v.get("title") or app_name).strip()
            if len(tip) > 34:
                tip = tip[:33] + "…"
            new_items.append({
                "key": f"dyn:{ukey}", "app_key": ukey, "name": app_name, "tip": tip,
                "cmd": meta.get("cmd"), "icon": meta.get("icon", ""), "pinned": False,
                "is_start": False, "views": vs, "open": True,
                "active": any(v.get("activated") and not v.get("minimized") for v in vs),
                "minimized": all(v.get("minimized") for v in vs),
            })

        for it in new_items:
            st = self.get_anim(it["key"])
            if it["open"] and st["launch_t"] > 0.0:
                st["launch_t"] = 0.0

        self.items = new_items

        if self.peek_key is not None:
            pit = self.get_item_by_key(self.peek_key)
            if pit is None or not pit["views"]:
                self.close_peek()

        self.ensure_window_size()
        self.update_input_region()
        self.wake_anim()
        self.area.queue_draw()
        return False

    def get_item_by_key(self, key):
        for it in self.items:
            if it["key"] == key:
                return it
        return None

    def compute_static_dock_geom(self):
        n_pinned = sum(1 for it in self.items if it["pinned"])
        n_dyn = len(self.items) - n_pinned
        has_sep = n_dyn > 0
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if has_sep else 0) + DESK_PEEK_W
        win_w = max(self.cur_win_w or 880, int(pill_w) + 80)
        pill_x = (win_w - pill_w) / 2.0
        base_y = WIN_H - MARGIN_BOTTOM - PILL_H
        return pill_x, base_y, pill_w, PILL_H, win_w, n_pinned, has_sep

    def compute_layout(self):
        pill_x, base_y, pill_w, pill_h, win_w, n_pinned, has_sep = self.compute_static_dock_geom()
        hp = max(0.0, min(1.0, self.hide_spring.val))
        pill_y = base_y + (PILL_H + MARGIN_BOTTOM + 6) * (hp ** 1.45)

        rects = []
        x = pill_x + PAD_X
        sep_x = None
        for idx, it in enumerate(self.items):
            if has_sep and idx == n_pinned:
                sep_x = x + SEP_W / 2.0
                x += SEP_W
            rects.append((x, pill_y, SLOT_W, PILL_H))
            x += SLOT_W

        desk_rect = (pill_x + pill_w - DESK_PEEK_W - 4, pill_y + 6, DESK_PEEK_W, PILL_H - 12)
        return pill_x, pill_y, pill_w, PILL_H, sep_x, rects, desk_rect

    def compute_static_peek_rect(self):
        """Static final target bounding box for the open Peek panel (never shifts per frame)."""
        if self.peek_key is None:
            return None
        it = self.get_item_by_key(self.peek_key)
        if it is None or not it["views"]:
            return None
        n = min(4, len(it["views"]))
        panel_w = PEEK_PAD * 2 + n * PEEK_CARD_W + (n - 1) * PEEK_CARD_GAP
        panel_h = PEEK_PANEL_H
        _, base_y, _, _, win_w, _, _ = self.compute_static_dock_geom()
        px = max(12.0, min(win_w - panel_w - 12.0, self.peek_target_x - panel_w / 2.0))
        py = base_y - PEEK_GAP - panel_h
        return (px, py, panel_w, panel_h)

    def compute_peek_layout(self):
        if self.peek_key is None or self.peek_alpha.val < 0.02:
            return None
        it = self.get_item_by_key(self.peek_key)
        if it is None or not it["views"]:
            return None
        views = it["views"][:4]
        n = len(views)
        panel_w = PEEK_PAD * 2 + n * PEEK_CARD_W + (n - 1) * PEEK_CARD_GAP
        panel_h = PEEK_PANEL_H
        pill_x, pill_y, _, _, _, _, _ = self.compute_layout()
        win_w = max(self.cur_win_w or 880, int(panel_w) + 24)
        pa = max(0.0, min(1.0, self.peek_alpha.val))
        px = max(12.0, min(win_w - panel_w - 12.0, self.peek_anchor_x.val - panel_w / 2.0))
        py = (pill_y - PEEK_GAP - panel_h) + (1.0 - pa) * 8.0

        cards = []
        cx = px + PEEK_PAD
        cy = py + PEEK_PAD
        for v in views:
            close_r = (cx + PEEK_CARD_W - 24, cy + 6, 18, 18)
            cards.append({"view": v, "rect": (cx, cy, PEEK_CARD_W, PEEK_CARD_H), "close_rect": close_r})
            cx += PEEK_CARD_W + PEEK_CARD_GAP
        return {"item": it, "rect": (px, py, panel_w, panel_h), "cards": cards, "alpha": pa}

    def ensure_window_size(self):
        n_dyn = sum(1 for it in self.items if not it["pinned"])
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if n_dyn > 0 else 0) + DESK_PEEK_W
        want_w = max(880, int(pill_w) + 80)
        if want_w != self.cur_win_w:
            self.cur_win_w = want_w
            self.set_size_request(want_w, WIN_H)
            self.resize(want_w, WIN_H)
            GLib.idle_add(self.update_input_region)

    def update_input_region(self):
        """
        Strictly 3 discrete static Wayland input states:
        1) hidden -> 4px bottom trigger strip
        2) dock   -> static full dock pill box
        3) peek   -> static dock + static full target Peek box + continuous bridge
        NEVER mutates pixel-by-pixel during spring animation (eliminates false leave events!).
        """
        gdk_win = self.get_window()
        if gdk_win is None:
            return False

        pill_x, base_y, pill_w, _, _, _, _ = self.compute_static_dock_geom()
        is_hidden = (self.hide_spring.val >= 0.88) and (self.peek_key is None)
        static_peek = self.compute_static_peek_rect() if not is_hidden else None

        if is_hidden:
            state = "hidden"
            sig = (state, int(pill_x), int(pill_w))
        elif static_peek is not None:
            state = "peek"
            sig = (state, int(pill_x), int(pill_w), tuple(int(v) for v in static_peek))
        else:
            state = "dock"
            sig = (state, int(pill_x), int(pill_w))

        if sig == self.last_input_sig:
            return False
        self.last_input_sig = sig

        if state == "hidden":
            reg = cairo.Region(cairo.RectangleInt(int(pill_x), WIN_H - 4, max(1, int(pill_w)), 4))
        else:
            dock_rect = cairo.RectangleInt(
                max(0, int(pill_x) - 6),
                max(0, int(base_y) - 8),
                max(1, int(pill_w) + 12),
                max(1, WIN_H - max(0, int(base_y) - 8)),
            )
            reg = cairo.Region(dock_rect)
            if state == "peek" and static_peek is not None:
                px, py, pw, ph = static_peek
                pr = cairo.RectangleInt(max(0, int(px) - 6), max(0, int(py) - 6), int(pw) + 12, int(ph) + 12)
                reg.union(cairo.Region(pr))
                # Protected hover bridge spanning the gap so moving up never leaves input shape
                bx = max(0, int(min(px, pill_x)) - 6)
                bw = int(max(px + pw, pill_x + pill_w)) + 6 - bx
                by = max(0, int(py + ph) - 4)
                bh = max(8, int(base_y - by) + 10)
                reg.union(cairo.Region(cairo.RectangleInt(bx, by, max(1, bw), bh)))

        gdk_win.input_shape_combine_region(reg, 0, 0)
        return False

    def open_peek_for_idx(self, idx):
        if idx < 0 or idx >= len(self.items):
            return
        it = self.items[idx]
        if it.get("is_start") or not it["views"]:
            return
        _, _, _, _, _, rects, _ = self.compute_layout()
        rx, _, rw, _ = rects[idx]
        cx = rx + rw / 2.0
        was_closed = self.peek_key is None
        if self.peek_key != it["key"]:
            self.peek_hover_card = -1
            self.peek_hover_close = -1
        self.peek_key = it["key"]
        self.peek_close_at = 0.0
        self.peek_target_x = cx
        if was_closed:
            self.peek_anchor_x.val = cx
            self.peek_anchor_x.vel = 0.0
        self.update_input_region()
        self.wake_anim()

    def close_peek(self):
        self.peek_key = None
        self.peek_close_at = 0.0
        self.peek_hover_card = -1
        self.peek_hover_close = -1
        self.update_input_region()
        self.wake_anim()

    def start_desktop_peek(self):
        if self.desktop_peek_vids or self.desktop_locked_vids:
            return
        with self.views_lock:
            vids = [
                v.get("id") for v in self.raw_views
                if v.get("mapped") and not v.get("minimized")
                and (not v.get("type") or v.get("type") == "toplevel")
                and (not v.get("layer") or v.get("layer") == "workspace")
                and v.get("id") is not None
            ]
        if not vids:
            return
        self.desktop_peek_vids = vids
        threading.Thread(
            target=lambda: [wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True}) for vid in vids],
            daemon=True,
        ).start()

    def end_desktop_peek(self):
        vids = self.desktop_peek_vids
        if not vids:
            return
        self.desktop_peek_vids = []
        threading.Thread(
            target=lambda: [wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False}) for vid in vids],
            daemon=True,
        ).start()

    def toggle_show_desktop(self):
        if self.desktop_peek_vids:
            self.desktop_locked_vids = list(self.desktop_peek_vids)
            self.desktop_peek_vids = []
            return
        if self.desktop_locked_vids:
            vids = list(self.desktop_locked_vids)
            self.desktop_locked_vids = []
            threading.Thread(
                target=lambda: [wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False}) for vid in vids],
                daemon=True,
            ).start()
            return
        with self.views_lock:
            vids = [
                v.get("id") for v in self.raw_views
                if v.get("mapped") and not v.get("minimized")
                and (not v.get("type") or v.get("type") == "toplevel")
                and (not v.get("layer") or v.get("layer") == "workspace")
                and v.get("id") is not None
            ]
        if not vids:
            return
        self.desktop_locked_vids = vids
        threading.Thread(
            target=lambda: [wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True}) for vid in vids],
            daemon=True,
        ).start()

    def hit_test_dock(self, px, py):
        pill_x, pill_y, pill_w, pill_h, _, rects, desk_rect = self.compute_layout()
        if py < pill_y - 6 or py > pill_y + pill_h + 10:
            return (-1, False)
        dx, dy, dw, dh = desk_rect
        if dx - 2 <= px <= dx + dw + 6:
            return (-1, True)
        for idx, (rx, ry, rw, rh) in enumerate(rects):
            if rx <= px <= rx + rw:
                return (idx, False)
        return (-1, False)

    def hit_test_peek_or_bridge(self, px, py):
        """Returns (in_peek_panel, in_bridge, card_idx, close_idx)."""
        static_peek = self.compute_static_peek_rect()
        if static_peek is None:
            return (False, False, -1, -1)
        sx, sy, sw, sh = static_peek
        pill_x, base_y, pill_w, _, _, _, _ = self.compute_static_dock_geom()

        # Check protected bridge between Peek panel and dock pill
        bx1 = min(sx, pill_x) - 6
        bx2 = max(sx + sw, pill_x + pill_w) + 6
        in_bridge = (bx1 <= px <= bx2 and (sy + sh - 4) <= py <= (base_y + 4))

        peek = self.compute_peek_layout()
        if peek is None:
            return (False, in_bridge, -1, -1)

        rx, ry, rw, rh = peek["rect"]
        in_panel = (rx - 4 <= px <= rx + rw + 4 and ry - 4 <= py <= ry + rh + 4)
        if not in_panel:
            return (False, in_bridge, -1, -1)

        for cidx, card in enumerate(peek["cards"]):
            cx, cy, cw, ch = card["rect"]
            if cx <= px <= cx + cw and cy <= py <= cy + ch:
                clx, cly, clw, clh = card["close_rect"]
                if clx - 2 <= px <= clx + clw + 2 and cly - 2 <= py <= cly + clh + 2:
                    return (True, False, cidx, cidx)
                return (True, False, cidx, -1)
        return (True, False, -1, -1)

    def on_enter(self, widget, event):
        self.pointer_inside = True
        self.peek_close_at = 0.0
        self.peek_bar_until = time.monotonic() + 3.0
        self.on_motion(widget, event)
        return False

    def on_motion(self, widget, event):
        now = time.monotonic()
        self.pointer_inside = True
        if self.dock_blocked:
            self.peek_bar_until = now + 3.0

        in_peek, in_bridge, card_idx, close_idx = self.hit_test_peek_or_bridge(event.x, event.y)
        if in_peek or in_bridge:
            # Cursor is safely inside Peek or traversing the gap bridge: NEVER close Peek or Dock!
            self.peek_close_at = 0.0
            self.hover_desktop_sliver = False
            self.end_desktop_peek()
            if card_idx != self.peek_hover_card or close_idx != self.peek_hover_close:
                self.peek_hover_card = card_idx
                self.peek_hover_close = close_idx
                self.area.queue_draw()
            self.wake_anim()
            return False

        if self.peek_hover_card >= 0 or self.peek_hover_close >= 0:
            self.peek_hover_card = -1
            self.peek_hover_close = -1
            self.area.queue_draw()

        idx, on_desk = self.hit_test_dock(event.x, event.y)
        if on_desk != self.hover_desktop_sliver:
            self.hover_desktop_sliver = on_desk
            self.desktop_sliver_start_t = now if on_desk else 0.0
            if not on_desk:
                self.end_desktop_peek()
            if on_desk and self.peek_key is not None:
                self.close_peek()
            self.area.queue_draw()

        if idx != self.hover_idx:
            self.hover_idx = idx
            self.hover_start_t = now if idx >= 0 else 0.0
            if idx >= 0 and idx < len(self.items):
                it = self.items[idx]
                if self.peek_key is not None:
                    if not it.get("is_start") and it["views"]:
                        self.open_peek_for_idx(idx)
                    else:
                        self.peek_close_at = now + PEEK_GRACE_CLOSE_SEC
            elif self.peek_key is not None and self.peek_close_at == 0.0:
                self.peek_close_at = now + PEEK_GRACE_CLOSE_SEC
            self.area.queue_draw()
        elif idx >= 0 and self.peek_key is not None and self.items[idx]["key"] == self.peek_key:
            self.peek_close_at = 0.0

        self.wake_anim()
        return False

    def on_leave(self, widget, event):
        if event.detail == Gdk.NotifyType.INFERIOR:
            return False
        now = time.monotonic()
        self.pointer_inside = False
        self.hover_idx = -1
        self.hover_start_t = 0.0
        self.hover_desktop_sliver = False
        self.desktop_sliver_start_t = 0.0
        self.pressed_idx = -1
        self.peek_hover_card = -1
        self.peek_hover_close = -1
        self.end_desktop_peek()
        if self.peek_key is not None:
            self.peek_close_at = now + PEEK_GRACE_CLOSE_SEC
        self.wake_anim()
        self.area.queue_draw()
        return False

    def on_press(self, widget, event):
        in_peek, _, card_idx, close_idx = self.hit_test_peek_or_bridge(event.x, event.y)
        if in_peek:
            if card_idx >= 0:
                peek = self.compute_peek_layout()
                if peek and card_idx < len(peek["cards"]):
                    v = peek["cards"][card_idx]["view"]
                    vid = v.get("id")
                    if event.button == 2 or (event.button == 1 and close_idx >= 0):
                        threading.Thread(
                            target=lambda: wf_call("window-rules/close-view", {"id": vid}),
                            daemon=True,
                        ).start()
                    elif event.button == 1:
                        self.close_peek()
                        def focus_selected():
                            if v.get("minimized"):
                                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
                            wf_call("window-rules/focus-view", {"id": vid})
                        threading.Thread(target=focus_selected, daemon=True).start()
            return True

        idx, on_desk = self.hit_test_dock(event.x, event.y)
        if on_desk and event.button == 1:
            self.toggle_show_desktop()
            self.wake_anim()
            return True

        if idx < 0 or idx >= len(self.items):
            return False
        if event.button == 1:
            self.pressed_idx = idx
            self.get_anim(self.items[idx]["key"])["ripple"] = 1.0
            self.wake_anim()
            self.area.queue_draw()
        elif event.button == 2:
            self.close_peek()
            self.launch_new_window(self.items[idx])
        elif event.button == 3:
            self.close_peek()
            self.show_context_menu(self.items[idx], event)
        return True

    def on_release(self, widget, event):
        if event.button != 1:
            return False
        p_idx = self.pressed_idx
        self.pressed_idx = -1
        idx, _ = self.hit_test_dock(event.x, event.y)
        if p_idx >= 0 and p_idx == idx and idx < len(self.items):
            self.close_peek()
            self.activate_item(self.items[idx])
        self.wake_anim()
        self.area.queue_draw()
        return True

    def launch_new_window(self, item):
        cmd = item.get("cmd")
        if not cmd:
            return
        st = self.get_anim(item["key"])
        if not item.get("is_start"):
            st["launch_t"] = time.monotonic()
            subprocess.Popen(
                ["/usr/local/lib/refraction/refraction-preloader.py", "--record", item["key"].replace("dyn:", "")],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        self.wake_anim()

    def activate_item(self, item):
        if item.get("is_start"):
            subprocess.Popen(item["cmd"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            return
        views = item.get("views") or []
        if not views:
            self.launch_new_window(item)
            return

        def worker():
            active = next((v for v in views if v.get("activated") and not v.get("minimized")), None)
            if active is not None:
                if len(views) > 1:
                    nxt = next((v for v in views if v.get("id") != active.get("id")), active)
                    vid = nxt.get("id")
                    if nxt.get("minimized"):
                        wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
                    wf_call("window-rules/focus-view", {"id": vid})
                else:
                    wf_call("wm-actions/set-minimized", {"view_id": active.get("id"), "state": True})
            else:
                target = next((v for v in views if not v.get("minimized")), views[0])
                vid = target.get("id")
                if target.get("minimized"):
                    wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
                wf_call("window-rules/focus-view", {"id": vid})

        threading.Thread(target=worker, daemon=True).start()

    def show_context_menu(self, item, event):
        if item.get("is_start"):
            return
        menu = Gtk.Menu()
        views = item.get("views") or []

        if item.get("cmd"):
            mi_new = Gtk.MenuItem(label="Open New Window" if views else f"Open {item['name']}")
            mi_new.connect("activate", lambda m: self.launch_new_window(item))
            menu.append(mi_new)

        if views:
            all_min = all(v.get("minimized") for v in views)
            mi_min = Gtk.MenuItem(label="Restore Window" if all_min else "Minimize")
            def do_min(_):
                def w():
                    for v in views:
                        vid = v.get("id")
                        wf_call("wm-actions/set-minimized", {"view_id": vid, "state": not all_min})
                        if all_min:
                            wf_call("window-rules/focus-view", {"id": vid})
                threading.Thread(target=w, daemon=True).start()
            mi_min.connect("activate", do_min)
            menu.append(mi_min)

            mi_close = Gtk.MenuItem(label="Close All Windows" if len(views) > 1 else "Close Window")
            def do_close(_):
                threading.Thread(
                    target=lambda: [wf_call("window-rules/close-view", {"id": v.get("id")}) for v in views],
                    daemon=True,
                ).start()
            mi_close.connect("activate", do_close)
            menu.append(mi_close)

        if not menu.get_children():
            return
        self.menu_open = True
        menu.connect("deactivate", lambda m: (setattr(self, "menu_open", False), self.wake_anim()))
        menu.show_all()
        menu.popup_at_pointer(event)

    def on_frame(self):
        now = time.monotonic()
        dt = min(0.032, max(0.004, now - self.last_frame_t))
        self.last_frame_t = now

        keep_alive = False
        changed = False

        if self.hover_idx >= 0 and self.hover_idx < len(self.items) and self.peek_key is None:
            it = self.items[self.hover_idx]
            if not it.get("is_start") and it["views"]:
                if (now - self.hover_start_t) >= DWELL_OPEN_SEC:
                    self.open_peek_for_idx(self.hover_idx)
                    changed = True
                else:
                    keep_alive = True

        if self.peek_key is not None and self.peek_close_at > 0.0:
            if now >= self.peek_close_at:
                self.close_peek()
                changed = True
            else:
                keep_alive = True

        if self.hover_desktop_sliver and not self.desktop_peek_vids and not self.desktop_locked_vids:
            if (now - self.desktop_sliver_start_t) >= DWELL_DESKTOP_SEC:
                self.start_desktop_peek()
            else:
                keep_alive = True

        # Dock stays strictly visible while Peek is active, pointer is inside, or menu is open
        want_show = (
            (not self.dock_blocked)
            or self.manual_force_show
            or self.pointer_inside
            or self.menu_open
            or (self.peek_key is not None)
            or (now < self.peek_bar_until)
        )
        if self.dock_blocked and (now < self.peek_bar_until):
            keep_alive = True

        was_hidden = self.hide_spring.val >= 0.88
        self.hide_spring.stiffness = 380.0 if want_show else 240.0
        if self.hide_spring.step(0.0 if want_show else 1.0, dt):
            changed = True
        now_hidden = self.hide_spring.val >= 0.88
        if was_hidden != now_hidden:
            self.update_input_region()

        peek_open = self.peek_key is not None
        self.peek_alpha.stiffness = 440.0 if peek_open else 680.0
        self.peek_alpha.damping = 34.0 if peek_open else 42.0
        if self.peek_alpha.step(1.0 if peek_open else 0.0, dt):
            changed = True
        if peek_open and self.peek_anchor_x.step(self.peek_target_x, dt):
            changed = True

        for idx, it in enumerate(self.items):
            st = self.get_anim(it["key"])
            is_hover = (idx == self.hover_idx)
            is_press = (idx == self.pressed_idx)

            bounce_lift = 0.0
            launching = st["launch_t"] > 0.0 and (now - st["launch_t"]) < 6.0
            if launching:
                phase = (now - st["launch_t"]) * 5.6
                bounce_lift = -abs(math.sin(phase)) * 6.5
                keep_alive = True
                changed = True
            elif st["launch_t"] > 0.0:
                st["launch_t"] = 0.0

            if st["ripple"] > 0.005:
                st["ripple"] = max(0.0, st["ripple"] - dt * 4.2)
                changed = True

            t_scale = 0.85 if is_press else (1.14 if is_hover else 1.0)
            t_lift = 1.8 if is_press else ((-4.5 if is_hover else 0.0) + bounce_lift)
            t_hover = 1.0 if (is_hover or is_press) else 0.0
            t_pill = 18.0 if it["active"] else (7.0 if (it["open"] or launching) else 0.0)

            for field, target in (("scale", t_scale), ("lift", t_lift), ("hover", t_hover), ("pill", t_pill)):
                if st[field].step(target, dt):
                    changed = True

        if changed:
            self.area.queue_draw()

        if not changed and not keep_alive:
            self.anim_timer_id = None
            return False
        return True

    def on_draw(self, widget, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0, 0, 0, 0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        hp = max(0.0, min(1.0, self.hide_spring.val))
        if hp >= 0.995:
            return False

        pill_x, pill_y, pill_w, pill_h, sep_x, rects, desk_rect = self.compute_layout()
        vis_alpha = max(0.0, 1.0 - hp)
        p = self.pal
        is_light = p["is_light"]
        op = p["opacity"]
        rad = float(p["radius"])
        ar, ag, ab = p["accent_rgb"]
        gr, gg, gb = p["glass_rgb"]
        br, bg, bb = p["border_rgb"]
        fr, fg, fb = p["fg_rgb"]
        now = time.monotonic()

        # Ambient drop shadow + glass pill
        rounded_rect(cr, pill_x, pill_y + 3, pill_w, pill_h, rad)
        cr.set_source_rgba(0.0, 0.0, 0.0, (0.20 if is_light else 0.38) * vis_alpha)
        cr.fill()

        rounded_rect(cr, pill_x, pill_y, pill_w, pill_h, rad)
        cr.set_source_rgba(gr, gg, gb, op * vis_alpha)
        cr.fill_preserve()

        cr.set_line_width(1.0)
        cr.set_source_rgba(br, bg, bb, 0.14 * vis_alpha)
        cr.stroke()

        if sep_x is not None:
            cr.set_line_width(1.0)
            cr.set_source_rgba(br, bg, bb, 0.16 * vis_alpha)
            cr.move_to(sep_x, pill_y + 14)
            cr.line_to(sep_x, pill_y + pill_h - 14)
            cr.stroke()

        for idx, it in enumerate(self.items):
            rx, ry, rw, rh = rects[idx]
            st = self.get_anim(it["key"])
            cx = rx + rw / 2.0
            cy = ry + rh / 2.0 - 2.0

            tile_a = max(st["hover"].val * 0.16, 0.11 if it["active"] else 0.0)
            if tile_a > 0.005:
                rounded_rect(cr, rx + 4, ry + 6, rw - 8, rh - 12, 11.0)
                if it["active"]:
                    cr.set_source_rgba(ar, ag, ab, (tile_a + 0.06) * vis_alpha)
                else:
                    cr.set_source_rgba(br, bg, bb, tile_a * vis_alpha)
                cr.fill()

            if st["ripple"] > 0.01:
                rp = 1.0 - st["ripple"]
                cr.set_line_width(1.5)
                cr.set_source_rgba(ar, ag, ab, st["ripple"] * 0.55 * vis_alpha)
                cr.arc(cx, cy, 10.0 + rp * 16.0, 0, 2 * math.pi)
                cr.stroke()

            pb = self.get_pixbuf(it.get("icon", ""), it.get("app_key", it["key"]))
            if pb is not None:
                cr.save()
                cr.translate(cx, cy + st["lift"].val)
                sc = max(0.5, st["scale"].val)
                cr.scale(sc, sc)
                iw, ih = pb.get_width(), pb.get_height()
                s = BASE_ICON / float(max(iw, ih, 1))
                cr.scale(s, s)
                Gdk.cairo_set_source_pixbuf(cr, pb, -iw / 2.0, -ih / 2.0)
                cr.get_source().set_filter(cairo.FILTER_BEST)
                cr.paint_with_alpha((0.70 if it["minimized"] else 1.0) * vis_alpha)
                cr.restore()

            pw = st["pill"].val
            if pw > 1.2:
                launching = st["launch_t"] > 0.0 and (now - st["launch_t"]) < 6.0
                pulse = (0.55 + 0.45 * math.sin((now - st["launch_t"]) * 9.0)) if launching else 1.0
                px = cx - pw / 2.0
                py = ry + rh - 6.5
                rounded_rect(cr, px, py, pw, 3.0, 1.5)
                if it["active"] or launching:
                    cr.set_source_rgba(ar, ag, ab, 0.96 * pulse * vis_alpha)
                else:
                    cr.set_source_rgba(fr, fg, fb, 0.48 * vis_alpha)
                cr.fill()

        # Desktop Peek sliver
        dx, dy, dw, dh = desk_rect
        cr.set_line_width(1.0)
        cr.set_source_rgba(br, bg, bb, 0.14 * vis_alpha)
        cr.move_to(dx - 1, pill_y + 15)
        cr.line_to(dx - 1, pill_y + pill_h - 15)
        cr.stroke()

        rounded_rect(cr, dx + 4, dy + 8, 5, dh - 16, 2.5)
        if self.hover_desktop_sliver or self.desktop_locked_vids:
            cr.set_source_rgba(ar, ag, ab, 0.90 * vis_alpha)
        else:
            cr.set_source_rgba(br, bg, bb, 0.24 * vis_alpha)
        cr.fill()

        # Calm Taskbar Peek cards
        peek = self.compute_peek_layout()
        if peek is not None and hp < 0.25:
            px, py, pw, ph = peek["rect"]
            pa = peek["alpha"] * vis_alpha
            pit = peek["item"]

            rounded_rect(cr, px, py + 4, pw, ph, 14.0)
            cr.set_source_rgba(0.0, 0.0, 0.0, (0.22 if is_light else 0.44) * pa)
            cr.fill()

            rounded_rect(cr, px, py, pw, ph, 14.0)
            cr.set_source_rgba(gr, gg, gb, 0.96 * pa)
            cr.fill_preserve()
            cr.set_line_width(1.0)
            cr.set_source_rgba(br, bg, bb, 0.15 * pa)
            cr.stroke()

            pb_small = self.get_pixbuf(pit.get("icon", ""), pit.get("app_key", pit["key"]))
            for cidx, card in enumerate(peek["cards"]):
                cx, cy, cw, ch = card["rect"]
                v = card["view"]
                is_chover = (cidx == self.peek_hover_card)
                is_clhover = (cidx == self.peek_hover_close)
                is_vact = bool(v.get("activated") and not v.get("minimized"))
                is_vmin = bool(v.get("minimized"))

                rounded_rect(cr, cx, cy, cw, ch, 10.0)
                if is_chover:
                    cr.set_source_rgba(ar, ag, ab, 0.18 * pa)
                else:
                    cr.set_source_rgba(br, bg, bb, 0.06 * pa)
                cr.fill_preserve()
                cr.set_line_width(1.0)
                if is_chover or is_vact:
                    cr.set_source_rgba(ar, ag, ab, (0.68 if is_chover else 0.36) * pa)
                else:
                    cr.set_source_rgba(br, bg, bb, 0.11 * pa)
                cr.stroke()

                if pb_small is not None:
                    cr.save()
                    cr.translate(cx + 15, cy + 15)
                    iw, ih = pb_small.get_width(), pb_small.get_height()
                    s = 14.0 / float(max(iw, ih, 1))
                    cr.scale(s, s)
                    Gdk.cairo_set_source_pixbuf(cr, pb_small, -iw / 2.0, -ih / 2.0)
                    cr.paint_with_alpha(pa)
                    cr.restore()

                title_txt = (v.get("title") or pit["name"]).strip()
                if len(title_txt) > 21:
                    title_txt = title_txt[:20] + "…"
                layout = PangoCairo.create_layout(cr)
                layout.set_font_description(Pango.FontDescription("Inter Medium 8.8"))
                layout.set_text(title_txt, -1)
                cr.move_to(cx + 27, cy + 8)
                cr.set_source_rgba(fr, fg, fb, 0.94 * pa)
                PangoCairo.show_layout(cr, layout)

                clx, cly, clw, clh = card["close_rect"]
                if is_clhover:
                    rounded_rect(cr, clx, cly, clw, clh, 6.0)
                    cr.set_source_rgba(0.88, 0.24, 0.26, 0.88 * pa)
                    cr.fill()
                cr.set_line_width(1.4)
                if is_clhover:
                    cr.set_source_rgba(1.0, 1.0, 1.0, 0.98 * pa)
                else:
                    cr.set_source_rgba(fr, fg, fb, 0.55 * pa)
                cr.move_to(clx + 5.5, cly + 5.5)
                cr.line_to(clx + clw - 5.5, cly + clh - 5.5)
                cr.move_to(clx + clw - 5.5, cly + 5.5)
                cr.line_to(clx + 5.5, cly + clh - 5.5)
                cr.stroke()

                mx, my, mw, mh = cx + 10, cy + 30, cw - 20, ch - 38
                rounded_rect(cr, mx, my, mw, mh, 6.0)
                if is_light:
                    cr.set_source_rgba(0.12, 0.16, 0.22, 0.08 * pa)
                else:
                    cr.set_source_rgba(0.03, 0.045, 0.068, 0.65 * pa)
                cr.fill_preserve()
                cr.set_line_width(1.0)
                cr.set_source_rgba(br, bg, bb, 0.10 * pa)
                cr.stroke()

                rounded_rect(cr, mx + 1, my + 1, mw - 2, 10, 5.0)
                cr.set_source_rgba(ar, ag, ab, (0.30 if is_vact else 0.14) * pa)
                cr.fill()

                status = "Active" if is_vact else ("Minimized" if is_vmin else "Open")
                if is_chover:
                    status = "Click to switch" if not is_vmin else "Click to restore"
                slay = PangoCairo.create_layout(cr)
                slay.set_font_description(Pango.FontDescription("Inter 8"))
                slay.set_text(status, -1)
                stw, sth = slay.get_pixel_size()
                cr.move_to(mx + (mw - stw) / 2.0, my + 15 + (mh - 15 - sth) / 2.0)
                cr.set_source_rgba(fr, fg, fb, (0.94 if is_chover else 0.65) * pa)
                PangoCairo.show_layout(cr, slay)

        elif hp < 0.2 and (self.hover_desktop_sliver or (0 <= self.hover_idx < len(self.items))):
            if self.hover_desktop_sliver:
                tip_txt = "Show Desktop (Hover to Peek)"
                cx = dx + dw / 2.0
                ry = pill_y
            else:
                it = self.items[self.hover_idx]
                rx, ry, rw, _ = rects[self.hover_idx]
                cx = rx + rw / 2.0
                tip_txt = it["tip"]

            layout = PangoCairo.create_layout(cr)
            layout.set_font_description(Pango.FontDescription("Inter 9.5"))
            layout.set_text(tip_txt, -1)
            tw, th = layout.get_pixel_size()
            box_w, box_h = tw + 18, th + 10
            win_w = widget.get_allocated_width()
            tx = max(6.0, min(win_w - box_w - 6.0, cx - box_w / 2.0))
            ty = ry - box_h - 8.0

            rounded_rect(cr, tx, ty, box_w, box_h, 8.0)
            cr.set_source_rgba(gr, gg, gb, 0.95 * vis_alpha)
            cr.fill_preserve()
            cr.set_line_width(1.0)
            cr.set_source_rgba(br, bg, bb, 0.15 * vis_alpha)
            cr.stroke()

            cr.move_to(tx + 9.0, ty + 5.0)
            cr.set_source_rgba(fr, fg, fb, 0.95 * vis_alpha)
            PangoCairo.show_layout(cr, layout)

        return False


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = RefractionDock()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-dock.py

# Top Island controller: SIGHUP live reload (fixes Studio flock bug) + 150ms hysteresis
cat << 'EOF' > /usr/local/lib/refraction/refraction-autohide.py
#!/usr/bin/env python3
import fcntl
import glob
import json
import os
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell

CFG = os.path.expanduser("~/.config/waybar")
LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-top-autohide.lock")
TOP_GUARD_PX = 56
TOP_PILL_HALF_W = 265


def find_wayfire_socket():
    sock = os.environ.get("WAYFIRE_SOCKET", "")
    if sock and os.path.exists(sock):
        return sock
    uid = os.getuid()
    for pat in (f"/run/user/{uid}/wayfire-wayland-*.socket", "/tmp/wayfire-wayland-*.socket"):
        m = sorted(glob.glob(pat))
        if m:
            return m[-1]
    return ""


def recv_exact(s, n):
    chunks, got = [], 0
    while got < n:
        c = s.recv(n - got)
        if not c:
            return None
        chunks.append(c)
        got += len(c)
    return b"".join(chunks)


def query_top_blocked(sw, sh):
    sock_path = find_wayfire_socket()
    if not sock_path:
        return False
    s = None
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.3)
        s.connect(sock_path)
        payload = json.dumps({"method": "window-rules/list-views"}).encode("utf-8")
        s.sendall(struct.pack("<I", len(payload)) + payload)
        hdr = recv_exact(s, 4)
        if not hdr:
            return False
        length = struct.unpack("<I", hdr)[0]
        raw = recv_exact(s, length)
        if not raw:
            return False
        views = json.loads(raw.decode("utf-8"))
        if not isinstance(views, list):
            return False

        center_left = (sw / 2.0) - TOP_PILL_HALF_W
        center_right = (sw / 2.0) + TOP_PILL_HALF_W

        for v in views:
            if not v.get("mapped") or v.get("minimized"):
                continue
            vtype = v.get("type", "")
            vlayer = v.get("layer", "")
            if vtype and vtype != "toplevel":
                continue
            if vlayer and vlayer not in ("workspace", ""):
                continue
            if v.get("fullscreen") or v.get("tiled-edges", 0) == 15:
                return True
            vg = v.get("geometry") or v.get("bbox") or {}
            vx, vy = vg.get("x", 0), vg.get("y", 0)
            vw, vh = vg.get("width", 0), vg.get("height", 0)
            if vw <= 0 or vh <= 0:
                continue
            if vw >= int(sw * 0.90) and vh >= int(sh * 0.85):
                return True
            if vy < TOP_GUARD_PX and (vy + vh) > 0:
                if (vx + vw) > center_left and vx < center_right:
                    return True
        return False
    except Exception:
        return False
    finally:
        if s is not None:
            try:
                s.close()
            except Exception:
                pass


class EdgeSensor(Gtk.Window):
    def __init__(self, width_px, callback):
        super().__init__()
        self.set_app_paintable(True)
        self.set_decorated(False)
        self.set_size_request(width_px, 3)
        self.add_events(Gdk.EventMask.ENTER_NOTIFY_MASK)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.TOP)
        GtkLayerShell.set_exclusive_zone(self, 0)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.TOP, True)
        GtkLayerShell.set_namespace(self, "refraction-top-edge")

        provider = Gtk.CssProvider()
        provider.load_from_data(b"window { background-color: rgba(0, 0, 0, 0.01); }")
        self.get_style_context().add_provider(provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        self.connect("enter-notify-event", lambda w, e: (callback(), False)[1])
        self.show_all()


class TopBarController:
    def __init__(self):
        self.top_proc = None
        self.spawn_at = 0.0
        self.visible = True
        self.reload_bar()

        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.peek_until = 0.0
        self.manual_force_show = False
        self.blocked = False
        self.pending_blocked = False
        self.pending_since = 0.0

        self.top_sensor = EdgeSensor(260, self.peek_top)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.reload_bar))
        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.fallback_poll_loop, daemon=True).start()
        GLib.timeout_add(160, self.apply_visibility)

    def reload_bar(self):
        if self.top_proc is not None and self.top_proc.poll() is None:
            try:
                self.top_proc.terminate()
                self.top_proc.wait(timeout=0.5)
            except Exception:
                pass
        subprocess.run(["pkill", "-x", "waybar"], stderr=subprocess.DEVNULL)
        self.top_proc = subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, "top-config.jsonc"), "-s", os.path.join(CFG, "top-style.css")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        self.spawn_at = time.monotonic()
        self.visible = True
        return False

    def refresh_state_now(self):
        b = query_top_blocked(self.sw, self.sh)
        now = time.monotonic()
        if b != self.pending_blocked:
            self.pending_blocked = b
            self.pending_since = now

    def event_watch_loop(self):
        while True:
            sock_path = find_wayfire_socket()
            if not sock_path:
                time.sleep(1.0)
                continue
            s = None
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(sock_path)
                payload = json.dumps({"method": "window-rules/events/watch"}).encode("utf-8")
                s.sendall(struct.pack("<I", len(payload)) + payload)
                self.refresh_state_now()
                while True:
                    hdr = recv_exact(s, 4)
                    if not hdr:
                        break
                    length = struct.unpack("<I", hdr)[0]
                    if not recv_exact(s, length):
                        break
                    self.refresh_state_now()
            except Exception:
                time.sleep(1.0)
            finally:
                if s is not None:
                    try:
                        s.close()
                    except Exception:
                        pass

    def fallback_poll_loop(self):
        while True:
            time.sleep(3.0)
            self.refresh_state_now()

    def set_visible(self, show):
        now = time.monotonic()
        if self.top_proc is None or self.top_proc.poll() is not None:
            self.reload_bar()
            return
        if (now - self.spawn_at) < 1.1:
            return
        if self.visible == show:
            return
        try:
            os.kill(self.top_proc.pid, signal.SIGUSR2 if show else signal.SIGUSR1)
            self.visible = show
        except Exception:
            pass

    def peek_top(self):
        self.peek_until = time.monotonic() + 2.8
        self.set_visible(True)

    def on_manual_toggle(self):
        self.manual_force_show = not self.manual_force_show
        self.apply_visibility()
        return False

    def apply_visibility(self):
        now = time.monotonic()
        # 140ms hysteresis prevents strobing while dragging floating windows near the top edge
        if self.pending_blocked != self.blocked and (now - self.pending_since) >= 0.14:
            self.blocked = self.pending_blocked
        show = (not self.blocked) or self.manual_force_show or (now < self.peek_until)
        self.set_visible(show)
        return True


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    ctl = TopBarController()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-autohide.py

# Patch Start Menu: fix 260ms double-toggle race on Start button click
python3 - << 'PYEOF'
import os

p = "/usr/local/lib/refraction/refraction-launcher.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "import time" not in src:
        src = src.replace("import threading", "import threading\nimport time", 1)
    if "self.last_closed_at" not in src:
        src = src.replace(
            "        self.win = None\n        self.start_socket_server()",
            "        self.win = None\n        self.last_closed_at = 0.0\n        self.start_socket_server()",
            1,
        )
        src = src.replace(
            "    def close_window(self):\n        if self.win is not None:\n            w = self.win\n            self.win = None\n            w.destroy()",
            "    def close_window(self):\n        if self.win is not None:\n            self.last_closed_at = time.monotonic()\n            w = self.win\n            self.win = None\n            w.destroy()",
            1,
        )
        src = src.replace(
            "    def toggle(self):\n        if self.win is not None:\n            self.win.start_close()\n        else:\n            self.open_window()\n        return False",
            "    def toggle(self):\n        if self.win is not None:\n            self.last_closed_at = time.monotonic()\n            self.win.start_close()\n        elif (time.monotonic() - self.last_closed_at) > 0.26:\n            self.open_window()\n        return False",
            1,
        )
        with open(p, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# Theme-aware OSD HUD (Dark & Light mode + live SIGHUP reload)
cat << 'EOF' > /usr/local/lib/refraction/refraction-osd.py
#!/usr/bin/env python3
import fcntl
import json
import math
import os
import signal
import socket
import sys
import threading
import time
import cairo
import gi

SOCK_PATH = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-osd.sock")
LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-osd.lock")

if len(sys.argv) >= 3 and sys.argv[1] == "--show":
    payload = json.dumps({
        "kind": sys.argv[2],
        "pct": int(float(sys.argv[3])) if len(sys.argv) > 3 else 0,
        "muted": (len(sys.argv) > 4 and sys.argv[4] == "1"),
    }).encode("utf-8")
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.2)
        s.connect(SOCK_PATH)
        s.sendall(payload)
        s.close()
    except Exception:
        pass
    sys.exit(0)

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell, Pango, PangoCairo


def rounded_rect(cr, x, y, w, h, r):
    r = max(0.0, min(r, w / 2.0, h / 2.0))
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2.0, 0.0)
    cr.arc(x + w - r, y + h - r, r, 0.0, math.pi / 2.0)
    cr.arc(x + r, y + h - r, r, math.pi / 2.0, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    cr.close_path()


class OSDWindow(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.pal = refraction_theme.get_palette()
        self.kind = "volume"
        self.target_pct = 50.0
        self.cur_pct = 50.0
        self.muted = False
        self.alpha = 0.0
        self.hide_at = 0.0
        self.timer_id = None

        self.set_title("refraction-osd")
        self.set_app_paintable(True)
        self.set_decorated(False)
        self.set_size_request(248, 52)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_exclusive_zone(self, 0)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.BOTTOM, True)
        GtkLayerShell.set_margin(self, GtkLayerShell.Edge.BOTTOM, 84)
        GtkLayerShell.set_namespace(self, "refraction-osd")

        self.area = Gtk.DrawingArea()
        self.area.connect("draw", self.on_draw)
        self.add(self.area)

        self.show_all()
        GLib.idle_add(self.make_click_through)
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.reload_theme))
        self.start_server()

    def reload_theme(self):
        self.pal = refraction_theme.get_palette()
        self.area.queue_draw()
        return False

    def make_click_through(self):
        gw = self.get_window()
        if gw is not None:
            gw.input_shape_combine_region(cairo.Region(), 0, 0)
        return False

    def start_server(self):
        try:
            if os.path.exists(SOCK_PATH):
                os.unlink(SOCK_PATH)
        except Exception:
            pass
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(SOCK_PATH)
        srv.listen(8)

        def serve():
            while True:
                try:
                    conn, _ = srv.accept()
                    data = conn.recv(256)
                    conn.close()
                    if data:
                        msg = json.loads(data.decode("utf-8"))
                        GLib.idle_add(self.on_trigger, msg)
                except Exception:
                    pass

        threading.Thread(target=serve, daemon=True).start()

    def on_trigger(self, msg):
        self.kind = msg.get("kind", "volume")
        self.target_pct = max(0.0, min(100.0, float(msg.get("pct", 0))))
        self.muted = bool(msg.get("muted", False))
        if self.alpha < 0.05:
            self.cur_pct = self.target_pct
        self.hide_at = time.monotonic() + 1.35
        if self.timer_id is None:
            self.timer_id = GLib.timeout_add(16, self.on_tick)
        return False

    def on_tick(self):
        now = time.monotonic()
        want = 1.0 if now < self.hide_at else 0.0
        speed = 0.28 if want > self.alpha else 0.18
        self.alpha += (want - self.alpha) * speed
        self.cur_pct += (self.target_pct - self.cur_pct) * 0.34

        if abs(want - self.alpha) < 0.008 and want == 0.0:
            self.alpha = 0.0
            self.area.queue_draw()
            self.timer_id = None
            return False

        self.area.queue_draw()
        return True

    def on_draw(self, widget, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0, 0, 0, 0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        if self.alpha <= 0.005:
            return False

        w, h = widget.get_allocated_width(), widget.get_allocated_height()
        a = self.alpha
        y_off = (1.0 - a) * 6.0
        p = self.pal
        gr, gg, gb = p["glass_rgb"]
        br, bg, bb = p["border_rgb"]
        fr, fg, fb = p["fg_rgb"]
        ar, ag, ab = p["accent_rgb"]

        rounded_rect(cr, 4, 4 + y_off, w - 8, h - 8, 14.0)
        cr.set_source_rgba(gr, gg, gb, 0.95 * a)
        cr.fill_preserve()
        cr.set_line_width(1.0)
        cr.set_source_rgba(br, bg, bb, 0.15 * a)
        cr.stroke()

        glyph = "☀" if self.kind == "brightness" else ("🔇" if (self.muted or self.target_pct <= 0) else "🔊")
        lay = PangoCairo.create_layout(cr)
        lay.set_font_description(Pango.FontDescription("Inter 12"))
        lay.set_text(glyph, -1)
        cr.move_to(16, 15 + y_off)
        cr.set_source_rgba(fr, fg, fb, 0.95 * a)
        PangoCairo.show_layout(cr, lay)

        bx, by, bw, bh = 46.0, 23.0 + y_off, 146.0, 6.0
        rounded_rect(cr, bx, by, bw, bh, 3.0)
        cr.set_source_rgba(br, bg, bb, 0.14 * a)
        cr.fill()

        fill_w = max(0.0, bw * (0.0 if self.muted else (self.cur_pct / 100.0)))
        if fill_w > 2.0:
            rounded_rect(cr, bx, by, fill_w, bh, 3.0)
            cr.set_source_rgba(ar, ag, ab, 0.96 * a)
            cr.fill()

        txt = "Mute" if self.muted else f"{int(round(self.target_pct))}%"
        tlay = PangoCairo.create_layout(cr)
        tlay.set_font_description(Pango.FontDescription("Inter Medium 9.5"))
        tlay.set_text(txt, -1)
        cr.move_to(202, 18 + y_off)
        cr.set_source_rgba(fr, fg, fb, 0.90 * a)
        PangoCairo.show_layout(cr, tlay)
        return False


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = OSDWindow()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-osd.py

# ------------------------------------------------------------------------------
# 4. Layer 4: Desktop Right-Click Context Menu + Frosted Win+Tab Window Overview
# ------------------------------------------------------------------------------
echo "==> [4/6] Installing Desktop Right-Click Menu & Win+Tab Window Overview..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-desktop-menu.py
#!/usr/bin/env python3
import fcntl
import os
import signal
import subprocess
import sys
import gi

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell

LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-desktop-menu.lock")


class DesktopMenuSurface(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.set_title("refraction-desktop-menu")
        self.set_app_paintable(True)
        self.set_decorated(False)
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)

        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.BACKGROUND)
        GtkLayerShell.set_exclusive_zone(self, -1)
        for edge in (
            GtkLayerShell.Edge.TOP,
            GtkLayerShell.Edge.BOTTOM,
            GtkLayerShell.Edge.LEFT,
            GtkLayerShell.Edge.RIGHT,
        ):
            GtkLayerShell.set_anchor(self, edge, True)
        GtkLayerShell.set_namespace(self, "refraction-desktop-menu")

        self.css_provider = Gtk.CssProvider()
        self.apply_css()
        self.connect("button-press-event", self.on_click)
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.apply_css))
        self.show_all()

    def apply_css(self):
        p = refraction_theme.get_palette()
        css = f"""
        window {{ background-color: rgba(0, 0, 0, 0.0); }}
        menu {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: 13px;
            padding: 6px;
            color: {p['fg']};
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
        }}
        menuitem {{ border-radius: 8px; padding: 7px 14px; color: {p['fg']}; }}
        menuitem:hover {{ background-color: {p['card_hover_css']}; }}
        separator {{ background: {p['border_css']}; margin: 4px 8px; }}
        """
        self.css_provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), self.css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
        return False

    def create_desktop_folder(self, _):
        desk = os.path.expanduser("~/Desktop")
        os.makedirs(desk, exist_ok=True)
        name = "New Folder"
        idx = 1
        target = os.path.join(desk, name)
        while os.path.exists(target):
            idx += 1
            target = os.path.join(desk, f"{name} ({idx})")
        os.makedirs(target, exist_ok=True)
        subprocess.Popen(["thunar", desk], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

    def spawn(self, cmd):
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

    def on_click(self, widget, event):
        if event.button != 3:
            return False
        menu = Gtk.Menu()
        entries = [
            ("Personalize & Wallpaper", lambda m: self.spawn(["/usr/local/bin/refraction-studio"])),
            ("Open Files", lambda m: self.spawn(["thunar"])),
            ("New Folder on Desktop", self.create_desktop_folder),
            None,
            ("Snip Screen", lambda m: self.spawn(["bash", "-c", "sleep 0.2 && /usr/local/bin/refraction-screenshot area"])),
            ("Open Terminal", lambda m: self.spawn(["foot"])),
            ("Check for Updates", lambda m: self.spawn(["/usr/local/bin/refraction-update"])),
            None,
            ("Lock Screen", lambda m: self.spawn(["/usr/local/bin/refraction-lock"])),
        ]
        for entry in entries:
            if entry is None:
                menu.append(Gtk.SeparatorMenuItem())
            else:
                mi = Gtk.MenuItem(label=entry[0])
                mi.connect("activate", entry[1])
                menu.append(mi)
        menu.show_all()
        menu.popup_at_pointer(event)
        return True


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = DesktopMenuSurface()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-desktop-menu.py

cat << 'EOF' > /usr/local/lib/refraction/refraction-taskview.py
#!/usr/bin/env python3
import fcntl
import glob
import json
import os
import socket
import struct
import sys
import threading
import gi

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell

LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-taskview.lock")


def find_socket():
    sock = os.environ.get("WAYFIRE_SOCKET", "")
    if sock and os.path.exists(sock):
        return sock
    uid = os.getuid()
    for pat in (f"/run/user/{uid}/wayfire-wayland-*.socket", "/tmp/wayfire-wayland-*.socket"):
        m = sorted(glob.glob(pat))
        if m:
            return m[-1]
    return ""


def wf_call(method, data=None):
    sock_path = find_socket()
    if not sock_path:
        return None
    s = None
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.35)
        s.connect(sock_path)
        req = {"method": method}
        if data is not None:
            req["data"] = data
        payload = json.dumps(req).encode("utf-8")
        s.sendall(struct.pack("<I", len(payload)) + payload)
        hdr = s.recv(4)
        if len(hdr) < 4:
            return None
        length = struct.unpack("<I", hdr)[0]
        chunks, got = [], 0
        while got < length:
            c = s.recv(min(65536, length - got))
            if not c:
                break
            chunks.append(c)
            got += len(c)
        return json.loads(b"".join(chunks).decode("utf-8"))
    except Exception:
        return None
    finally:
        if s is not None:
            try:
                s.close()
            except Exception:
                pass


class TaskViewWindow(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.pal = refraction_theme.get_palette()
        self.set_title("refraction-taskview")
        self.set_app_paintable(True)
        self.set_decorated(False)
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)

        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_exclusive_zone(self, -1)
        for edge in (
            GtkLayerShell.Edge.TOP,
            GtkLayerShell.Edge.BOTTOM,
            GtkLayerShell.Edge.LEFT,
            GtkLayerShell.Edge.RIGHT,
        ):
            GtkLayerShell.set_anchor(self, edge, True)
        GtkLayerShell.set_namespace(self, "refraction-taskview")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        self.apply_css()

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.set_halign(Gtk.Align.CENTER)
        outer.set_valign(Gtk.Align.CENTER)
        self.add(outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.card.set_size_request(620, 360)
        self.card.get_style_context().add_class("tv-card")
        outer.pack_start(self.card, False, False, 0)

        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        title = Gtk.Label(label="Open Windows")
        title.set_xalign(0)
        title.get_style_context().add_class("tv-title")
        hdr.pack_start(title, True, True, 0)

        hint = Gtk.Label(label="Click to switch • Esc to close")
        hint.get_style_context().add_class("tv-sub")
        hdr.pack_end(hint, False, False, 0)
        self.card.pack_start(hdr, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_vexpand(True)
        self.card.pack_start(scroll, True, True, 0)

        self.flow = Gtk.FlowBox()
        self.flow.set_valign(Gtk.Align.START)
        self.flow.set_max_children_per_line(3)
        self.flow.set_min_children_per_line(3)
        self.flow.set_selection_mode(Gtk.SelectionMode.NONE)
        self.flow.set_row_spacing(10)
        self.flow.set_column_spacing(10)
        scroll.add(self.flow)

        self.populate()
        self.connect("button-press-event", self.on_bg_click)
        self.connect("key-press-event", self.on_key)
        self.show_all()

    def apply_css(self):
        p = self.pal
        provider = Gtk.CssProvider()
        css = f"""
        window {{ background-color: rgba(8, 12, 18, 0.34); }}
        .tv-card {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: {p['radius']}px;
            padding: 20px;
            box-shadow: 0 24px 60px rgba(0, 0, 0, 0.60);
        }}
        .tv-title {{ font-family: "Inter", sans-serif; font-size: 16px; font-weight: 600; color: {p['fg']}; }}
        .tv-sub {{ font-family: "Inter", sans-serif; font-size: 12px; color: {p['sub']}; }}
        .tv-tile {{
            background: {p['card_css']};
            border: 1px solid {p['border_css']};
            border-radius: 12px;
            padding: 12px;
            box-shadow: none;
            transition: all 120ms ease;
        }}
        .tv-tile:hover {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        .tv-tile-active {{ border-color: {p['accent']}; }}
        .tv-win-name {{ font-family: "Inter", sans-serif; font-size: 12.5px; font-weight: 500; color: {p['fg']}; }}
        .tv-win-state {{ font-family: "Inter", sans-serif; font-size: 11px; color: {p['sub']}; }}
        .tv-close {{
            background: transparent;
            color: {p['sub']};
            border: none;
            border-radius: 6px;
            padding: 2px 7px;
            box-shadow: none;
            font-size: 12px;
        }}
        .tv-close:hover {{ background: rgba(220, 38, 38, 0.80); color: #ffffff; }}
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def populate(self):
        for c in self.flow.get_children():
            self.flow.remove(c)
        views = wf_call("window-rules/list-views") or []
        shown = [
            v for v in views
            if v.get("mapped")
            and (not v.get("type") or v.get("type") == "toplevel")
            and (not v.get("layer") or v.get("layer") == "workspace")
        ]
        if not shown:
            lbl = Gtk.Label(label="No open windows")
            lbl.get_style_context().add_class("tv-sub")
            self.flow.add(lbl)
            self.flow.show_all()
            return

        for v in shown:
            vid = v.get("id")
            title = (v.get("title") or v.get("app-id") or "Window").strip()
            state = "Active" if (v.get("activated") and not v.get("minimized")) else ("Minimized" if v.get("minimized") else "Open")

            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
            box.set_size_request(175, 76)
            box.get_style_context().add_class("tv-tile")
            if state == "Active":
                box.get_style_context().add_class("tv-tile-active")

            top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
            btn_switch = Gtk.Button(label=title[:20] + ("…" if len(title) > 20 else ""))
            btn_switch.set_relief(Gtk.ReliefStyle.NONE)
            btn_switch.get_style_context().add_class("tv-win-name")
            btn_switch.connect("clicked", self.on_focus, vid, bool(v.get("minimized")))
            top.pack_start(btn_switch, True, True, 0)

            btn_close = Gtk.Button(label="×")
            btn_close.get_style_context().add_class("tv-close")
            btn_close.connect("clicked", self.on_close_win, vid)
            top.pack_end(btn_close, False, False, 0)

            box.pack_start(top, False, False, 0)
            st_lbl = Gtk.Label(label=state)
            st_lbl.set_xalign(0)
            st_lbl.get_style_context().add_class("tv-win-state")
            box.pack_end(st_lbl, False, False, 0)
            self.flow.add(box)
        self.flow.show_all()

    def on_focus(self, btn, vid, is_min):
        def w():
            if is_min:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
            wf_call("window-rules/focus-view", {"id": vid})
        threading.Thread(target=w, daemon=True).start()
        Gtk.main_quit()

    def on_close_win(self, btn, vid):
        wf_call("window-rules/close-view", {"id": vid})
        GLib.timeout_add(120, lambda: (self.populate(), False)[1])

    def on_bg_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            alloc = self.card.get_allocation()
            if not (cx <= event.x <= cx + alloc.width and cy <= event.y <= cy + alloc.height):
                Gtk.main_quit()
                return True
        return False

    def on_key(self, widget, event):
        if event.keyval in (Gdk.KEY_Escape, Gdk.KEY_Tab):
            Gtk.main_quit()
            return True
        return False


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = TaskViewWindow()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-taskview.py

cat << 'EOF' > /usr/local/bin/refraction-taskview
#!/bin/bash
if pgrep -f "refraction-taskview.py" >/dev/null 2>&1; then
  pkill -f "refraction-taskview.py"
  exit 0
fi
exec /usr/local/lib/refraction/refraction-taskview.py
EOF
chmod +x /usr/local/bin/refraction-taskview

# ------------------------------------------------------------------------------
# 5. Layer 5: Self-Healing systemd --user Supervision + Restored Idle/Night Light
# ------------------------------------------------------------------------------
echo "==> [5/6] Setting up self-healing systemd --user shell supervision..."

cat << 'EOF' > /usr/local/bin/refraction-start-nightlight
#!/bin/bash
pkill -x wlsunset 2>/dev/null || true
TEMP=$(python3 - << 'PYEOF'
import json, os
p = os.path.expanduser("~/.config/refraction/theme.json")
if os.path.exists(p):
    try:
        d = json.load(open(p, encoding="utf-8"))
        if d.get("night_light"):
            print(int(d.get("night_temp", 4200)))
    except Exception:
        pass
PYEOF
)
if [ -n "$TEMP" ]; then
  exec wlsunset -T 6500 -t "$TEMP"
fi
EOF
chmod +x /usr/local/bin/refraction-start-nightlight

cat << 'EOF' > /etc/systemd/user/refraction-session.target
[Unit]
Description=Refraction OS Desktop Shell Target
BindsTo=graphical-session.target
Wants=refraction-dock.service refraction-topbar.service refraction-launcher.service refraction-osd.service refraction-swaync.service refraction-clock.service refraction-focus.service refraction-desktop-menu.service refraction-thunar.service refraction-polkit.service refraction-idle.service
EOF

cat << 'EOF' > /etc/systemd/user/refraction-dock.service
[Unit]
Description=Refraction OS 60 FPS Taskbar & Dock
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/bin/bash -c 'renice -n -5 $$ >/dev/null 2>&1 || true; exec /usr/local/lib/refraction/refraction-dock.py'
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-topbar.service
[Unit]
Description=Refraction OS Top Dynamic Island
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/refraction-autohide.py
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-launcher.service
[Unit]
Description=Refraction OS Start Menu Daemon
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/bin/bash -c 'renice -n -5 $$ >/dev/null 2>&1 || true; exec /usr/local/lib/refraction/refraction-launcher.py --daemon'
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-osd.service
[Unit]
Description=Refraction OS Hardware OSD HUD
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/refraction-osd.py
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-swaync.service
[Unit]
Description=Refraction OS Control Center & Notifications
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/bin/refraction-start-swaync
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-clock.service
[Unit]
Description=Refraction OS Desktop Clock Widget
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/clock-widget.py
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-focus.service
[Unit]
Description=Refraction OS Focus Card Widget
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/focus-widget.py
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-desktop-menu.service
[Unit]
Description=Refraction OS Desktop Context Menu Surface
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/refraction-desktop-menu.py
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-thunar.service
[Unit]
Description=Thunar Fast-Open File Manager Daemon
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/bin/thunar --daemon
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-polkit.service
[Unit]
Description=LXPolkit Authentication Agent
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/bin/lxpolkit
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-idle.service
[Unit]
Description=Swayidle Auto-Lock & Sleep Lock
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/bin/swayidle -w timeout 600 '/usr/local/bin/refraction-lock' before-sleep '/usr/local/bin/refraction-lock'
Restart=on-failure
RestartSec=2
EOF

# Ordered, crash-resilient session boot orchestrator
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
# 1. Open fullscreen Sign-In screen immediately on Frame 0
/usr/local/lib/refraction/refraction-signin.py &
sleep 0.2

# 2. Propagate live Wayland + Wayfire IPC socket into systemd --user cleanly
if [ -z "${WAYFIRE_SOCKET:-}" ]; then
  WAYFIRE_SOCKET=$(ls -1 /run/user/"$(id -u)"/wayfire-wayland-*.socket /tmp/wayfire-wayland-*.socket 2>/dev/null | tail -n 1 || true)
  export WAYFIRE_SOCKET
fi

systemctl --user import-environment \
  WAYLAND_DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD MESA_SHADER_CACHE_MAX_SIZE \
  mesa_glthread XCURSOR_SIZE 2>/dev/null || true

dbus-update-activation-environment --systemd \
  WAYLAND_DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE >/dev/null 2>&1 || true

# 3. Start wallpaper & desktop theme settings first
/usr/local/bin/refraction-init-session &
WP=$(python3 - << 'PYEOF'
import json, os
p = os.path.expanduser("~/.config/refraction/theme.json")
wp = "/usr/share/refraction/wallpapers/misty-forest.png"
if os.path.exists(p):
    try:
        wp = os.path.expanduser(json.load(open(p, encoding="utf-8")).get("wallpaper", wp))
    except Exception:
        pass
print(wp if os.path.exists(wp) else "/usr/share/refraction/wallpapers/misty-forest.png")
PYEOF
)
pkill -x swaybg 2>/dev/null || true
swaybg -i "$WP" -m fill >/dev/null 2>&1 &
sleep 0.15

# 4. Launch all supervised self-healing desktop services
systemctl --user daemon-reload 2>/dev/null || true
systemctl --user restart refraction-session.target 2>/dev/null || true

# 5. Restore Night Light (if enabled) & trigger gentle idle-only once-per-boot RAM warmer
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
ionice -c 3 nice -n 19 /usr/local/lib/refraction/refraction-preloader.py >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

# ------------------------------------------------------------------------------
# 6. Layer 6: Wayfire Palm Rejection, Centered Placement & Snappy Switchers
# ------------------------------------------------------------------------------
echo "==> [6/6] Updating Wayfire input palm rejection, placement & switchers..."

python3 - "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini" << 'PYEOF'
import os
import re
import sys

def upsert_section(txt, section, kv_dict):
    pattern = rf"(\[{re.escape(section)}\]\n)([\s\S]*?)(?=\n\[|\Z)"
    m = re.search(pattern, txt)
    if not m:
        block = f"\n[{section}]\n" + "\n".join(f"{k} = {v}" for k, v in kv_dict.items()) + "\n"
        return txt.rstrip() + "\n" + block
    body = m.group(2)
    for k, v in kv_dict.items():
        if re.search(rf"^{re.escape(k)}\s*=", body, flags=re.M):
            body = re.sub(rf"^{re.escape(k)}\s*=.*$", f"{k} = {v}", body, flags=re.M)
        else:
            body = body.rstrip("\n") + f"\n{k} = {v}\n"
    return txt[:m.start(2)] + body + txt[m.end(2):]

for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    with open(path, "r", encoding="utf-8") as f:
        txt = f.read()

    # Touchpad palm rejection stops ghost clicks while typing
    txt = upsert_section(txt, "input", {
        "natural_scroll": "true",
        "tap_to_click": "true",
        "disable_while_typing": "true",
    })

    # Centered placement prevents tall dialogs from clipping off 1366x768 screens
    txt = upsert_section(txt, "place", {
        "mode": "center",
    })

    # Crisp 140ms live-thumbnail Alt+Tab switcher
    txt = upsert_section(txt, "switcher", {
        "next_view": "<alt> KEY_TAB",
        "prev_view": "<alt> <shift> KEY_TAB",
        "duration": "140",
        "initial_animation": "120",
        "view_thumbnail_scale": "1.0",
    })

    # Win+Tab opens frosted Window Overview
    txt = upsert_section(txt, "command", {
        "binding_taskview": "<super> KEY_TAB",
        "command_taskview": "/usr/local/bin/refraction-taskview",
    })

    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Compile-check every Python module before marking v2.0.0 complete
python3 -m py_compile \
  /usr/local/lib/refraction/refraction_theme.py \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-osd.py \
  /usr/local/lib/refraction/refraction-desktop-menu.py \
  /usr/local/lib/refraction/refraction-taskview.py \
  /usr/local/lib/refraction/refraction-preloader.py \
  /usr/local/lib/refraction/refraction-update.py

echo "=== [Refraction OS v2.0.0] Installed cleanly — click Restart Now to boot into v2.0! ==="
