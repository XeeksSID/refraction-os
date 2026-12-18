#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v2.2.0] Native 60 FPS Top Island, Edge/Files Fix, Seamless Shutdown & Direct UEFI Boot ==="

mkdir -p "$USER_CFG/refraction" "$SKEL_CFG/refraction" /usr/local/lib/refraction \
         /usr/local/sbin /etc/systemd/user /etc/plymouth \
         /etc/opt/edge/policies/managed /etc/kernel/postinst.d /etc/initramfs/post-update.d

# ------------------------------------------------------------------------------
# 1. Fix Edge & Files Launching + Windows-Style Startup Preload (Startup Boost)
# ------------------------------------------------------------------------------
echo "==> [1/6] Fixing Edge & Files environment, Startup Boost & RAM preload..."

# Self-healing XWayland DISPLAY + RAM cache wrapper for Microsoft Edge
cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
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
  --disk-cache-size=134217728 \
  "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF
chmod +x /usr/local/bin/refraction-edge

# Enable Edge Startup Boost & Background Mode via managed policy (keeps Rewards untouched)
python3 - << 'PYEOF'
import json
import os

edge_pol = "/etc/opt/edge/policies/managed/refraction.json"
data = {}
if os.path.exists(edge_pol):
    try:
        with open(edge_pol, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception:
        data = {}
data["StartupBoostEnabled"] = True
data["BackgroundModeEnabled"] = True
data["SleepingTabsEnabled"] = True
data["SleepingTabsTimeout"] = 900
data["HardwareAccelerationModeEnabled"] = True
with open(edge_pol, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
PYEOF

# Silent background Edge Startup Boost helper (runs at idle priority if >= 2.4 GB RAM free)
cat << 'EOF' > /usr/local/bin/refraction-edge-boost
#!/bin/bash
sleep 10
AVAIL_MB=$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
if [ "$AVAIL_MB" -lt 2400 ]; then
  exit 0
fi
if pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  exit 0
fi
exec ionice -c 3 nice -n 15 /usr/local/bin/refraction-edge --no-startup-window >/dev/null 2>&1
EOF
chmod +x /usr/local/bin/refraction-edge-boost

# Resilient File Explorer (Thunar) wrapper: ensures Wayland/Display env & recovers if daemon hangs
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
chmod +x /usr/local/bin/refraction-files

# Wire Dock & Start Menu to use /usr/local/bin/refraction-files
sed -i 's|"cmd": \["thunar"\]|"cmd": ["/usr/local/bin/refraction-files"]|g' /usr/local/lib/refraction/refraction-dock.py 2>/dev/null || true
sed -i 's|"thunar", "thunar"|"thunar", "/usr/local/bin/refraction-files"|g' /usr/local/lib/refraction/refraction-launcher.py 2>/dev/null || true

# Prioritize Thunar & Microsoft Edge first in the idle RAM preloader
python3 - << 'PYEOF'
import os
p = "/usr/local/lib/refraction/refraction-preloader.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    src = src.replace(
        'DEFAULT_COUNTS = {"brave": 10, "edge": 8, "thunar": 7, "evince": 6, "vlc": 5}',
        'DEFAULT_COUNTS = {"edge": 14, "thunar": 13, "brave": 10, "evince": 6, "vlc": 5}',
    )
    src = src.replace("time.sleep(25)", "time.sleep(14)")
    src = src.replace("required_idle_sec=18", "required_idle_sec=8")
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# Ensure /media/Data NTFS automount has a fast 2s timeout so it can never stall Thunar
python3 - << 'PYEOF'
import os
fstab = "/etc/fstab"
if os.path.exists(fstab):
    with open(fstab, "r", encoding="utf-8") as f:
        txt = f.read()
    if "/media/Data" in txt and "x-systemd.device-timeout=" not in txt:
        txt = txt.replace(
            "x-systemd.automount",
            "x-systemd.automount,x-systemd.device-timeout=2s,x-systemd.mount-timeout=4s",
        )
        with open(fstab, "w", encoding="utf-8") as f:
            f.write(txt)
PYEOF

# ------------------------------------------------------------------------------
# 2. Single-Stage Seamless Shutdown (No Disappear/Reappear Double Spinner)
# ------------------------------------------------------------------------------
echo "==> [2/6] Fixing shutdown flicker (instant Plymouth handoff + fade curtain)..."

cat << 'EOF' > /etc/plymouth/plymouthd.conf
[Daemon]
Theme=refraction-clean
ShowDelay=0
DeviceTimeout=4
EOF

# Replace Wayland duplicate spinner with a clean 180ms fade-to-black curtain before Plymouth takes over
cat << 'EOF' > /usr/local/lib/refraction/refraction-shutdown-ui.py
#!/usr/bin/env python3
import subprocess
import sys
import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, GLib, GtkLayerShell


class ShutdownCurtain(Gtk.Window):
    def __init__(self, mode):
        super().__init__()
        self.mode = "reboot" if mode == "reboot" else "poweroff"
        self.alpha = 0.0
        self.triggered = False

        self.set_app_paintable(True)
        self.set_decorated(False)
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
        GtkLayerShell.set_namespace(self, "refraction-shutdown")

        self.connect("draw", self.on_draw)
        GLib.timeout_add(16, self.on_tick)

    def on_tick(self):
        if self.alpha < 1.0:
            self.alpha = min(1.0, self.alpha + 0.12)
            self.queue_draw()
            return True
        if not self.triggered:
            self.triggered = True
            subprocess.Popen(
                ["sudo", "/usr/local/bin/refraction-power-action", self.mode],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        return False

    def on_draw(self, widget, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0.0, 0.0, 0.0, self.alpha)
        cr.paint()
        return False


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "poweroff"
    win = ShutdownCurtain(mode)
    win.show_all()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-shutdown-ui.py

# Clean power-action helper: hands DRM straight to Plymouth immediately
cat << 'EOF' > /usr/local/bin/refraction-power-action
#!/bin/bash
set -euo pipefail
MODE="${1:-poweroff}"
dmesg -n 1 2>/dev/null || true
if [ "$MODE" = "reboot" ]; then
  exec systemctl reboot -i --no-block
else
  exec systemctl poweroff -i --no-block
fi
EOF
chmod 755 /usr/local/bin/refraction-power-action

# ------------------------------------------------------------------------------
# 3. Safe UEFI Direct Boot (EFISTUB — Bypasses Hidden GRUB, Keeps Lenovo Logo)
# ------------------------------------------------------------------------------
echo "==> [3/6] Setting up Safe UEFI Direct Boot (EFISTUB with GRUB #2 fallback)..."

if ! command -v efibootmgr >/dev/null 2>&1; then
  apt-get update -qq || true
  apt-get install -y efibootmgr || true
fi

cat << 'EOF' > /usr/local/sbin/refraction-sync-efistub
#!/bin/bash
set -euo pipefail

if [ ! -d /sys/firmware/efi ] || ! command -v efibootmgr >/dev/null 2>&1; then
  echo "==> Skipping EFISTUB: non-UEFI system or efibootmgr missing."
  exit 0
fi

# Locate newest installed kernel & matching initramfs
VMLINUZ=""
if [ -f /boot/vmlinuz ]; then
  VMLINUZ=$(readlink -f /boot/vmlinuz)
else
  VMLINUZ=$(ls -1v /boot/vmlinuz-* 2>/dev/null | tail -n 1 || true)
fi

if [ -z "$VMLINUZ" ] || [ ! -f "$VMLINUZ" ]; then
  echo "==> Skipping EFISTUB: kernel image not found."
  exit 0
fi

KVER="${VMLINUZ#/boot/vmlinuz-}"
INITRD="/boot/initrd.img-${KVER}"
[ ! -f "$INITRD" ] && [ -f /boot/initrd.img ] && INITRD=$(readlink -f /boot/initrd.img)
if [ ! -f "$INITRD" ]; then
  echo "==> Skipping EFISTUB: matching initrd not found for $KVER."
  exit 0
fi

if [ -f "/boot/config-${KVER}" ] && ! grep -q "^CONFIG_EFI_STUB=y" "/boot/config-${KVER}"; then
  echo "==> Skipping EFISTUB: kernel lacks CONFIG_EFI_STUB."
  exit 0
fi

EFI_SRC=$(findmnt -no SOURCE /boot/efi 2>/dev/null || true)
ROOT_UUID=$(findmnt -no UUID / 2>/dev/null || true)
if [ -z "$EFI_SRC" ] || [ -z "$ROOT_UUID" ]; then
  echo "==> Skipping EFISTUB: could not resolve /boot/efi or root UUID."
  exit 0
fi

EFI_BASE=$(basename "$EFI_SRC")
EFI_PARENT=$(lsblk -no PKNAME "$EFI_SRC" 2>/dev/null | head -n 1 || true)
EFI_PART=$(cat "/sys/class/block/${EFI_BASE}/partition" 2>/dev/null || true)
if [ -z "$EFI_PARENT" ] || [ -z "$EFI_PART" ]; then
  echo "==> Skipping EFISTUB: could not determine EFI disk/partition for $EFI_SRC."
  exit 0
fi
EFI_DISK="/dev/${EFI_PARENT}"

DEST="/boot/efi/EFI/refraction-direct"
EXISTING_KB=0
[ -d "$DEST" ] && EXISTING_KB=$(du -sk "$DEST" | awk '{print $1}')
AVAIL_KB=$(df -k --output=avail /boot/efi | tail -n 1 | tr -d ' ')
NEED_KB=$(( ($(stat -c%s "$VMLINUZ") + $(stat -c%s "$INITRD")) / 1024 + 8192 ))
TOTAL_FREE_KB=$(( AVAIL_KB + EXISTING_KB ))

if [ "$TOTAL_FREE_KB" -lt "$NEED_KB" ]; then
  echo "==> Skipping EFISTUB: /boot/efi needs ${NEED_KB} KB but has ${TOTAL_FREE_KB} KB free (GRUB remains active)."
  exit 0
fi

mkdir -p "$DEST"
rm -f "$DEST/vmlinuz" "$DEST/initrd.img"
cp -f "$VMLINUZ" "$DEST/vmlinuz"
cp -f "$INITRD" "$DEST/initrd.img"
sync

# Remove old Refraction OS Direct entries ONLY (GRUB & Windows Boot Manager stay untouched!)
for bnum in $(efibootmgr | awk '/Refraction OS Direct/ {gsub(/^Boot|\*.*$/, "", $1); print $1}'); do
  efibootmgr -b "$bnum" -B >/dev/null 2>&1 || true
done

CMDLINE="root=UUID=${ROOT_UUID} ro initrd=\\EFI\\refraction-direct\\initrd.img quiet splash loglevel=0 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
efibootmgr --create \
  --disk "$EFI_DISK" \
  --part "$EFI_PART" \
  --label "Refraction OS Direct" \
  --loader '\EFI\refraction-direct\vmlinuz' \
  --unicode "$CMDLINE" >/dev/null

echo "==> UEFI Direct Boot synced cleanly ($KVER -> $DEST; GRUB kept as fallback)."
EOF
chmod 755 /usr/local/sbin/refraction-sync-efistub

cat << 'EOF' > /etc/kernel/postinst.d/zz-refraction-efistub
#!/bin/bash
/usr/local/sbin/refraction-sync-efistub || true
EOF
chmod 755 /etc/kernel/postinst.d/zz-refraction-efistub

cat << 'EOF' > /etc/initramfs/post-update.d/zz-refraction-efistub
#!/bin/bash
/usr/local/sbin/refraction-sync-efistub || true
EOF
chmod 755 /etc/initramfs/post-update.d/zz-refraction-efistub

echo "==> Rebuilding initramfs with ShowDelay=0 & syncing UEFI Direct Boot..."
update-initramfs -u
/usr/local/sbin/refraction-sync-efistub || true

# ------------------------------------------------------------------------------
# 4. Native 60 FPS Top Dynamic Island (Retires Waybar + Audio Switcher + Caffeine)
# ------------------------------------------------------------------------------
echo "==> [4/6] Installing Native 60 FPS Top Dynamic Island (retiring Waybar)..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-topbar.py
#!/usr/bin/env python3
import fcntl
import glob
import json
import math
import os
import re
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
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell, Pango, PangoCairo

RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
LOCK_FILE = os.path.join(RUNTIME_DIR, "refraction-topbar.lock")
CAFFEINE_FLAG = os.path.join(RUNTIME_DIR, "refraction-caffeine.on")

WIN_H = 54
PILL_H = 34
MARGIN_TOP = 8
TOP_GUARD_PX = 50


class Spring:
    __slots__ = ("val", "vel", "stiffness", "damping")

    def __init__(self, initial=0.0, stiffness=380.0, damping=32.0):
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


def rounded_rect(cr, x, y, w, h, r):
    r = max(0.0, min(r, w / 2.0, h / 2.0))
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2.0, 0.0)
    cr.arc(x + w - r, y + h - r, r, 0.0, math.pi / 2.0)
    cr.arc(x + r, y + h - r, r, math.pi / 2.0, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    cr.close_path()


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


def query_top_blocked(sw, sh, half_w):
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

        cl = (sw / 2.0) - half_w
        cr = (sw / 2.0) + half_w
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
                if (vx + vw) > cl and vx < cr:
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


def list_audio_sinks():
    sinks = []
    try:
        out = subprocess.run(["wpctl", "status"], capture_output=True, text=True, timeout=2).stdout
        in_audio = False
        in_sinks = False
        for raw_line in out.splitlines():
            clean = raw_line.replace("│", " ").replace("├", " ").replace("─", " ").replace("└", " ")
            s = clean.strip()
            if s == "Audio":
                in_audio = True
                continue
            if in_audio and s in ("Video", "Settings"):
                break
            if in_audio and s.startswith("Sinks:"):
                in_sinks = True
                continue
            if in_sinks:
                if not s or s.endswith(":"):
                    in_sinks = False
                    continue
                m = re.match(r"^(\*?)\s*(\d+)\.\s+(.+?)(?:\s+\[.*\])?$", s)
                if m:
                    sinks.append({"id": m.group(2), "name": m.group(3).strip(), "active": m.group(1) == "*"})
    except Exception:
        pass
    return sinks


def get_volume_state():
    try:
        out = subprocess.run(
            ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"],
            capture_output=True, text=True, timeout=1.5,
        ).stdout
        m = re.search(r"([0-9]+\.[0-9]+)", out)
        pct = int(round(float(m.group(1)) * 100)) if m else 50
        muted = "MUTED" in out
        return max(0, min(100, pct)), muted
    except Exception:
        return 50, False


def read_system_telemetry():
    # Clock
    clock_str = time.strftime("%H:%M")

    # Volume
    vol_pct, vol_muted = get_volume_state()

    # Battery
    bat_pct, bat_charging = None, False
    for bat in sorted(glob.glob("/sys/class/power_supply/BAT*")):
        try:
            bat_pct = int(open(os.path.join(bat, "capacity"), encoding="utf-8").read().strip())
            st = open(os.path.join(bat, "status"), encoding="utf-8").read().strip()
            bat_charging = st in ("Charging", "Full")
            break
        except Exception:
            continue

    # Wi-Fi
    wifi_on = False
    wifi_ssid = ""
    try:
        out = subprocess.run(
            ["nmcli", "-t", "-f", "ACTIVE,SSID", "dev", "wifi"],
            capture_output=True, text=True, timeout=1.5,
        ).stdout
        for line in out.splitlines():
            if line.startswith("yes:"):
                wifi_on = True
                wifi_ssid = line.split(":", 1)[1].strip()
                break
    except Exception:
        pass

    # MPRIS Media
    media_txt = ""
    media_playing = False
    try:
        st = subprocess.run(["playerctl", "status"], capture_output=True, text=True, timeout=1.0).stdout.strip()
        if st in ("Playing", "Paused"):
            media_playing = (st == "Playing")
            title = subprocess.run(
                ["playerctl", "metadata", "--format", "{{title}}"],
                capture_output=True, text=True, timeout=1.0,
            ).stdout.strip()
            if title:
                media_txt = title[:20] + ("…" if len(title) > 20 else "")
    except Exception:
        pass

    caffeine_on = os.path.exists(CAFFEINE_FLAG)
    return {
        "clock": clock_str,
        "vol_pct": vol_pct,
        "vol_muted": vol_muted,
        "bat_pct": bat_pct,
        "bat_charging": bat_charging,
        "wifi_on": wifi_on,
        "wifi_ssid": wifi_ssid,
        "media_txt": media_txt,
        "media_playing": media_playing,
        "caffeine": caffeine_on,
    }


class AudioFlyout(Gtk.Window):
    """Frosted inline Volume + PipeWire Output Device Switcher."""

    def __init__(self, topbar):
        super().__init__()
        self.topbar = topbar
        self.pal = refraction_theme.get_palette()
        self.updating_slider = False

        self.set_title("refraction-audio-flyout")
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
        GtkLayerShell.set_namespace(self, "refraction-audio-flyout")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        self.css_provider = Gtk.CssProvider()
        self.apply_css()

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.set_halign(Gtk.Align.CENTER)
        outer.set_valign(Gtk.Align.START)
        outer.set_margin_top(MARGIN_TOP + PILL_H + 8)
        self.add(outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        self.card.set_size_request(310, -1)
        self.card.get_style_context().add_class("af-card")
        outer.pack_start(self.card, False, False, 0)

        # Header + Mute toggle
        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        title = Gtk.Label(label="Sound & Output")
        title.set_xalign(0)
        title.get_style_context().add_class("af-title")
        hdr.pack_start(title, True, True, 0)

        self.mute_btn = Gtk.Button(label="Mute")
        self.mute_btn.get_style_context().add_class("af-pill")
        self.mute_btn.connect("clicked", self.on_mute)
        hdr.pack_end(self.mute_btn, False, False, 0)
        self.card.pack_start(hdr, False, False, 0)

        # Live Volume Slider
        vol_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 2)
        self.scale.set_draw_value(False)
        self.scale.connect("value-changed", self.on_slider)
        vol_row.pack_start(self.scale, True, True, 0)
        self.pct_lbl = Gtk.Label(label="50%")
        self.pct_lbl.set_width_chars(4)
        self.pct_lbl.get_style_context().add_class("af-sub")
        vol_row.pack_end(self.pct_lbl, False, False, 0)
        self.card.pack_start(vol_row, False, False, 0)

        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        sep.get_style_context().add_class("af-sep")
        self.card.pack_start(sep, False, False, 0)

        dev_hdr = Gtk.Label(label="Output Device")
        dev_hdr.set_xalign(0)
        dev_hdr.get_style_context().add_class("af-sub")
        self.card.pack_start(dev_hdr, False, False, 0)

        self.sink_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.card.pack_start(self.sink_box, False, False, 0)

        mixer_btn = Gtk.Button(label="App Volume Mixer…")
        mixer_btn.get_style_context().add_class("af-pill")
        mixer_btn.connect("clicked", self.on_open_mixer)
        self.card.pack_end(mixer_btn, False, False, 2)

        self.connect("button-press-event", self.on_bg_click)
        self.connect("key-press-event", self.on_key)
        self.refresh_state()
        self.show_all()

    def apply_css(self):
        p = self.pal
        css = f"""
        window {{ background-color: rgba(0, 0, 0, 0.01); }}
        .af-card {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: 15px;
            padding: 14px 16px;
            box-shadow: 0 18px 44px rgba(0, 0, 0, 0.48);
        }}
        .af-title {{ font-family: "Inter", sans-serif; font-size: 13.5px; font-weight: 600; color: {p['fg']}; }}
        .af-sub {{ font-family: "Inter", sans-serif; font-size: 11.5px; color: {p['sub']}; }}
        .af-sep {{ background: {p['border_css']}; min-height: 1px; }}
        .af-pill {{
            background: {p['input_bg']};
            color: {p['fg']};
            border: 1px solid {p['border_css']};
            border-radius: 9px;
            padding: 5px 10px;
            font-family: "Inter", sans-serif;
            font-size: 11.5px;
            box-shadow: none;
        }}
        .af-pill:hover {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        .af-sink {{
            background: {p['card_css']};
            color: {p['fg']};
            border: 1px solid {p['border_css']};
            border-radius: 10px;
            padding: 7px 10px;
            font-family: "Inter", sans-serif;
            font-size: 12px;
            box-shadow: none;
        }}
        .af-sink:hover {{ background: {p['card_hover_css']}; }}
        .af-sink-active {{ border-color: {p['accent']}; background: {p['card_hover_css']}; font-weight: 600; }}
        scale trough {{ background: {p['input_bg']}; border-radius: 4px; min-height: 6px; }}
        scale highlight {{ background: {p['accent']}; border-radius: 4px; }}
        scale slider {{ background: {p['fg']}; border-radius: 8px; min-width: 14px; min-height: 14px; }}
        """
        self.css_provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), self.css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def refresh_state(self):
        pct, muted = get_volume_state()
        self.updating_slider = True
        self.scale.set_value(pct)
        self.updating_slider = False
        self.pct_lbl.set_text("Mute" if muted else f"{pct}%")
        self.mute_btn.set_label("Unmute" if muted else "Mute")

        for c in self.sink_box.get_children():
            self.sink_box.remove(c)
        sinks = list_audio_sinks()
        if not sinks:
            lbl = Gtk.Label(label="Default Audio Output")
            lbl.get_style_context().add_class("af-sub")
            self.sink_box.pack_start(lbl, False, False, 0)
        else:
            for sk in sinks:
                prefix = "●  " if sk["active"] else "○  "
                name = sk["name"][:32] + ("…" if len(sk["name"]) > 32 else "")
                btn = Gtk.Button(label=prefix + name)
                btn.set_halign(Gtk.Align.FILL)
                btn.get_style_context().add_class("af-sink")
                if sk["active"]:
                    btn.get_style_context().add_class("af-sink-active")
                btn.connect("clicked", self.on_select_sink, sk["id"])
                self.sink_box.pack_start(btn, False, False, 0)
        self.sink_box.show_all()

    def on_slider(self, scale):
        if self.updating_slider:
            return
        pct = int(round(scale.get_value()))
        self.pct_lbl.set_text(f"{pct}%")
        subprocess.Popen(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.Popen(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{pct}%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.topbar.trigger_telemetry_refresh()

    def on_mute(self, btn):
        subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.refresh_state()
        self.topbar.trigger_telemetry_refresh()

    def on_select_sink(self, btn, sink_id):
        subprocess.run(["wpctl", "set-default", str(sink_id)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.refresh_state()
        self.topbar.trigger_telemetry_refresh()

    def on_open_mixer(self, btn):
        subprocess.Popen(["pavucontrol"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        self.close_self()

    def close_self(self):
        self.topbar.on_flyout_closed()
        self.destroy()

    def on_bg_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            alloc = self.card.get_allocation()
            if not (cx <= event.x <= cx + alloc.width and cy <= event.y <= cy + alloc.height):
                self.close_self()
                return True
        return False

    def on_key(self, widget, event):
        if event.keyval == Gdk.KEY_Escape:
            self.close_self()
            return True
        return False


class TopDynamicIsland(Gtk.Window):
    def __init__(self):
        super().__init__()
        # Retire any legacy Waybar processes
        subprocess.run(["pkill", "-x", "waybar"], stderr=subprocess.DEVNULL)

        self.pal = refraction_theme.get_palette()
        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.set_title("refraction-topbar")
        self.set_app_paintable(True)
        self.set_decorated(False)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.TOP)
        GtkLayerShell.set_exclusive_zone(self, 0)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.TOP, True)
        GtkLayerShell.set_namespace(self, "refraction-topbar")

        self.area = Gtk.DrawingArea()
        self.area.add_events(
            Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.ENTER_NOTIFY_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
            | Gdk.EventMask.SCROLL_MASK
        )
        self.area.connect("draw", self.on_draw)
        self.area.connect("enter-notify-event", self.on_enter)
        self.area.connect("motion-notify-event", self.on_motion)
        self.area.connect("leave-notify-event", self.on_leave)
        self.area.connect("button-press-event", self.on_press)
        self.area.connect("scroll-event", self.on_scroll)
        self.add(self.area)

        self.telemetry = read_system_telemetry()
        self.segments = []  # list of {id, text, rect, accent_flag, warn_color}
        self.pill_w = 340.0
        self.cur_win_w = 0
        self.hover_seg = None
        self.pointer_inside = False
        self.flyout = None
        self.blocked = False
        self.pending_blocked = False
        self.pending_since = 0.0
        self.manual_force_show = False
        self.peek_until = 0.0
        self.hide_spring = Spring(0.0, stiffness=320.0, damping=30.0)
        self.last_input_hidden = None

        self.anim_timer_id = None
        self.last_frame_t = time.monotonic()

        self.rebuild_segments()
        self.show_all()
        GLib.idle_add(self.update_input_region)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.reload_theme))

        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.telemetry_loop, daemon=True).start()

    def wake_anim(self):
        if self.anim_timer_id is None:
            self.last_frame_t = time.monotonic()
            self.anim_timer_id = GLib.timeout_add(16, self.on_frame)

    def reload_theme(self):
        self.pal = refraction_theme.get_palette()
        self.area.queue_draw()
        return False

    def on_manual_toggle(self):
        self.manual_force_show = not self.manual_force_show
        self.wake_anim()
        return False

    def on_flyout_closed(self):
        self.flyout = None
        self.wake_anim()

    def trigger_telemetry_refresh(self):
        def w():
            t = read_system_telemetry()
            GLib.idle_add(self.apply_telemetry, t)
        threading.Thread(target=w, daemon=True).start()

    def telemetry_loop(self):
        while True:
            time.sleep(2.5)
            t = read_system_telemetry()
            GLib.idle_add(self.apply_telemetry, t)

    def apply_telemetry(self, t):
        self.telemetry = t
        self.rebuild_segments()
        self.area.queue_draw()
        return False

    def refresh_overlap_now(self):
        b = query_top_blocked(self.sw, self.sh, (self.pill_w / 2.0) + 18.0)
        now = time.monotonic()
        if b != self.pending_blocked:
            self.pending_blocked = b
            self.pending_since = now
            GLib.idle_add(self.wake_anim)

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
                self.refresh_overlap_now()
                while True:
                    hdr = recv_exact(s, 4)
                    if not hdr:
                        break
                    length = struct.unpack("<I", hdr)[0]
                    if not recv_exact(s, length):
                        break
                    self.refresh_overlap_now()
            except Exception:
                time.sleep(1.0)
            finally:
                if s is not None:
                    try:
                        s.close()
                    except Exception:
                        pass

    def measure_text(self, text, font_str="Inter Medium 9.5"):
        surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1)
        cr = cairo.Context(surf)
        lay = PangoCairo.create_layout(cr)
        lay.set_font_description(Pango.FontDescription(font_str))
        lay.set_text(text, -1)
        tw, th = lay.get_pixel_size()
        return float(tw), float(th)

    def rebuild_segments(self):
        t = self.telemetry
        items = []

        if t["media_txt"]:
            icon = "⏸" if t["media_playing"] else "▶"
            items.append({"id": "media", "text": f"{icon} {t['media_txt']}", "warn": None, "active": t["media_playing"]})

        # Caffeine / Study Keep-Awake pill
        items.append({"id": "caffeine", "text": "☕", "warn": (0.96, 0.72, 0.22) if t["caffeine"] else None, "active": t["caffeine"]})

        # Wi-Fi
        wifi_lbl = f"📶 {t['wifi_ssid'][:10]}" if (t["wifi_on"] and t["wifi_ssid"]) else ("📶" if t["wifi_on"] else "⚠ Wi-Fi")
        items.append({"id": "wifi", "text": wifi_lbl, "warn": None, "active": False})

        # Volume + Output Switcher
        v_icon = "🔇" if (t["vol_muted"] or t["vol_pct"] <= 0) else "🔊"
        v_txt = f"{v_icon} {t['vol_pct']}%" if not t["vol_muted"] else "🔇 Mute"
        items.append({"id": "volume", "text": v_txt, "warn": None, "active": self.flyout is not None})

        # Battery
        if t["bat_pct"] is not None:
            bolt = "⚡" if t["bat_charging"] else ""
            warn = None
            if not t["bat_charging"]:
                if t["bat_pct"] <= 10:
                    warn = (0.95, 0.32, 0.32)
                elif t["bat_pct"] <= 20:
                    warn = (0.96, 0.72, 0.22)
            items.append({"id": "battery", "text": f"{bolt}{t['bat_pct']}%", "warn": warn, "active": False})

        # Clock + Control Center
        items.append({"id": "clock", "text": f"{t['clock']}  ☰", "warn": None, "active": False})

        pad_x = 8.0
        gap = 4.0
        widths = [self.measure_text(it["text"])[0] + 16.0 for it in items]
        total_w = pad_x * 2 + sum(widths) + gap * max(0, len(items) - 1)
        self.pill_w = max(240.0, total_w)

        want_w = int(self.pill_w) + 32
        if want_w != self.cur_win_w:
            self.cur_win_w = want_w
            self.set_size_request(want_w, WIN_H)
            self.resize(want_w, WIN_H)
            self.last_input_hidden = None
            GLib.idle_add(self.update_input_region)

        pill_x = (self.cur_win_w - self.pill_w) / 2.0
        x = pill_x + pad_x
        segs = []
        for it, w in zip(items, widths):
            segs.append({**it, "x": x, "w": w})
            x += w + gap
        self.segments = segs

    def update_input_region(self):
        if not self.get_realized():
            return False
        is_hidden = (self.hide_spring.val >= 0.88) and (self.flyout is None)
        if is_hidden == self.last_input_hidden:
            return False
        self.last_input_hidden = is_hidden
        if is_hidden:
            # Narrow 4px top-center trigger strip so floating/maximized corner buttons are 100% clear
            tw = min(self.cur_win_w, 260)
            tx = max(0, (self.cur_win_w - tw) // 2)
            self.input_shape_combine_region(cairo.Region(cairo.RectangleInt(tx, 0, tw, 4)))
        else:
            self.input_shape_combine_region(None)
        return False

    def hit_test(self, px, py):
        hp = max(0.0, min(1.0, self.hide_spring.val))
        pill_y = MARGIN_TOP - (PILL_H + MARGIN_TOP + 6) * (hp ** 1.45)
        if py < pill_y - 4 or py > pill_y + PILL_H + 6:
            return None
        for seg in self.segments:
            if seg["x"] <= px <= seg["x"] + seg["w"]:
                return seg["id"]
        return None

    def on_enter(self, widget, event):
        self.pointer_inside = True
        self.peek_until = time.monotonic() + 2.5
        self.on_motion(widget, event)
        return False

    def on_motion(self, widget, event):
        self.pointer_inside = True
        if self.blocked:
            self.peek_until = time.monotonic() + 2.5
        sid = self.hit_test(event.x, event.y)
        if sid != self.hover_seg:
            self.hover_seg = sid
            self.area.queue_draw()
        self.wake_anim()
        return False

    def on_leave(self, widget, event):
        if event.detail == Gdk.NotifyType.INFERIOR:
            return False
        self.pointer_inside = False
        self.hover_seg = None
        self.wake_anim()
        self.area.queue_draw()
        return False

    def toggle_caffeine(self):
        if os.path.exists(CAFFEINE_FLAG):
            try:
                os.unlink(CAFFEINE_FLAG)
            except Exception:
                pass
            subprocess.Popen(["systemctl", "--user", "start", "refraction-idle.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.Popen(["notify-send", "-t", "2200", "Keep-Awake Off", "Auto-lock resumed."], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            try:
                open(CAFFEINE_FLAG, "w", encoding="utf-8").write("on\n")
            except Exception:
                pass
            subprocess.Popen(["systemctl", "--user", "stop", "refraction-idle.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.Popen(["notify-send", "-t", "2200", "Keep-Awake On", "Screen will stay awake during study."], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.trigger_telemetry_refresh()

    def on_press(self, widget, event):
        sid = self.hit_test(event.x, event.y)
        if sid is None:
            return False
        if sid == "media":
            cmd = ["playerctl", "next"] if event.button == 3 else ["playerctl", "play-pause"]
            subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            GLib.timeout_add(180, lambda: (self.trigger_telemetry_refresh(), False)[1])
        elif sid == "caffeine" and event.button == 1:
            self.toggle_caffeine()
        elif sid == "wifi" and event.button == 1:
            subprocess.Popen(["/usr/local/bin/refraction-wifi"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        elif sid == "volume":
            if event.button == 3:
                subprocess.Popen(["/usr/local/bin/refraction-volume", "mute"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                GLib.timeout_add(140, lambda: (self.trigger_telemetry_refresh(), False)[1])
            elif event.button == 1:
                if self.flyout is not None:
                    self.flyout.close_self()
                else:
                    self.flyout = AudioFlyout(self)
                    self.wake_anim()
        elif sid in ("clock", "battery") and event.button == 1:
            subprocess.Popen(["swaync-client", "-t", "-sw"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return True

    def on_scroll(self, widget, event):
        sid = self.hit_test(event.x, event.y)
        if sid == "volume":
            if event.direction == Gdk.ScrollDirection.UP:
                subprocess.Popen(["/usr/local/bin/refraction-volume", "up"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            elif event.direction == Gdk.ScrollDirection.DOWN:
                subprocess.Popen(["/usr/local/bin/refraction-volume", "down"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            GLib.timeout_add(140, lambda: (self.trigger_telemetry_refresh(), False)[1])
            return True
        return False

    def on_frame(self):
        now = time.monotonic()
        dt = min(0.032, max(0.004, now - self.last_frame_t))
        self.last_frame_t = now
        keep_alive = False
        changed = False

        if self.pending_blocked != self.blocked:
            if (now - self.pending_since) >= 0.14:
                self.blocked = self.pending_blocked
            else:
                keep_alive = True

        # NEVER hides while pointer is inside the island or Audio flyout is open!
        want_show = (
            (not self.blocked)
            or self.manual_force_show
            or self.pointer_inside
            or (self.flyout is not None)
            or (now < self.peek_until)
        )
        if self.blocked and not self.pointer_inside and (now < self.peek_until):
            keep_alive = True

        was_hidden = self.hide_spring.val >= 0.88
        self.hide_spring.stiffness = 400.0 if want_show else 250.0
        if self.hide_spring.step(0.0 if want_show else 1.0, dt):
            changed = True
        now_hidden = self.hide_spring.val >= 0.88
        if was_hidden != now_hidden:
            self.update_input_region()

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

        vis_alpha = max(0.0, 1.0 - hp)
        pill_x = (self.cur_win_w - self.pill_w) / 2.0
        pill_y = MARGIN_TOP - (PILL_H + MARGIN_TOP + 6) * (hp ** 1.45)

        p = self.pal
        is_light = p["is_light"]
        op = p["opacity"]
        gr, gg, gb = p["glass_rgb"]
        br, bg, bb = p["border_rgb"]
        fr, fg, fb = p["fg_rgb"]
        ar, ag, ab = p["accent_rgb"]

        # Drop shadow + Frosted pill
        rounded_rect(cr, pill_x, pill_y + 2, self.pill_w, PILL_H, PILL_H / 2.0)
        cr.set_source_rgba(0.0, 0.0, 0.0, (0.18 if is_light else 0.36) * vis_alpha)
        cr.fill()

        rounded_rect(cr, pill_x, pill_y, self.pill_w, PILL_H, PILL_H / 2.0)
        cr.set_source_rgba(gr, gg, gb, min(0.95, op + 0.06) * vis_alpha)
        cr.fill_preserve()

        cr.set_line_width(1.0)
        cr.set_source_rgba(br, bg, bb, 0.14 * vis_alpha)
        cr.stroke()

        for seg in self.segments:
            sx, sw = seg["x"], seg["w"]
            is_hov = (seg["id"] == self.hover_seg)
            if is_hov or seg["active"]:
                rounded_rect(cr, sx, pill_y + 4, sw, PILL_H - 8, 12.0)
                if seg["warn"] is not None:
                    wr, wg, wb = seg["warn"]
                    cr.set_source_rgba(wr, wg, wb, (0.26 if is_hov else 0.18) * vis_alpha)
                elif seg["active"]:
                    cr.set_source_rgba(ar, ag, ab, (0.28 if is_hov else 0.18) * vis_alpha)
                else:
                    cr.set_source_rgba(br, bg, bb, 0.12 * vis_alpha)
                cr.fill()

            lay = PangoCairo.create_layout(cr)
            lay.set_font_description(Pango.FontDescription("Inter Medium 9.5"))
            lay.set_text(seg["text"], -1)
            tw, th = lay.get_pixel_size()
            cr.move_to(sx + (sw - tw) / 2.0, pill_y + (PILL_H - th) / 2.0)
            if seg["warn"] is not None:
                wr, wg, wb = seg["warn"]
                cr.set_source_rgba(wr, wg, wb, 0.96 * vis_alpha)
            else:
                cr.set_source_rgba(fr, fg, fb, 0.94 * vis_alpha)
            PangoCairo.show_layout(cr, lay)

        return False


if __name__ == "__main__":
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = TopDynamicIsland()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-topbar.py

# Auto-disable Caffeine if battery drops <= 20% while discharging
python3 - << 'PYEOF'
import os
p = "/usr/local/lib/refraction/refraction-battery-guard.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "refraction-caffeine.on" not in src:
        hook = '''                    warned_20 = True
                    cflag = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-caffeine.on")
                    if os.path.exists(cflag):
                        try:
                            os.unlink(cflag)
                        except Exception:
                            pass
                        subprocess.Popen(["systemctl", "--user", "start", "refraction-idle.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)'''
        src = src.replace("                    warned_20 = True", hook, 1)
        with open(p, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 5. Full Dark/Light Theme Unification (Wi-Fi, Bluetooth, Power & Studio Apply)
# ------------------------------------------------------------------------------
echo "==> [5/6] Unifying Dark & Light theme across Wi-Fi, Bluetooth, Power & Studio..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-power.py
#!/usr/bin/env python3
import subprocess
import sys
import gi

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GtkLayerShell


class PowerOverlay(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.pal = refraction_theme.get_palette()
        self.set_title("refraction-power")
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
        GtkLayerShell.set_namespace(self, "refraction-power")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        self.apply_css()

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.set_halign(Gtk.Align.CENTER)
        outer.set_valign(Gtk.Align.CENTER)
        self.add(outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        self.card.set_size_request(380, -1)
        self.card.get_style_context().add_class("pw-card")
        outer.pack_start(self.card, False, False, 0)

        title = Gtk.Label(label="Power")
        title.get_style_context().add_class("pw-title")
        self.card.pack_start(title, False, False, 0)

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        row.set_homogeneous(True)
        for label, cmd, danger in (
            ("Lock", ["/usr/local/bin/refraction-lock"], False),
            ("Sleep", ["systemctl", "suspend"], False),
            ("Restart", ["/usr/local/bin/refraction-shutdown-ui", "reboot"], False),
            ("Shut Down", ["/usr/local/bin/refraction-shutdown-ui", "poweroff"], True),
        ):
            btn = Gtk.Button(label=label)
            btn.get_style_context().add_class("pw-btn")
            if danger:
                btn.get_style_context().add_class("pw-danger")
            btn.connect("clicked", self.on_run, cmd)
            row.pack_start(btn, True, True, 0)
        self.card.pack_start(row, False, False, 0)

        cancel = Gtk.Button(label="Cancel")
        cancel.get_style_context().add_class("pw-cancel")
        cancel.connect("clicked", lambda b: Gtk.main_quit())
        self.card.pack_end(cancel, False, False, 0)

        self.connect("button-press-event", self.on_bg_click)
        self.connect("key-press-event", self.on_key)
        self.show_all()

    def apply_css(self):
        p = self.pal
        provider = Gtk.CssProvider()
        css = f"""
        window {{ background-color: rgba(8, 12, 18, 0.36); }}
        .pw-card {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: {p['radius']}px;
            padding: 20px;
            box-shadow: 0 22px 54px rgba(0, 0, 0, 0.55);
        }}
        .pw-title {{ font-family: "Inter", sans-serif; font-size: 16px; font-weight: 600; color: {p['fg']}; }}
        .pw-btn {{
            background: {p['card_css']};
            color: {p['fg']};
            border: 1px solid {p['border_css']};
            border-radius: 11px;
            padding: 12px 6px;
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
            font-weight: 500;
            box-shadow: none;
            transition: all 110ms ease;
        }}
        .pw-btn:hover {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        .pw-danger:hover {{ background: rgba(220, 38, 38, 0.28); border-color: rgba(239, 68, 68, 0.65); }}
        .pw-cancel {{
            background: transparent;
            color: {p['sub']};
            border: 1px solid {p['border_css']};
            border-radius: 9px;
            padding: 6px;
            font-family: "Inter", sans-serif;
            font-size: 12px;
            box-shadow: none;
        }}
        .pw-cancel:hover {{ color: {p['fg']}; background: {p['card_css']}; }}
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def on_run(self, btn, cmd):
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        Gtk.main_quit()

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
        if event.keyval == Gdk.KEY_Escape:
            Gtk.main_quit()
            return True
        return False


if __name__ == "__main__":
    win = PowerOverlay()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-power.py

# Theme Wi-Fi, Bluetooth & Refraction Studio dynamically from refraction_theme.py
python3 - << 'PYEOF'
import os
import re

def inject_theme_header(path, css_builder):
    if not os.path.exists(path):
        return
    with open(path, "r", encoding="utf-8") as f:
        src = f.read()
    if "refraction_theme" not in src:
        src = src.replace("import gi", 'import sys\nsys.path.insert(0, "/usr/local/lib/refraction")\nimport refraction_theme\nimport gi', 1)
    if re.search(r"    def apply_css\(self\):", src):
        src = re.sub(r"    def apply_css\(self\):[\s\S]*?(?=\n    def |\nclass |\nif __name__)", css_builder, src, count=1)
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)

wifi_bt_css = '''    def apply_css(self):
        p = refraction_theme.get_palette()
        provider = Gtk.CssProvider()
        css = f"""
        window {{ background-color: {p['win_bg']}; color: {p['fg']}; font-family: "Inter", sans-serif; }}
        headerbar {{ background: {p['header_bg']}; color: {p['fg']}; border-bottom: 1px solid {p['border_css']}; box-shadow: none; }}
        list, listbox, row {{ background: transparent; color: {p['fg']}; }}
        row {{ border-radius: 10px; padding: 6px; margin: 2px 0; }}
        row:hover {{ background: {p['card_hover_css']}; }}
        entry {{ background: {p['input_bg']}; color: {p['fg']}; border: 1px solid {p['border_css']}; border-radius: 9px; padding: 6px 10px; }}
        entry:focus {{ border-color: {p['accent']}; }}
        button {{ background: {p['input_bg']}; color: {p['fg']}; border: 1px solid {p['border_css']}; border-radius: 9px; padding: 6px 12px; box-shadow: none; transition: all 110ms ease; }}
        button:hover {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        button:active {{ opacity: 0.82; }}
        label {{ color: {p['fg']}; }}
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
'''

inject_theme_header("/usr/local/lib/refraction/refraction-wifi.py", wifi_bt_css)
inject_theme_header("/usr/local/lib/refraction/refraction-bluetooth.py", wifi_bt_css)
PYEOF

# Cleanly update refraction-apply-theme to signal all v2.2 native services & sync Studio widget toggles
python3 - << 'PYEOF'
import os

p = "/usr/local/bin/refraction-apply-theme"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    src = src.replace("refraction-autohide.py", "refraction-topbar.py")
    if "refraction-start-nightlight" not in src:
        src = src.rstrip() + '\n\n# v2.2.0 live signal sync\nimport subprocess as _sp\nfor _p in ("refraction-dock.py", "refraction-topbar.py", "refraction-osd.py", "refraction-desktop-menu.py"):\n    _sp.run(["pkill", "-SIGHUP", "-f", _p], stderr=_sp.DEVNULL)\n_sp.Popen(["/usr/local/bin/refraction-start-nightlight"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL)\n'
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 6. Wire Native Top Island, DISPLAY Import & Edge/Thunar Preload Into Session
# ------------------------------------------------------------------------------
echo "==> [6/6] Updating systemd --user units, session boot & Win+B shortcut..."

cat << 'EOF' > /etc/systemd/user/refraction-topbar.service
[Unit]
Description=Refraction OS Native 60 FPS Top Dynamic Island
PartOf=refraction-session.target
After=refraction-session.target

[Service]
Nice=-5
ExecStart=/usr/local/lib/refraction/refraction-topbar.py
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-thunar.service
[Unit]
Description=Thunar Fast-Open File Manager Daemon
PartOf=refraction-session.target
After=refraction-session.target

[Service]
Environment=GDK_BACKEND=wayland
Environment=NO_AT_BRIDGE=1
ExecStart=/usr/bin/thunar --daemon
Restart=on-failure
RestartSec=2
EOF

# Ordered session boot: imports DISPLAY + WAYLAND_DISPLAY into systemd --user, launches Edge Startup Boost
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
# 1. Open fullscreen Sign-In screen immediately on Frame 0
/usr/local/lib/refraction/refraction-signin.py &
sleep 0.2

# 2. Ensure WAYFIRE_SOCKET & XWayland DISPLAY are resolved and exported into systemd --user
if [ -z "${WAYFIRE_SOCKET:-}" ]; then
  WAYFIRE_SOCKET=$(ls -1 /run/user/"$(id -u)"/wayfire-wayland-*.socket /tmp/wayfire-wayland-*.socket 2>/dev/null | tail -n 1 || true)
  export WAYFIRE_SOCKET
fi
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|' || true)
  export DISPLAY="${XDISP:-:0}"
fi

systemctl --user import-environment \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  DBUS_SESSION_BUS_ADDRESS LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD \
  MESA_SHADER_CACHE_MAX_SIZE mesa_glthread XCURSOR_SIZE 2>/dev/null || true

dbus-update-activation-environment --systemd \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE >/dev/null 2>&1 || true

# 3. Wallpaper & GTK/gsettings sync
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

# 4. Start all self-healing shell services
systemctl --user daemon-reload 2>/dev/null || true
systemctl --user restart refraction-session.target 2>/dev/null || true

# 5. Restore Night Light, warm Files/Edge in RAM, and activate Edge Startup Boost
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
ionice -c 3 nice -n 19 /usr/local/lib/refraction/refraction-preloader.py >/dev/null 2>&1 &
/usr/local/bin/refraction-edge-boost >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

# Update Win+B bars toggle in wayfire.ini to signal refraction-topbar.py + refraction-dock.py
for wf in "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini"; do
  if [ -f "$wf" ]; then
    sed -i 's|refraction-autohide.py|refraction-topbar.py|g' "$wf"
  fi
done

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Syntax-check every updated Python script before finishing
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-topbar.py \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-shutdown-ui.py \
  /usr/local/lib/refraction/refraction-power.py \
  /usr/local/lib/refraction/refraction-wifi.py \
  /usr/local/lib/refraction/refraction-bluetooth.py \
  /usr/local/lib/refraction/refraction-battery-guard.py \
  /usr/local/lib/refraction/refraction-preloader.py

echo "=== [Refraction OS v2.2.0] Installed cleanly — click Restart Now to boot into v2.2! ==="
