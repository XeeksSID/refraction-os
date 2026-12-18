#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v1.2.0] Full 8GB RAM + Radeon R5 iGPU + Taskbar Peek Engine ==="

mkdir -p "$USER_CFG/refraction" "$USER_CFG/vlc" "$SKEL_CFG/refraction" "$SKEL_CFG/vlc" \
         /usr/local/lib/refraction /etc/sysctl.d /etc/tmpfiles.d /etc/security/limits.d \
         /etc/tlp.d /etc/udev/rules.d

# ------------------------------------------------------------------------------
# 1. Full 8 GB RAM Memory Manager (ZRAM, MGLRU, Dirty-Write Cap, noatime & earlyoom)
# ------------------------------------------------------------------------------
echo "==> Configuring 8 GB RAM compression, MGLRU, HDD anti-freeze & OOM shield..."

cat << 'EOF' > /etc/systemd/zram-generator.conf
[zram0]
zram-size = ram
compression-algorithm = zstd
swap-priority = 100
EOF

cat << 'EOF' > /etc/sysctl.d/99-refraction-perf.conf
# Optimal ZRAM + 8 GB RAM + 5400 RPM HDD responsiveness
vm.swappiness = 150
vm.page-cluster = 0
vm.vfs_cache_pressure = 45
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
# Prevent multi-second HDD writeback freezes during downloads/updates
vm.dirty_background_bytes = 16777216
vm.dirty_bytes = 48234496
EOF
sysctl -q -p /etc/sysctl.d/99-refraction-perf.conf || true

# Enable Multi-Gen LRU (MGLRU) to keep active app/browser working sets hot
cat << 'EOF' > /etc/tmpfiles.d/refraction-mglru.conf
w /sys/kernel/mm/lru_gen/enabled - - - - 7
EOF
if [ -w /sys/kernel/mm/lru_gen/enabled ]; then
  echo 7 > /sys/kernel/mm/lru_gen/enabled || true
fi

# Safely switch root ext4 to noatime (eliminates pointless HDD write traffic on every read)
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
                opts = parts[3].split(",")
                if "noatime" not in opts:
                    opts = [o for o in opts if o != "relatime"]
                    opts.append("noatime")
                    parts[3] = ",".join(opts)
                    line = "\t".join(parts) + "\n"
                    changed = True
        out.append(line)
    if changed:
        with open(fstab, "w", encoding="utf-8") as f:
            f.writelines(out)
PYEOF

# BFQ I/O scheduler + 1 MB sequential read-ahead on Toshiba 5400 RPM HDD
cat << 'EOF' > /etc/udev/rules.d/60-refraction-hdd-scheduler.rules
ACTION=="add|change", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq", ATTR{queue/read_ahead_kb}="1024", ATTR{queue/nr_requests}="128"
EOF
for dev in /sys/block/sd*; do
  if [ -f "$dev/queue/rotational" ] && [ "$(cat "$dev/queue/rotational")" = "1" ]; then
    echo bfq > "$dev/queue/scheduler" 2>/dev/null || true
    echo 1024 > "$dev/queue/read_ahead_kb" 2>/dev/null || true
    echo 128 > "$dev/queue/nr_requests" 2>/dev/null || true
  fi
done

# Stop TLP from aggressively parking the 5400 RPM HDD heads or throttling AMD APU/GPU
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
DISK_SPINDOWN_TIMEOUT_ON_BAT="0 0"
RUNTIME_PM_ON_AC=on
EOF
systemctl restart tlp.service 2>/dev/null || true

# Install earlyoom + Vulkan/VA-API Mesa packages (prevents OOM freezes & unlocks full iGPU)
echo "==> Ensuring earlyoom and AMD Radeon R5 acceleration packages are installed..."
apt-get update -qq || true
apt-get install -y earlyoom mesa-vulkan-drivers libva-drm2 || true

if [ -f /etc/default/earlyoom ]; then
  cat << 'EOF' > /etc/default/earlyoom
EARLYOOM_ARGS="-m 6 -s 10 -r 60 --avoid '(^|/)(wayfire|refraction-dock|refraction-launcher|refraction-autohide|refraction-osd|pipewire|wireplumber|systemd|NetworkManager)$' --prefer '(^|/)(brave|msedge|chrome|Web Content)$'"
EOF
  systemctl enable earlyoom.service 2>/dev/null || true
  systemctl restart earlyoom.service 2>/dev/null || true
fi

# Allow desktop session to prioritize Wayfire, Dock & Launcher (-5 nice)
cat << EOF > /etc/security/limits.d/99-refraction-rt.conf
$USER_NAME - nice -10
EOF

# ------------------------------------------------------------------------------
# 2. Full AMD Radeon R5 iGPU Offloading (Mesa, VA-API, Browsers in RAM Cache, VLC)
# ------------------------------------------------------------------------------
echo "==> Unlocking full AMD Radeon R5 iGPU offloading & RAM browser caches..."

for kv in \
  "NO_AT_BRIDGE=1" \
  "LIBVA_DRIVER_NAME=radeonsi" \
  "VDPAU_DRIVER=radeonsi" \
  "AMD_VULKAN_ICD=RADV" \
  "MESA_SHADER_CACHE_MAX_SIZE=2G" \
  "mesa_glthread=true"
do
  KEY="${kv%%=*}"
  if grep -q "^${KEY}=" /etc/environment 2>/dev/null; then
    sed -i "s|^${KEY}=.*|${kv}|" /etc/environment
  else
    echo "$kv" >> /etc/environment
  fi
done

# Safe tty1 Wayfire launch with GPU env + -5 nice priority (never fails if nice denied)
cat << 'EOF' > /etc/skel/.bash_profile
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
  export mesa_glthread=true
  export XCURSOR_SIZE=24
  clear
  if nice -n -5 true 2>/dev/null; then
    exec nice -n -5 wayfire >/dev/null 2>&1
  else
    exec wayfire >/dev/null 2>&1
  fi
fi
EOF
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"

# GPU-accelerated Brave, Microsoft Edge (XWayland popup fix), and Gemini with RAM Disk Cache
cat << 'EOF' > /usr/local/bin/refraction-brave
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/brave"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
exec /usr/bin/brave-browser \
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
EOF
chmod +x /usr/local/bin/refraction-brave

cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/edge"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
exec /usr/bin/microsoft-edge-stable \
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
EOF
chmod +x /usr/local/bin/refraction-edge

cat << 'EOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true
exec /usr/bin/brave-browser \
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
EOF
chmod +x /usr/local/bin/refraction-gemini

# Configure VLC for AMD Radeon R5 VA-API hardware decode & smooth HDD lecture buffering
python3 - "$SKEL_CFG/vlc/vlcrc" "$USER_CFG/vlc/vlcrc" << 'PYEOF'
import os
import re
import sys

desired = {
    "avcodec-hw": "vaapi",
    "file-caching": "600",
    "network-caching": "1000",
    "qt-continue": "2",
}

for path in sys.argv[1:]:
    txt = ""
    if os.path.exists(path):
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            txt = f.read()
    for k, v in desired.items():
        if re.search(rf"^#?{re.escape(k)}=", txt, flags=re.M):
            txt = re.sub(rf"^#?{re.escape(k)}=.*$", f"{k}={v}", txt, count=1, flags=re.M)
        else:
            txt = txt.rstrip("\n") + f"\n{k}={v}\n"
    with open(path, "w", encoding="utf-8") as f:
        f.write(txt.lstrip("\n"))
PYEOF

# ------------------------------------------------------------------------------
# 3. SysMain-Grade 8 GB RAM Preloader (Warms GPU/GTK/Fonts + Top 5 Frequent Apps)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-preloader.py
#!/usr/bin/env python3
import glob
import json
import os
import re
import subprocess
import sys
import time

USAGE_FILE = os.path.expanduser("~/.local/share/refraction/app-usage.json")
MAX_CACHE_BYTES = 1600 * 1024 * 1024  # Use up to 1.6 GB of 8 GB RAM as reclaimable page cache
MIN_AVAIL_MB = 1800                   # Stop immediately if available RAM drops below 1.8 GB

DEFAULT_COUNTS = {
    "brave": 12,
    "edge": 10,
    "thunar": 8,
    "evince": 7,
    "vlc": 6,
}

# Core AMD Radeon R5 GPU drivers, Wayland/GTK3 stack & system fonts (warmed first)
CORE_SYSTEM_GLOBS = [
    "/usr/lib/x86_64-linux-gnu/dri/radeonsi_dri.so",
    "/usr/lib/x86_64-linux-gnu/dri/libgallium*.so*",
    "/usr/lib/x86_64-linux-gnu/libGLX_mesa.so*",
    "/usr/lib/x86_64-linux-gnu/libEGL_mesa.so*",
    "/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so",
    "/usr/lib/x86_64-linux-gnu/libgtk-3.so*",
    "/usr/lib/x86_64-linux-gnu/libgdk-3.so*",
    "/usr/lib/x86_64-linux-gnu/libcairo.so*",
    "/usr/lib/x86_64-linux-gnu/libpango-1.0.so*",
    "/usr/share/fonts/**/Inter*.ttf",
    "/usr/share/fonts/**/Inter*.otf",
]

APP_FILES = {
    "brave": [
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak",
        "/opt/brave.com/brave/chrome_100_percent.pak",
        "/opt/brave.com/brave/icudtl.dat",
        "/opt/brave.com/brave/v8_context_snapshot.bin",
        "/opt/brave.com/brave/libEGL.so",
        "/opt/brave.com/brave/libGLESv2.so",
    ],
    "edge": [
        "/opt/microsoft/msedge/msedge",
        "/opt/microsoft/msedge/resources.pak",
        "/opt/microsoft/msedge/msedge_100_percent.pak",
        "/opt/microsoft/msedge/icudtl.dat",
        "/opt/microsoft/msedge/v8_context_snapshot.bin",
        "/opt/microsoft/msedge/libEGL.so",
        "/opt/microsoft/msedge/libGLESv2.so",
    ],
    "gemini": [
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak",
        "/opt/brave.com/brave/icudtl.dat",
    ],
    "vlc": [
        "/usr/bin/vlc",
        "/usr/lib/x86_64-linux-gnu/libvlc.so*",
        "/usr/lib/x86_64-linux-gnu/libvlccore.so*",
        "/usr/lib/x86_64-linux-gnu/libQt5Core.so*",
        "/usr/lib/x86_64-linux-gnu/libQt5Gui.so*",
        "/usr/lib/x86_64-linux-gnu/libQt5Widgets.so*",
    ],
    "evince": [
        "/usr/bin/evince",
        "/usr/lib/x86_64-linux-gnu/libevview3.so*",
        "/usr/lib/x86_64-linux-gnu/libevdocument3.so*",
        "/usr/lib/x86_64-linux-gnu/libpoppler-glib.so*",
    ],
    "thunar": [
        "/usr/bin/thunar",
        "/usr/lib/x86_64-linux-gnu/libthunarx-3.so*",
    ],
    "refraction-studio": [
        "/usr/bin/python3",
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


def collect_ldd_libs(binary_path):
    libs = []
    if not os.path.isfile(binary_path):
        return libs
    try:
        out = subprocess.run(["ldd", binary_path], capture_output=True, text=True, timeout=5).stdout
        for line in out.splitlines():
            m = re.search(r"=>\s+(/\S+)", line)
            if m and os.path.isfile(m.group(1)):
                libs.append(m.group(1))
    except Exception:
        pass
    return libs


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
            if hasattr(os, "posix_fadvise") and hasattr(os, "POSIX_FADV_WILLNEED"):
                try:
                    os.posix_fadvise(fd, 0, size, os.POSIX_FADV_WILLNEED)
                except Exception:
                    pass
            chunk = 1024 * 1024
            while read_bytes < size:
                buf = os.read(fd, chunk)
                if not buf:
                    break
                read_bytes += len(buf)
                time.sleep(0.002)  # Gentle pacing so user clicks always win the HDD
        finally:
            os.close(fd)
    except Exception:
        pass
    return read_bytes


def run_warm_pass():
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
    top_apps = [k for k, _ in ranked if k in APP_FILES][:5]

    targets = []
    seen = set()

    for pat in CORE_SYSTEM_GLOBS:
        for path in glob.glob(pat, recursive=True):
            real = os.path.realpath(path)
            if real not in seen and os.path.isfile(real):
                seen.add(real)
                targets.append(real)

    for app in top_apps:
        for pat in APP_FILES.get(app, []):
            for path in glob.glob(pat):
                real = os.path.realpath(path)
                if real not in seen and os.path.isfile(real):
                    seen.add(real)
                    targets.append(real)
                    if os.access(real, os.X_OK) and not real.endswith(".pak"):
                        for lib in collect_ldd_libs(real):
                            rlib = os.path.realpath(lib)
                            if rlib not in seen:
                                seen.add(rlib)
                                targets.append(rlib)

    budget = MAX_CACHE_BYTES
    for path in targets:
        if budget <= 0 or get_available_ram_mb() < (MIN_AVAIL_MB - 256):
            break
        budget -= warm_file(path, budget)


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--record":
        record_launch(sys.argv[2])
        sys.exit(0)
    time.sleep(8)
    while True:
        run_warm_pass()
        time.sleep(1500)
EOF
chmod +x /usr/local/lib/refraction/refraction-preloader.py

# ------------------------------------------------------------------------------
# 4. Mature Windows 11 Taskbar & Aero Peek + Desktop Peek + Zero-Idle-CPU Springs
# ------------------------------------------------------------------------------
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

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell, Pango, PangoCairo

ICON_DIR = "/usr/share/refraction/icons"
THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")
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
PEEK_CARD_W = 192
PEEK_CARD_H = 88
PEEK_CARD_GAP = 8
PEEK_PAD = 8
PEEK_PANEL_H = PEEK_CARD_H + PEEK_PAD * 2

DWELL_OPEN_SEC = 0.25
DWELL_AERO_SEC = 0.20
DWELL_DESKTOP_SEC = 0.32
PEEK_GRACE_CLOSE_SEC = 0.18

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

    def __init__(self, initial=0.0, stiffness=340.0, damping=28.0):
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


def hex_to_rgb(h, default=(0.451, 0.663, 0.776)):
    try:
        s = h.strip().lstrip("#")
        if len(s) == 6:
            return (int(s[0:2], 16) / 255.0, int(s[2:4], 16) / 255.0, int(s[4:6], 16) / 255.0)
    except Exception:
        pass
    return default


def load_theme():
    t = {"mode": "dark", "opacity": 0.80, "radius": 18, "accent": "#73a9c6"}
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                t.update(json.load(f))
        except Exception:
            pass
    return t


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
        self.theme = load_theme()
        self.accent_rgb = hex_to_rgb(self.theme.get("accent", "#73a9c6"))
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
        self.hide_spring = Spring(0.0, stiffness=280.0, damping=28.0)
        self.menu_open = False
        self.cur_win_w = 0
        self.last_input_sig = None

        self.peek_key = None
        self.peek_alpha = Spring(0.0, stiffness=420.0, damping=34.0)
        self.peek_anchor_x = Spring(420.0, stiffness=440.0, damping=36.0)
        self.peek_close_at = 0.0
        self.peek_hover_card = -1
        self.peek_hover_close = -1
        self.peek_card_enter_t = 0.0
        self.aero_orig_active = None
        self.aero_peek_vid = None
        self.aero_peek_was_min = False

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
        provider = Gtk.CssProvider()
        css = """
        menu {
            background-color: rgba(17, 23, 32, 0.96);
            border: 1px solid rgba(240, 244, 248, 0.14);
            border-radius: 12px;
            padding: 6px;
            color: #e2e8f0;
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
        }
        menuitem { border-radius: 8px; padding: 7px 14px; color: #e2e8f0; }
        menuitem:hover { background-color: rgba(115, 169, 198, 0.24); color: #ffffff; }
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def reload_theme(self):
        self.theme = load_theme()
        self.accent_rgb = hex_to_rgb(self.theme.get("accent", "#73a9c6"))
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
                "key": p["key"],
                "name": p["name"],
                "tip": tip,
                "cmd": p["cmd"],
                "icon": p["icon"],
                "pinned": True,
                "is_start": p.get("is_start", False),
                "views": vs,
                "open": is_open,
                "active": is_active,
                "minimized": is_min,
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
                "key": f"dyn:{ukey}",
                "app_key": ukey,
                "name": app_name,
                "tip": tip,
                "cmd": meta.get("cmd"),
                "icon": meta.get("icon", ""),
                "pinned": False,
                "is_start": False,
                "views": vs,
                "open": True,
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
                self.close_peek(restore_aero=True)

        self.ensure_window_size()
        self.wake_anim()
        self.area.queue_draw()
        return False

    def get_item_by_key(self, key):
        for it in self.items:
            if it["key"] == key:
                return it
        return None

    def compute_layout(self):
        n_pinned = sum(1 for it in self.items if it["pinned"])
        n_dyn = len(self.items) - n_pinned
        has_sep = n_dyn > 0
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if has_sep else 0) + DESK_PEEK_W
        win_w = max(self.cur_win_w or 860, int(pill_w) + 80)
        pill_x = (win_w - pill_w) / 2.0
        base_y = WIN_H - MARGIN_BOTTOM - PILL_H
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
        pill_x, pill_y, pill_w, _, _, _, _ = self.compute_layout()
        win_w = max(self.cur_win_w or 860, int(panel_w) + 24)
        pa = max(0.0, min(1.0, self.peek_alpha.val))
        px = max(12.0, min(win_w - panel_w - 12.0, self.peek_anchor_x.val - panel_w / 2.0))
        py = (pill_y - PEEK_GAP - panel_h) + (1.0 - pa) * 10.0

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
        want_w = max(860, int(pill_w) + 80)
        if want_w != self.cur_win_w:
            self.cur_win_w = want_w
            self.set_size_request(want_w, WIN_H)
            self.resize(want_w, WIN_H)
            GLib.idle_add(self.update_input_region)

    def update_input_region(self):
        gdk_win = self.get_window()
        if gdk_win is None:
            return False
        pill_x, pill_y, pill_w, pill_h, _, _, _ = self.compute_layout()
        is_hidden = self.hide_spring.val >= 0.88
        peek = self.compute_peek_layout()
        peek_sig = tuple(int(v) for v in peek["rect"]) if peek is not None else None
        sig = (is_hidden, int(pill_x), int(pill_y), int(pill_w), peek_sig)
        if sig == self.last_input_sig:
            return False
        self.last_input_sig = sig

        if is_hidden:
            reg = cairo.Region(cairo.RectangleInt(int(pill_x), WIN_H - 4, max(1, int(pill_w)), 4))
        else:
            dock_rect = cairo.RectangleInt(
                max(0, int(pill_x) - 4),
                max(0, int(pill_y) - 6),
                max(1, int(pill_w) + 8),
                max(1, WIN_H - max(0, int(pill_y) - 6)),
            )
            reg = cairo.Region(dock_rect)
            if peek is not None:
                px, py, pw, ph = peek["rect"]
                pr = cairo.RectangleInt(max(0, int(px) - 4), max(0, int(py) - 4), int(pw) + 8, int(ph) + 8)
                reg.union(cairo.Region(pr))
                bx = max(0, int(min(px, pill_x)))
                bw = int(max(px + pw, pill_x + pill_w)) - bx
                by = max(0, int(py + ph) - 2)
                bh = max(4, int(pill_y - by) + 4)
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
            self.revert_aero_peek()
            self.peek_hover_card = -1
            self.peek_hover_close = -1
        self.peek_key = it["key"]
        self.peek_close_at = 0.0
        if was_closed:
            self.peek_anchor_x.val = cx
            self.peek_anchor_x.vel = 0.0
        self.peek_target_x = cx
        self.wake_anim()

    def close_peek(self, restore_aero=True):
        if restore_aero:
            self.revert_aero_peek()
        self.peek_key = None
        self.peek_close_at = 0.0
        self.peek_hover_card = -1
        self.peek_hover_close = -1
        self.wake_anim()

    def trigger_aero_peek(self, view):
        vid = view.get("id")
        if vid is None or vid == self.aero_peek_vid:
            return
        was_min = bool(view.get("minimized"))
        old_vid = self.aero_peek_vid
        old_was_min = self.aero_peek_was_min

        if self.aero_orig_active is None:
            with self.views_lock:
                cur_act = next(
                    (v.get("id") for v in self.raw_views if v.get("mapped") and v.get("activated") and not v.get("minimized")),
                    None,
                )
            self.aero_orig_active = cur_act

        self.aero_peek_vid = vid
        self.aero_peek_was_min = was_min

        def worker():
            if old_vid is not None and old_was_min and old_vid != vid:
                wf_call("wm-actions/set-minimized", {"view_id": old_vid, "state": True})
            if was_min:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
            wf_call("window-rules/focus-view", {"id": vid})

        threading.Thread(target=worker, daemon=True).start()

    def revert_aero_peek(self):
        vid = self.aero_peek_vid
        was_min = self.aero_peek_was_min
        orig = self.aero_orig_active
        self.aero_peek_vid = None
        self.aero_peek_was_min = False
        self.aero_orig_active = None
        if vid is None:
            return

        def worker():
            if was_min:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True})
            if orig is not None and orig != vid:
                wf_call("window-rules/focus-view", {"id": orig})

        threading.Thread(target=worker, daemon=True).start()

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

        def worker():
            for vid in vids:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True})

        threading.Thread(target=worker, daemon=True).start()

    def end_desktop_peek(self):
        vids = self.desktop_peek_vids
        if not vids:
            return
        self.desktop_peek_vids = []

        def worker():
            for vid in vids:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})

        threading.Thread(target=worker, daemon=True).start()

    def toggle_show_desktop(self):
        if self.desktop_peek_vids:
            self.desktop_locked_vids = list(self.desktop_peek_vids)
            self.desktop_peek_vids = []
            return
        if self.desktop_locked_vids:
            vids = list(self.desktop_locked_vids)
            self.desktop_locked_vids = []
            def restore():
                for vid in vids:
                    wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
            threading.Thread(target=restore, daemon=True).start()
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

        def minimize_all():
            for vid in vids:
                wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True})

        threading.Thread(target=minimize_all, daemon=True).start()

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

    def hit_test_peek(self, px, py):
        peek = self.compute_peek_layout()
        if peek is None:
            return (False, -1, -1)
        rx, ry, rw, rh = peek["rect"]
        if not (rx <= px <= rx + rw and ry <= py <= ry + rh):
            return (False, -1, -1)
        for cidx, card in enumerate(peek["cards"]):
            cx, cy, cw, ch = card["rect"]
            if cx <= px <= cx + cw and cy <= py <= cy + ch:
                clx, cly, clw, clh = card["close_rect"]
                if clx - 2 <= px <= clx + clw + 2 and cly - 2 <= py <= cly + clh + 2:
                    return (True, cidx, cidx)
                return (True, cidx, -1)
        return (True, -1, -1)

    def on_enter(self, widget, event):
        self.pointer_inside = True
        self.peek_bar_until = time.monotonic() + 3.0
        self.on_motion(widget, event)
        return False

    def on_motion(self, widget, event):
        now = time.monotonic()
        self.pointer_inside = True
        if self.dock_blocked:
            self.peek_bar_until = now + 3.0

        in_peek, card_idx, close_idx = self.hit_test_peek(event.x, event.y)
        if in_peek:
            self.peek_close_at = 0.0
            self.hover_desktop_sliver = False
            self.end_desktop_peek()
            if card_idx != self.peek_hover_card or close_idx != self.peek_hover_close:
                self.peek_hover_card = card_idx
                self.peek_hover_close = close_idx
                self.peek_card_enter_t = now
                if card_idx < 0 or close_idx >= 0:
                    self.revert_aero_peek()
                self.area.queue_draw()
            self.wake_anim()
            return False

        if self.peek_hover_card >= 0 or self.peek_hover_close >= 0:
            self.peek_hover_card = -1
            self.peek_hover_close = -1
            self.revert_aero_peek()
            self.area.queue_draw()

        idx, on_desk = self.hit_test_dock(event.x, event.y)
        if on_desk != self.hover_desktop_sliver:
            self.hover_desktop_sliver = on_desk
            self.desktop_sliver_start_t = now if on_desk else 0.0
            if not on_desk:
                self.end_desktop_peek()
            if on_desk and self.peek_key is not None:
                self.close_peek(restore_aero=True)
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
        in_peek, card_idx, close_idx = self.hit_test_peek(event.x, event.y)
        if in_peek:
            if event.button == 1 and card_idx >= 0:
                peek = self.compute_peek_layout()
                if peek and card_idx < len(peek["cards"]):
                    v = peek["cards"][card_idx]["view"]
                    vid = v.get("id")
                    if close_idx >= 0:
                        if vid == self.aero_peek_vid:
                            self.aero_peek_vid = None
                            self.aero_peek_was_min = False
                        threading.Thread(
                            target=lambda: wf_call("window-rules/close-view", {"id": vid}),
                            daemon=True,
                        ).start()
                    else:
                        self.aero_peek_vid = None
                        self.aero_peek_was_min = False
                        self.aero_orig_active = None
                        self.close_peek(restore_aero=False)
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
            st = self.get_anim(self.items[idx]["key"])
            st["ripple"] = 1.0
            self.wake_anim()
            self.area.queue_draw()
        elif event.button == 2:
            self.close_peek(restore_aero=False)
            self.launch_new_window(self.items[idx])
        elif event.button == 3:
            self.close_peek(restore_aero=True)
            self.show_context_menu(self.items[idx], event)
        return True

    def on_release(self, widget, event):
        if event.button != 1:
            return False
        p_idx = self.pressed_idx
        self.pressed_idx = -1
        idx, _ = self.hit_test_dock(event.x, event.y)
        if p_idx >= 0 and p_idx == idx and idx < len(self.items):
            self.close_peek(restore_aero=False)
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
                def w():
                    for v in views:
                        wf_call("window-rules/close-view", {"id": v.get("id")})
                threading.Thread(target=w, daemon=True).start()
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
                self.close_peek(restore_aero=True)
                changed = True
            else:
                keep_alive = True

        if self.peek_hover_card >= 0 and self.peek_hover_close < 0 and self.peek_key is not None:
            peek = self.compute_peek_layout()
            if peek and self.peek_hover_card < len(peek["cards"]):
                target_v = peek["cards"][self.peek_hover_card]["view"]
                if target_v.get("id") != self.aero_peek_vid:
                    if (now - self.peek_card_enter_t) >= DWELL_AERO_SEC:
                        self.trigger_aero_peek(target_v)
                    else:
                        keep_alive = True

        if self.hover_desktop_sliver and not self.desktop_peek_vids and not self.desktop_locked_vids:
            if (now - self.desktop_sliver_start_t) >= DWELL_DESKTOP_SEC:
                self.start_desktop_peek()
            else:
                keep_alive = True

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
        self.hide_spring.stiffness = 380.0 if want_show else 240.0
        if self.hide_spring.step(0.0 if want_show else 1.0, dt):
            changed = True

        peek_open = self.peek_key is not None
        self.peek_alpha.stiffness = 440.0 if peek_open else 680.0
        self.peek_alpha.damping = 34.0 if peek_open else 42.0
        if self.peek_alpha.step(1.0 if peek_open else 0.0, dt):
            changed = True
        if peek_open and hasattr(self, "peek_target_x"):
            if self.peek_anchor_x.step(self.peek_target_x, dt):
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

            if st["scale"].step(t_scale, dt):
                changed = True
            if st["lift"].step(t_lift, dt):
                changed = True
            if st["hover"].step(t_hover, dt):
                changed = True
            if st["pill"].step(t_pill, dt):
                changed = True

        if changed:
            self.update_input_region()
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
        is_light = self.theme.get("mode") == "light"
        op = max(0.58, min(0.95, float(self.theme.get("opacity", 0.80))))
        rad = max(12.0, min(22.0, float(self.theme.get("radius", 18))))
        ar, ag, ab = self.accent_rgb
        now = time.monotonic()

        rounded_rect(cr, pill_x, pill_y + 3, pill_w, pill_h, rad)
        cr.set_source_rgba(0.0, 0.0, 0.0, 0.36 * vis_alpha)
        cr.fill()

        rounded_rect(cr, pill_x, pill_y, pill_w, pill_h, rad)
        if is_light:
            cr.set_source_rgba(0.96, 0.94, 0.91, op * vis_alpha)
        else:
            cr.set_source_rgba(0.068, 0.092, 0.128, op * vis_alpha)
        cr.fill_preserve()

        cr.set_line_width(1.0)
        if is_light:
            cr.set_source_rgba(0.12, 0.16, 0.20, 0.15 * vis_alpha)
        else:
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.13 * vis_alpha)
        cr.stroke()

        if sep_x is not None:
            cr.set_line_width(1.0)
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.16 * vis_alpha)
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
                elif is_light:
                    cr.set_source_rgba(0.12, 0.16, 0.20, tile_a * vis_alpha)
                else:
                    cr.set_source_rgba(0.94, 0.96, 0.98, tile_a * vis_alpha)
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
                elif is_light:
                    cr.set_source_rgba(0.20, 0.26, 0.32, 0.48 * vis_alpha)
                else:
                    cr.set_source_rgba(0.86, 0.90, 0.95, 0.52 * vis_alpha)
                cr.fill()

        dx, dy, dw, dh = desk_rect
        cr.set_line_width(1.0)
        cr.set_source_rgba(0.94, 0.96, 0.98, 0.14 * vis_alpha)
        cr.move_to(dx - 1, pill_y + 15)
        cr.line_to(dx - 1, pill_y + pill_h - 15)
        cr.stroke()

        rounded_rect(cr, dx + 4, dy + 8, 5, dh - 16, 2.5)
        if self.hover_desktop_sliver or self.desktop_locked_vids:
            cr.set_source_rgba(ar, ag, ab, 0.88 * vis_alpha)
        else:
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.22 * vis_alpha)
        cr.fill()

        peek = self.compute_peek_layout()
        if peek is not None and hp < 0.25:
            px, py, pw, ph = peek["rect"]
            pa = peek["alpha"] * vis_alpha
            pit = peek["item"]

            rounded_rect(cr, px, py + 4, pw, ph, 14.0)
            cr.set_source_rgba(0.0, 0.0, 0.0, 0.44 * pa)
            cr.fill()

            rounded_rect(cr, px, py, pw, ph, 14.0)
            if is_light:
                cr.set_source_rgba(0.96, 0.94, 0.91, 0.95 * pa)
            else:
                cr.set_source_rgba(0.075, 0.102, 0.142, 0.95 * pa)
            cr.fill_preserve()
            cr.set_line_width(1.0)
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.15 * pa)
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
                elif is_light:
                    cr.set_source_rgba(0.12, 0.16, 0.20, 0.06 * pa)
                else:
                    cr.set_source_rgba(0.94, 0.96, 0.98, 0.06 * pa)
                cr.fill_preserve()
                cr.set_line_width(1.0)
                if is_chover or is_vact:
                    cr.set_source_rgba(ar, ag, ab, (0.65 if is_chover else 0.35) * pa)
                else:
                    cr.set_source_rgba(0.94, 0.96, 0.98, 0.10 * pa)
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
                if len(title_txt) > 20:
                    title_txt = title_txt[:19] + "…"
                layout = PangoCairo.create_layout(cr)
                layout.set_font_description(Pango.FontDescription("Inter Medium 8.8"))
                layout.set_text(title_txt, -1)
                cr.move_to(cx + 27, cy + 8)
                if is_light:
                    cr.set_source_rgba(0.10, 0.14, 0.20, 0.94 * pa)
                else:
                    cr.set_source_rgba(0.94, 0.96, 0.98, 0.94 * pa)
                PangoCairo.show_layout(cr, layout)

                clx, cly, clw, clh = card["close_rect"]
                if is_clhover:
                    rounded_rect(cr, clx, cly, clw, clh, 6.0)
                    cr.set_source_rgba(0.88, 0.24, 0.26, 0.85 * pa)
                    cr.fill()
                cr.set_line_width(1.4)
                cr.set_source_rgba(1.0, 1.0, 1.0, (0.98 if is_clhover else 0.55) * pa)
                cr.move_to(clx + 5.5, cly + 5.5)
                cr.line_to(clx + clw - 5.5, cly + clh - 5.5)
                cr.move_to(clx + clw - 5.5, cly + 5.5)
                cr.line_to(clx + 5.5, cly + clh - 5.5)
                cr.stroke()

                mx, my, mw, mh = cx + 10, cy + 30, cw - 20, ch - 38
                rounded_rect(cr, mx, my, mw, mh, 6.0)
                cr.set_source_rgba(0.04, 0.055, 0.08, 0.65 * pa)
                cr.fill_preserve()
                cr.set_line_width(1.0)
                cr.set_source_rgba(0.94, 0.96, 0.98, 0.10 * pa)
                cr.stroke()

                rounded_rect(cr, mx + 1, my + 1, mw - 2, 10, 5.0)
                cr.set_source_rgba(ar, ag, ab, (0.28 if is_vact else 0.12) * pa)
                cr.fill()

                status = "Active" if is_vact else ("Minimized" if is_vmin else "Open")
                if is_chover:
                    status = "Peeking • Click to switch"
                slay = PangoCairo.create_layout(cr)
                slay.set_font_description(Pango.FontDescription("Inter 8"))
                slay.set_text(status, -1)
                stw, sth = slay.get_pixel_size()
                cr.move_to(mx + (mw - stw) / 2.0, my + 15 + (mh - 15 - sth) / 2.0)
                cr.set_source_rgba(0.86, 0.91, 0.96, (0.95 if is_chover else 0.65) * pa)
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
            box_w = tw + 18
            box_h = th + 10
            win_w = widget.get_allocated_width()
            tx = max(6.0, min(win_w - box_w - 6.0, cx - box_w / 2.0))
            ty = ry - box_h - 8.0

            rounded_rect(cr, tx, ty, box_w, box_h, 8.0)
            cr.set_source_rgba(0.06, 0.085, 0.12, 0.94 * vis_alpha)
            cr.fill_preserve()
            cr.set_line_width(1.0)
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.14 * vis_alpha)
            cr.stroke()

            cr.move_to(tx + 9.0, ty + 5.0)
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.95 * vis_alpha)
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

# ------------------------------------------------------------------------------
# 5. Windows 11 Click-Through Volume & Brightness OSD HUD
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-osd.py
#!/usr/bin/env python3
import fcntl
import json
import math
import os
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
        self.start_server()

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

        rounded_rect(cr, 4, 4 + y_off, w - 8, h - 8, 14.0)
        cr.set_source_rgba(0.072, 0.098, 0.138, 0.94 * a)
        cr.fill_preserve()
        cr.set_line_width(1.0)
        cr.set_source_rgba(0.94, 0.96, 0.98, 0.15 * a)
        cr.stroke()

        if self.kind == "brightness":
            glyph = "☀"
        elif self.muted or self.target_pct <= 0:
            glyph = "🔇"
        else:
            glyph = "🔊"

        lay = PangoCairo.create_layout(cr)
        lay.set_font_description(Pango.FontDescription("Inter 12"))
        lay.set_text(glyph, -1)
        cr.move_to(16, 15 + y_off)
        cr.set_source_rgba(0.94, 0.96, 0.98, 0.95 * a)
        PangoCairo.show_layout(cr, lay)

        bx, by, bw, bh = 46.0, 23.0 + y_off, 146.0, 6.0
        rounded_rect(cr, bx, by, bw, bh, 3.0)
        cr.set_source_rgba(0.94, 0.96, 0.98, 0.14 * a)
        cr.fill()

        fill_w = max(0.0, bw * (0.0 if self.muted else (self.cur_pct / 100.0)))
        if fill_w > 2.0:
            rounded_rect(cr, bx, by, fill_w, bh, 3.0)
            cr.set_source_rgba(0.451, 0.663, 0.776, 0.96 * a)
            cr.fill()

        txt = "Mute" if self.muted else f"{int(round(self.target_pct))}%"
        tlay = PangoCairo.create_layout(cr)
        tlay.set_font_description(Pango.FontDescription("Inter Medium 9.5"))
        tlay.set_text(txt, -1)
        cr.move_to(202, 18 + y_off)
        cr.set_source_rgba(0.90, 0.94, 0.98, 0.90 * a)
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

cat << 'EOF' > /usr/local/bin/refraction-volume
#!/bin/bash
ACTION="${1:-up}"
if command -v wpctl >/dev/null 2>&1; then
  case "$ACTION" in
    up)   wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
    down) wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
    mute) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
  esac
  OUT=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || echo "Volume: 0.50")
  PCT=$(echo "$OUT" | awk '{printf "%d", $2 * 100}')
  MUTED=0
  echo "$OUT" | grep -q "MUTED" && MUTED=1
else
  case "$ACTION" in
    up)   pactl set-sink-mute @DEFAULT_SINK@ 0; pactl set-sink-volume @DEFAULT_SINK@ +5% ;;
    down) pactl set-sink-volume @DEFAULT_SINK@ -5% ;;
    mute) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
  esac
  PCT=$(pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -oE '[0-9]+%' | head -n 1 | tr -d '%' || echo 50)
  MUTED=0
  pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | grep -qi "yes" && MUTED=1
fi
/usr/local/lib/refraction/refraction-osd.py --show volume "$PCT" "$MUTED" >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-volume

cat << 'EOF' > /usr/local/bin/refraction-brightness
#!/bin/bash
ACTION="${1:-up}"
if [ "$ACTION" = "up" ]; then
  brightnessctl set +5% >/dev/null 2>&1 || true
else
  CUR=$(brightnessctl get 2>/dev/null || echo 100)
  MAX=$(brightnessctl max 2>/dev/null || echo 100)
  MIN=$(( MAX / 20 ))
  [ "$MIN" -lt 1 ] && MIN=1
  NEXT=$(( CUR - (MAX / 20) ))
  if [ "$NEXT" -lt "$MIN" ]; then
    brightnessctl set "$MIN" >/dev/null 2>&1 || true
  else
    brightnessctl set 5%- >/dev/null 2>&1 || true
  fi
fi
CUR=$(brightnessctl get 2>/dev/null || echo 50)
MAX=$(brightnessctl max 2>/dev/null || echo 100)
PCT=$(( CUR * 100 / (MAX > 0 ? MAX : 100) ))
/usr/local/lib/refraction/refraction-osd.py --show brightness "$PCT" 0 >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-brightness

# ------------------------------------------------------------------------------
# 6. Tune Wayfire GPU Load, 160ms Crisp Animations, OSD Keys & Session Priority
# ------------------------------------------------------------------------------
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

    txt = upsert_section(txt, "blur", {
        "method": "kawase",
        "kawase_degrade": "3",
        "kawase_iterations": "1",
        "kawase_offset": "2.5",
    })

    txt = upsert_section(txt, "animate", {
        "open_animation": "zoom",
        "close_animation": "fade",
        "minimize_animation": "zoom",
        "duration": "160",
        "startup_duration": "190",
    })

    txt = upsert_section(txt, "command", {
        "binding_vol_up": "KEY_VOLUMEUP",
        "command_vol_up": "/usr/local/bin/refraction-volume up",
        "binding_vol_down": "KEY_VOLUMEDOWN",
        "command_vol_down": "/usr/local/bin/refraction-volume down",
        "binding_vol_mute": "KEY_MUTE",
        "command_vol_mute": "/usr/local/bin/refraction-volume mute",
        "binding_bright_up": "KEY_BRIGHTNESSUP",
        "command_bright_up": "/usr/local/bin/refraction-brightness up",
        "binding_bright_down": "KEY_BRIGHTNESSDOWN",
        "command_bright_down": "/usr/local/bin/refraction-brightness down",
    })

    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

sed -i 's/time.sleep(0.45)/time.sleep(3.0)/' /usr/local/lib/refraction/refraction-autohide.py 2>/dev/null || true

# Clean, prioritized session startup (safe fallback if nice limit isn't active yet)
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
run_hi() {
  if nice -n -5 true 2>/dev/null; then
    nice -n -5 "$@" >/dev/null 2>&1 &
  else
    "$@" >/dev/null 2>&1 &
  fi
}

/usr/local/lib/refraction/refraction-signin.py &
sleep 0.25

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
swaybg -i "$WP" -m fill >/dev/null 2>&1 &
/usr/local/lib/refraction/refraction-autohide.py >/dev/null 2>&1 &
run_hi /usr/local/lib/refraction/refraction-dock.py
run_hi /usr/local/lib/refraction/refraction-launcher.py --daemon
/usr/local/lib/refraction/refraction-osd.py >/dev/null 2>&1 &
/usr/local/bin/refraction-start-swaync >/dev/null 2>&1 &
/usr/local/lib/refraction/clock-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/focus-widget.py >/dev/null 2>&1 &
thunar --daemon >/dev/null 2>&1 &
ionice -c 3 nice -n 19 /usr/local/lib/refraction/refraction-preloader.py >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Verify syntax of every Python script before finishing
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-osd.py \
  /usr/local/lib/refraction/refraction-preloader.py \
  /usr/local/lib/refraction/refraction-autohide.py

echo "=== [Refraction OS v1.2.0] Complete — click Restart Now to unlock Full 8GB RAM, Radeon R5 iGPU & Taskbar Peek! ==="
