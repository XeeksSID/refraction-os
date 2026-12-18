#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v2.1.0] Two-Window Peek Fix, Core Hardening & Hardware Polish ==="

mkdir -p "$USER_CFG/refraction" "$SKEL_CFG/refraction" \
         /usr/local/lib/refraction /etc/systemd/user /etc/systemd/user.conf.d \
         /etc/pipewire/pipewire.conf.d /etc/fonts /etc/tlp.d \
         /etc/brave/policies/managed /etc/opt/edge/policies/managed

# ------------------------------------------------------------------------------
# 1. Stop Surprise Debian HDD Background Storms + Crisp Fonts + Anti-Crackle Audio
# ------------------------------------------------------------------------------
echo "==> [1/6] Silencing background HDD timers, tuning audio, fonts & TLP amdgpu..."

# Disable automatic background APT/man-db disk storms (Refraction Update handles upgrades)
for t in man-db.timer apt-daily-upgrade.timer; do
  systemctl disable --now "$t" 2>/dev/null || true
done

# Throttle remaining periodic maintenance timers to idle I/O on AC power only
for svc in apt-daily.service dpkg-db-backup.service e2scrub_all.service; do
  if systemctl list-unit-files "$svc" 2>/dev/null | grep -q "$svc"; then
    mkdir -p "/etc/systemd/system/${svc}.d"
    cat << 'EOF' > "/etc/systemd/system/${svc}.d/99-refraction-idle.conf"
[Unit]
ConditionACPower=true

[Service]
Nice=19
IOSchedulingClass=idle
EOF
  fi
done

# Clean TLP config compatible with amdgpu (Bristol Ridge / Radeon R5) + Toshiba HDD
cat << 'EOF' > /etc/tlp.d/99-refraction-snappy.conf
CPU_SCALING_GOVERNOR_ON_AC=schedutil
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
systemctl restart tlp.service 2>/dev/null || true

# PipeWire anti-crackle buffer for dual-core CPU during 1.5x/2x video lectures
cat << 'EOF' > /etc/pipewire/pipewire.conf.d/99-refraction-audio.conf
context.properties = {
    default.clock.min-quantum = 1024
}
EOF

# Crisp ClearType-like subpixel font rendering on laptop panels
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

# Enable automatic 15-minute Tab Sleeping (Memory Saver) on Brave & Edge (Rewards untouched)
python3 - << 'PYEOF'
import json
import os

brave_pol = "/etc/brave/policies/managed/refraction.json"
data = {}
if os.path.exists(brave_pol):
    try:
        with open(brave_pol, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception:
        data = {}
data["HighEfficiencyModeEnabled"] = True
data["HighEfficiencyModeTimeBeforeDiscardInMinutes"] = 15
with open(brave_pol, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)

edge_pol = "/etc/opt/edge/policies/managed/refraction.json"
edata = {}
if os.path.exists(edge_pol):
    try:
        with open(edge_pol, "r", encoding="utf-8") as f:
            edata = json.load(f)
    except Exception:
        edata = {}
edata["SleepingTabsEnabled"] = True
edata["SleepingTabsTimeout"] = 900
edata["HardwareAccelerationModeEnabled"] = True
with open(edge_pol, "w", encoding="utf-8") as f:
    json.dump(edata, f, indent=2)
PYEOF

# Right-size RAM browser disk caches (128 MB Brave / 128 MB Edge / 80 MB Gemini)
sed -i 's/--disk-cache-size=209715200/--disk-cache-size=134217728/g' /usr/local/bin/refraction-brave /usr/local/bin/refraction-edge 2>/dev/null || true
sed -i 's/--disk-cache-size=157286400/--disk-cache-size=83886080/g' /usr/local/bin/refraction-gemini 2>/dev/null || true

# ------------------------------------------------------------------------------
# 2. Permanent Two-Window Taskbar Peek Fix + Z-Order Desktop Peek (refraction-dock.py)
# ------------------------------------------------------------------------------
echo "==> [2/6] Deploying two-window Taskbar Peek & z-order Desktop Peek..."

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

# Dock geometry (compact 96px surface; Peek uses its own dedicated Layer-Shell window)
DOCK_WIN_H = 96
PILL_H = 56
MARGIN_BOTTOM = 10
SLOT_W = 50
PAD_X = 12
SEP_W = 14
DESK_PEEK_W = 18
BASE_ICON = 34.0

# Dedicated PeekWindow geometry (sits at margin_bottom = 66px, directly touching pill top)
PEEK_BRIDGE_H = 10
PEEK_CARD_W = 196
PEEK_CARD_H = 88
PEEK_CARD_GAP = 8
PEEK_PAD = 8
PEEK_PANEL_H = PEEK_CARD_H + PEEK_PAD * 2
PEEK_WIN_H = PEEK_PANEL_H + PEEK_BRIDGE_H

DWELL_OPEN_SEC = 0.22
DWELL_DESKTOP_SEC = 0.30
PEEK_GRACE_CLOSE_SEC = 0.35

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


class PeekWindow(Gtk.Window):
    """Dedicated Layer-Shell surface for Taskbar Peek (zero input-mask bugs, zero gap)."""

    def __init__(self, dock):
        super().__init__()
        self.dock = dock
        self.item = None
        self.cards = []
        self.panel_w = PEEK_CARD_W + PEEK_PAD * 2
        self.hover_card = -1
        self.hover_close = -1
        self.visible_flag = False
        self.alpha = Spring(0.0, stiffness=460.0, damping=36.0)

        self.set_title("refraction-dock-peek")
        self.set_app_paintable(True)
        self.set_decorated(False)
        visual = self.get_screen().get_rgba_visual()
        if visual:
            self.set_visual(visual)

        GtkLayerShell.init_for_window(self)
        GtkLayerShell.set_layer(self, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_exclusive_zone(self, 0)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.BOTTOM, True)
        GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.LEFT, True)
        GtkLayerShell.set_margin(self, GtkLayerShell.Edge.BOTTOM, MARGIN_BOTTOM + PILL_H)
        GtkLayerShell.set_namespace(self, "refraction-dock-peek")

        self.area = Gtk.DrawingArea()
        self.area.add_events(
            Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.ENTER_NOTIFY_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
        )
        self.area.connect("draw", self.on_draw)
        self.area.connect("enter-notify-event", self.on_enter)
        self.area.connect("motion-notify-event", self.on_motion)
        self.area.connect("leave-notify-event", self.on_leave)
        self.area.connect("button-press-event", self.on_press)
        self.add(self.area)

    def show_for_item(self, item, screen_x):
        views = (item.get("views") or [])[:5]
        if not views:
            self.hide_now()
            return

        n = len(views)
        panel_w = PEEK_PAD * 2 + n * PEEK_CARD_W + (n - 1) * PEEK_CARD_GAP
        self.item = item
        self.panel_w = panel_w
        self.cards = []
        cx = PEEK_PAD
        cy = PEEK_PAD
        for v in views:
            close_r = (cx + PEEK_CARD_W - 24, cy + 6, 18, 18)
            self.cards.append({"view": v, "rect": (cx, cy, PEEK_CARD_W, PEEK_CARD_H), "close_rect": close_r})
            cx += PEEK_CARD_W + PEEK_CARD_GAP

        clamped_x = max(12, min(self.dock.sw - panel_w - 12, int(round(screen_x))))
        GtkLayerShell.set_margin(self, GtkLayerShell.Edge.LEFT, clamped_x)
        self.set_size_request(panel_w, PEEK_WIN_H)
        self.resize(panel_w, PEEK_WIN_H)

        if not self.visible_flag:
            self.visible_flag = True
            self.hover_card = -1
            self.hover_close = -1
            self.alpha.val = 0.0
            self.alpha.vel = 0.0
            self.show_all()
        self.area.queue_draw()

    def hide_now(self):
        if self.visible_flag:
            self.visible_flag = False
            self.dock.pointer_in_peek = False
            self.hover_card = -1
            self.hover_close = -1
            self.item = None
            self.cards = []
            self.hide()

    def hit_test(self, px, py):
        for idx, card in enumerate(self.cards):
            cx, cy, cw, ch = card["rect"]
            if cx <= px <= cx + cw and cy <= py <= cy + ch:
                clx, cly, clw, clh = card["close_rect"]
                if clx - 2 <= px <= clx + clw + 2 and cly - 2 <= py <= cly + clh + 2:
                    return (idx, idx)
                return (idx, -1)
        return (-1, -1)

    def on_enter(self, widget, event):
        now = time.monotonic()
        self.dock.pointer_in_peek = True
        self.dock.peek_close_at = 0.0
        self.dock.peek_bar_until = now + 3.5
        self.on_motion(widget, event)
        return False

    def on_motion(self, widget, event):
        now = time.monotonic()
        self.dock.pointer_in_peek = True
        self.dock.peek_close_at = 0.0
        self.dock.peek_bar_until = now + 3.5
        c_idx, cl_idx = self.hit_test(event.x, event.y)
        if c_idx != self.hover_card or cl_idx != self.hover_close:
            self.hover_card = c_idx
            self.hover_close = cl_idx
            self.area.queue_draw()
        self.dock.wake_anim()
        return False

    def on_leave(self, widget, event):
        if event.detail == Gdk.NotifyType.INFERIOR:
            return False
        self.dock.pointer_in_peek = False
        self.hover_card = -1
        self.hover_close = -1
        self.area.queue_draw()
        if not self.dock.pointer_in_dock and self.dock.peek_key is not None:
            self.dock.peek_close_at = time.monotonic() + PEEK_GRACE_CLOSE_SEC
        self.dock.wake_anim()
        return False

    def on_press(self, widget, event):
        c_idx, cl_idx = self.hit_test(event.x, event.y)
        if c_idx < 0 or c_idx >= len(self.cards):
            return True
        v = self.cards[c_idx]["view"]
        vid = v.get("id")
        if event.button == 2 or (event.button == 1 and cl_idx >= 0):
            threading.Thread(
                target=lambda: wf_call("window-rules/close-view", {"id": vid}),
                daemon=True,
            ).start()
        elif event.button == 1:
            self.dock.close_peek()
            def focus_win():
                if v.get("minimized"):
                    wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
                wf_call("window-rules/focus-view", {"id": vid})
            threading.Thread(target=focus_win, daemon=True).start()
        return True

    def on_draw(self, widget, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0, 0, 0, 0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        if not self.visible_flag or self.item is None:
            return False

        pa = max(0.0, min(1.0, self.alpha.val))
        if pa <= 0.01:
            return False

        p = self.dock.pal
        is_light = p["is_light"]
        ar, ag, ab = p["accent_rgb"]
        gr, gg, gb = p["glass_rgb"]
        br, bg, bb = p["border_rgb"]
        fr, fg, fb = p["fg_rgb"]

        pw = float(self.panel_w)
        ph = float(PEEK_PANEL_H)
        y_off = (1.0 - pa) * 7.0

        # Elevated glass Peek container (bottom 10px below ph is transparent hover bridge)
        rounded_rect(cr, 1, 2 + y_off, pw - 2, ph - 2, 14.0)
        cr.set_source_rgba(0.0, 0.0, 0.0, (0.20 if is_light else 0.42) * pa)
        cr.fill()

        rounded_rect(cr, 1, y_off, pw - 2, ph - 2, 14.0)
        cr.set_source_rgba(gr, gg, gb, 0.96 * pa)
        cr.fill_preserve()
        cr.set_line_width(1.0)
        cr.set_source_rgba(br, bg, bb, 0.16 * pa)
        cr.stroke()

        pit = self.item
        pb_small = self.dock.get_pixbuf(pit.get("icon", ""), pit.get("app_key", pit["key"]))

        for cidx, card in enumerate(self.cards):
            cx, cy, cw, ch = card["rect"]
            cy += y_off
            v = card["view"]
            is_chover = (cidx == self.hover_card)
            is_clhover = (cidx == self.hover_close)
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
                cr.set_source_rgba(ar, ag, ab, (0.72 if is_chover else 0.36) * pa)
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
            cly += y_off
            if is_clhover:
                rounded_rect(cr, clx, cly, clw, clh, 6.0)
                cr.set_source_rgba(0.88, 0.24, 0.26, 0.90 * pa)
                cr.fill()
            cr.set_line_width(1.4)
            if is_clhover:
                cr.set_source_rgba(1.0, 1.0, 1.0, 0.98 * pa)
            else:
                cr.set_source_rgba(fr, fg, fb, 0.56 * pa)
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
                status = "Click to restore" if is_vmin else "Click to switch"
            slay = PangoCairo.create_layout(cr)
            slay.set_font_description(Pango.FontDescription("Inter 8"))
            slay.set_text(status, -1)
            stw, sth = slay.get_pixel_size()
            cr.move_to(mx + (mw - stw) / 2.0, my + 15 + (mh - 15 - sth) / 2.0)
            cr.set_source_rgba(fr, fg, fb, (0.95 if is_chover else 0.65) * pa)
            PangoCairo.show_layout(cr, slay)

        return False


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
        self.pointer_in_dock = False
        self.pointer_in_peek = False
        self.dock_blocked = False
        self.manual_force_show = False
        self.peek_bar_until = 0.0
        self.hide_spring = Spring(0.0, stiffness=290.0, damping=29.0)
        self.menu_open = False
        self.cur_win_w = 0
        self.last_input_hidden = None

        # Dedicated Peek popup surface
        self.peek_key = None
        self.peek_close_at = 0.0
        self.peek_win = PeekWindow(self)

        # Desktop Peek state with saved active-window z-order restoration
        self.desktop_peek_vids = []
        self.desktop_peek_active = None
        self.desktop_locked_vids = []
        self.desktop_locked_active = None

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
        self.peek_win.area.queue_draw()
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
        self.ensure_window_size()

        # Keep open PeekWindow synced live if a window closes or changes title
        if self.peek_key is not None:
            idx = next((i for i, it in enumerate(self.items) if it["key"] == self.peek_key), -1)
            if idx < 0 or not self.items[idx]["views"]:
                self.close_peek()
            else:
                self.open_peek_for_idx(idx)

        self.wake_anim()
        self.area.queue_draw()
        return False

    def compute_layout(self):
        n_pinned = sum(1 for it in self.items if it["pinned"])
        n_dyn = len(self.items) - n_pinned
        has_sep = n_dyn > 0
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if has_sep else 0) + DESK_PEEK_W
        win_w = max(self.cur_win_w or 480, int(pill_w) + 32)
        pill_x = (win_w - pill_w) / 2.0
        base_y = DOCK_WIN_H - MARGIN_BOTTOM - PILL_H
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

    def ensure_window_size(self):
        n_dyn = sum(1 for it in self.items if not it["pinned"])
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if n_dyn > 0 else 0) + DESK_PEEK_W
        want_w = max(480, int(pill_w) + 32)
        if want_w != self.cur_win_w:
            self.cur_win_w = want_w
            self.set_size_request(want_w, DOCK_WIN_H)
            self.resize(want_w, DOCK_WIN_H)
            self.last_input_hidden = None
            GLib.idle_add(self.update_input_region)

    def update_input_region(self):
        """Uses Gtk.Widget.input_shape_combine_region (proper GTK3+LayerShell API) with 2 states only."""
        if not self.get_realized():
            return False
        is_hidden = (self.hide_spring.val >= 0.88) and (self.peek_key is None)
        if is_hidden == self.last_input_hidden:
            return False
        self.last_input_hidden = is_hidden

        pill_x, _, pill_w, _, _, _, _ = self.compute_layout()
        if is_hidden:
            reg = cairo.Region(cairo.RectangleInt(int(pill_x), DOCK_WIN_H - 4, max(1, int(pill_w)), 4))
            self.input_shape_combine_region(reg)
        else:
            # None restores full compact 96px dock surface cleanly with zero region bugs
            self.input_shape_combine_region(None)
        self.area.queue_draw()
        return False

    def open_peek_for_idx(self, idx):
        if idx < 0 or idx >= len(self.items):
            return
        it = self.items[idx]
        if it.get("is_start") or not it["views"]:
            return
        pill_x, _, pill_w, _, _, rects, _ = self.compute_layout()
        rx, _, rw, _ = rects[idx]
        pill_screen_x = (self.sw - pill_w) / 2.0
        icon_screen_cx = pill_screen_x + (rx - pill_x) + (rw / 2.0)
        n = min(5, len(it["views"]))
        panel_w = PEEK_PAD * 2 + n * PEEK_CARD_W + (n - 1) * PEEK_CARD_GAP
        screen_x = icon_screen_cx - (panel_w / 2.0)

        self.peek_key = it["key"]
        self.peek_close_at = 0.0
        self.peek_win.show_for_item(it, screen_x)
        self.wake_anim()

    def close_peek(self):
        self.peek_key = None
        self.peek_close_at = 0.0
        self.peek_win.hide_now()
        self.wake_anim()

    def snapshot_visible_windows(self):
        with self.views_lock:
            vids, active_vid = [], None
            for v in self.raw_views:
                if (
                    v.get("mapped") and not v.get("minimized")
                    and (not v.get("type") or v.get("type") == "toplevel")
                    and (not v.get("layer") or v.get("layer") == "workspace")
                    and v.get("id") is not None
                ):
                    vid = v.get("id")
                    vids.append(vid)
                    if v.get("activated"):
                        active_vid = vid
        return vids, active_vid

    def restore_windows_with_zorder(self, vids, active_vid):
        def worker():
            for vid in vids:
                if vid != active_vid:
                    wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
            if active_vid is not None:
                wf_call("wm-actions/set-minimized", {"view_id": active_vid, "state": False})
                wf_call("window-rules/focus-view", {"id": active_vid})
        threading.Thread(target=worker, daemon=True).start()

    def start_desktop_peek(self):
        if self.desktop_peek_vids or self.desktop_locked_vids:
            return
        vids, active_vid = self.snapshot_visible_windows()
        if not vids:
            return
        self.desktop_peek_vids = vids
        self.desktop_peek_active = active_vid
        threading.Thread(
            target=lambda: [wf_call("wm-actions/set-minimized", {"view_id": vid, "state": True}) for vid in vids],
            daemon=True,
        ).start()

    def end_desktop_peek(self):
        if not self.desktop_peek_vids:
            return
        vids, active_vid = self.desktop_peek_vids, self.desktop_peek_active
        self.desktop_peek_vids = []
        self.desktop_peek_active = None
        self.restore_windows_with_zorder(vids, active_vid)

    def toggle_show_desktop(self):
        if self.desktop_peek_vids:
            self.desktop_locked_vids = list(self.desktop_peek_vids)
            self.desktop_locked_active = self.desktop_peek_active
            self.desktop_peek_vids = []
            self.desktop_peek_active = None
            return
        if self.desktop_locked_vids:
            vids, active_vid = list(self.desktop_locked_vids), self.desktop_locked_active
            self.desktop_locked_vids = []
            self.desktop_locked_active = None
            self.restore_windows_with_zorder(vids, active_vid)
            return
        vids, active_vid = self.snapshot_visible_windows()
        if not vids:
            return
        self.desktop_locked_vids = vids
        self.desktop_locked_active = active_vid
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

    def on_enter(self, widget, event):
        self.pointer_in_dock = True
        self.peek_close_at = 0.0
        self.peek_bar_until = time.monotonic() + 3.5
        self.on_motion(widget, event)
        return False

    def on_motion(self, widget, event):
        now = time.monotonic()
        self.pointer_in_dock = True
        if self.dock_blocked:
            self.peek_bar_until = now + 3.5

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
            elif self.peek_key is not None and not self.pointer_in_peek and self.peek_close_at == 0.0:
                self.peek_close_at = now + PEEK_GRACE_CLOSE_SEC
            self.area.queue_draw()
        elif idx >= 0 and self.peek_key is not None and self.items[idx]["key"] == self.peek_key:
            self.peek_close_at = 0.0

        self.wake_anim()
        return False

    def on_leave(self, widget, event):
        if event.detail == Gdk.NotifyType.INFERIOR:
            return False
        self.pointer_in_dock = False
        self.hover_idx = -1
        self.hover_start_t = 0.0
        self.hover_desktop_sliver = False
        self.desktop_sliver_start_t = 0.0
        self.pressed_idx = -1
        self.end_desktop_peek()
        if self.peek_key is not None and not self.pointer_in_peek:
            self.peek_close_at = time.monotonic() + PEEK_GRACE_CLOSE_SEC
        self.wake_anim()
        self.area.queue_draw()
        return False

    def on_press(self, widget, event):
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
        peek_changed = False

        if self.hover_idx >= 0 and self.hover_idx < len(self.items) and self.peek_key is None:
            it = self.items[self.hover_idx]
            if not it.get("is_start") and it["views"]:
                if (now - self.hover_start_t) >= DWELL_OPEN_SEC:
                    self.open_peek_for_idx(self.hover_idx)
                    peek_changed = True
                else:
                    keep_alive = True

        if self.peek_key is not None and self.peek_close_at > 0.0:
            if self.pointer_in_peek:
                self.peek_close_at = 0.0
            elif now >= self.peek_close_at:
                self.close_peek()
                peek_changed = True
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
            or self.pointer_in_dock
            or self.pointer_in_peek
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

        if self.peek_win.visible_flag:
            if self.peek_win.alpha.step(1.0, dt):
                peek_changed = True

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
        if peek_changed and self.peek_win.visible_flag:
            self.peek_win.area.queue_draw()

        if not changed and not peek_changed and not keep_alive:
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

        # Compact tooltip only when PeekWindow is NOT open
        if not self.peek_win.visible_flag and hp < 0.2 and (self.hover_desktop_sliver or (0 <= self.hover_idx < len(self.items))):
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
            ty = max(2.0, ry - box_h - 6.0)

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

# ------------------------------------------------------------------------------
# 3. Fix Start Menu CSS Leak, Focus-Only Launches & Keyboard Navigation
# ------------------------------------------------------------------------------
echo "==> [3/6] Hardening Start Menu & refraction-dock-app..."

cat << 'EOF' > /usr/local/bin/refraction-dock-app
#!/usr/bin/env python3
import glob
import json
import os
import socket
import struct
import subprocess
import sys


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


def wf_call(sock_path, method, data=None):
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
            s.close()
            return None
        length = struct.unpack("<I", hdr)[0]
        chunks, got = [], 0
        while got < length:
            c = s.recv(min(65536, length - got))
            if not c:
                break
            chunks.append(c)
            got += len(c)
        s.close()
        return json.loads(b"".join(chunks).decode("utf-8"))
    except Exception:
        return None


def matches_app(key, app_id, title):
    a = (app_id or "").lower()
    t = (title or "").lower()
    if key == "gemini":
        return "gemini" in a or "gemini" in t
    if key == "brave":
        return "brave" in a and "gemini" not in a and "gemini" not in t
    if key == "edge":
        return "edge" in a or "msedge" in a
    return key in a or key in t


def main():
    args = sys.argv[1:]
    focus_only = False
    if args and args[0] == "--focus-only":
        focus_only = True
        args = args[1:]
    if len(args) < 2:
        sys.exit(1)

    key = args[0].lower()
    cmd = args[1:]
    subprocess.Popen(
        ["/usr/local/lib/refraction/refraction-preloader.py", "--record", key],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )

    sock = find_socket()
    if sock:
        views = wf_call(sock, "window-rules/list-views")
        if isinstance(views, list):
            for v in views:
                if not v.get("mapped"):
                    continue
                if v.get("type") and v.get("type") != "toplevel":
                    continue
                if matches_app(key, v.get("app-id", ""), v.get("title", "")):
                    vid = v.get("id")
                    if vid is not None:
                        if v.get("minimized"):
                            wf_call(sock, "wm-actions/set-minimized", {"view_id": vid, "state": False})
                            wf_call(sock, "window-rules/focus-view", {"id": vid})
                        elif v.get("activated") and not focus_only:
                            wf_call(sock, "wm-actions/set-minimized", {"view_id": vid, "state": True})
                        else:
                            wf_call(sock, "window-rules/focus-view", {"id": vid})
                        sys.exit(0)

    subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


if __name__ == "__main__":
    main()
EOF
chmod +x /usr/local/bin/refraction-dock-app

# Patch refraction-launcher.py: single reusable CssProvider (no leak), --focus-only & Down-arrow grid jump
python3 - << 'PYEOF'
import os

p = "/usr/local/lib/refraction/refraction-launcher.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()

    # Use --focus-only so launching an active app from Start never minimizes it
    src = src.replace(
        '["/usr/local/bin/refraction-dock-app", "',
        '["/usr/local/bin/refraction-dock-app", "--focus-only", "',
    )
    src = src.replace('"--focus-only", "--focus-only", ', '"--focus-only", ')

    # Reuse one global CssProvider instead of leaking a new stylesheet on every Start open
    old_prov = """    provider = Gtk.CssProvider()"""
    new_prov = """    global _LAUNCHER_CSS_PROVIDER
    if "_LAUNCHER_CSS_PROVIDER" not in globals() or _LAUNCHER_CSS_PROVIDER is None:
        _LAUNCHER_CSS_PROVIDER = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_screen(
            screen, _LAUNCHER_CSS_PROVIDER, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
    provider = _LAUNCHER_CSS_PROVIDER"""
    if "_LAUNCHER_CSS_PROVIDER" not in src and old_prov in src:
        src = src.replace(old_prov, new_prov, 1)
        src = src.replace(
            """    Gtk.StyleContext.add_provider_for_screen(
        screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )""",
            "    pass",
            1,
        )

    # Allow Down arrow from search box to focus first app tile
    old_key = """    def on_key(self, widget, event):
        if event.keyval == Gdk.KEY_Escape:
            self.start_close()
            return True
        return False"""
    new_key = """    def on_key(self, widget, event):
        if event.keyval == Gdk.KEY_Escape:
            self.start_close()
            return True
        if event.keyval == Gdk.KEY_Down and self.search.has_focus():
            children = self.flow.get_children()
            if children:
                child = children[0].get_child()
                if child:
                    child.grab_focus()
                    return True
        return False"""
    if old_key in src:
        src = src.replace(old_key, new_key, 1)

    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 4. Upgraded Sign-In / Lock Screen (Caps Lock, Eye Toggle, Battery/Wi-Fi, --sync)
# ------------------------------------------------------------------------------
echo "==> [4/6] Upgrading Sign-In & Lock Screen (Caps Lock, Eye toggle, Battery/Wi-Fi & sync lock)..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-signin.py
#!/usr/bin/env python3
import fcntl
import glob
import json
import os
import pwd
import shutil
import subprocess
import sys
import threading
import time
import gi

sys.path.insert(0, "/usr/local/lib/refraction")
import refraction_theme

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell

RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
LOCK_FILE = os.path.join(RUNTIME_DIR, "refraction-signin.lock")
READY_FILE = os.path.join(RUNTIME_DIR, "refraction-signin.ready")


def find_chkpwd():
    for path in ("/usr/sbin/unix_chkpwd", "/sbin/unix_chkpwd", shutil.which("unix_chkpwd")):
        if path and os.path.exists(path):
            return path
    return None


def verify_linux_password(username, password):
    chkpwd = find_chkpwd()
    if not chkpwd:
        return True
    try:
        res = subprocess.run(
            [chkpwd, username, "nullok"],
            input=(password + "\x00").encode("utf-8"),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        return res.returncode == 0
    except Exception:
        return False


def get_blurred_wallpaper(pal):
    t = pal.get("raw", {})
    candidates = [os.path.expanduser(t[k]) for k in ("wallpaper_blur", "blurred_wallpaper", "wallpaper") if t.get(k)]
    candidates += [
        os.path.expanduser("~/.config/refraction/wallpaper-blur.png"),
        os.path.expanduser("~/.config/refraction/wallpaper-blur.jpg"),
        "/usr/share/refraction/wallpapers/misty-forest-blur.png",
        "/usr/share/refraction/wallpapers/misty-forest.png",
    ]
    for p in candidates:
        if os.path.exists(p):
            return p
    return None


def read_status_summary():
    parts = []
    # Wi-Fi summary
    try:
        out = subprocess.run(
            ["nmcli", "-t", "-f", "ACTIVE,SSID", "dev", "wifi"],
            capture_output=True, text=True, timeout=1.5,
        ).stdout
        ssid = next((line.split(":", 1)[1] for line in out.splitlines() if line.startswith("yes:")), "")
        parts.append(f"Wi-Fi: {ssid[:16]}" if ssid else "Wi-Fi: Off")
    except Exception:
        pass
    # Battery summary
    for bat in sorted(glob.glob("/sys/class/power_supply/BAT*")):
        try:
            cap = open(os.path.join(bat, "capacity"), encoding="utf-8").read().strip()
            st = open(os.path.join(bat, "status"), encoding="utf-8").read().strip()
            bolt = "⚡" if st in ("Charging", "Full") else ""
            parts.append(f"{bolt}{cap}%")
            break
        except Exception:
            pass
    return "   •   ".join(parts)


class SignInWindow(Gtk.Window):
    def __init__(self):
        super().__init__()
        self.pal = refraction_theme.get_palette()
        pw = pwd.getpwuid(os.getuid())
        self.username = pw.pw_name
        gecos = (pw.pw_gecos or "").split(",")[0].strip()
        self.display_name = gecos if gecos else self.username.capitalize()
        self.checking = False
        self.unlocking = False
        self.fade_alpha = 1.0
        self.painted_once = False
        self.pw_shown = False

        self.set_title("refraction-signin")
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
        GtkLayerShell.set_namespace(self, "refraction-signin")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        self.apply_css()

        overlay = Gtk.Overlay()
        self.add(overlay)

        bg_box = Gtk.Box()
        bg_box.get_style_context().add_class("signin-bg")
        wp = get_blurred_wallpaper(self.pal)
        if wp:
            try:
                display = Gdk.Display.get_default()
                mon = display.get_primary_monitor() or display.get_monitor(0)
                geo = mon.get_geometry()
                pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(wp, geo.width, geo.height, False)
                bg_box.pack_start(Gtk.Image.new_from_pixbuf(pb), True, True, 0)
            except Exception:
                pass
        overlay.add(bg_box)

        scrim = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        scrim.get_style_context().add_class("signin-scrim")
        overlay.add_overlay(scrim)

        # Top status pill (Wi-Fi + Battery %)
        top_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        top_bar.set_margin_top(18)
        top_bar.set_margin_end(24)
        self.status_lbl = Gtk.Label(label="")
        self.status_lbl.get_style_context().add_class("signin-pill")
        top_bar.pack_end(self.status_lbl, False, False, 0)
        scrim.pack_start(top_bar, False, False, 0)

        # Clock & Date
        clock_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        clock_box.set_halign(Gtk.Align.CENTER)
        clock_box.set_margin_top(26)
        self.time_lbl = Gtk.Label()
        self.time_lbl.get_style_context().add_class("signin-time")
        self.date_lbl = Gtk.Label()
        self.date_lbl.get_style_context().add_class("signin-date")
        clock_box.pack_start(self.time_lbl, False, False, 0)
        clock_box.pack_start(self.date_lbl, False, False, 0)
        scrim.pack_start(clock_box, False, False, 0)

        # Center User Card
        center = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        center.set_halign(Gtk.Align.CENTER)
        center.set_valign(Gtk.Align.CENTER)

        avatar = Gtk.Label(label=self.display_name[:1].upper())
        avatar.set_size_request(86, 86)
        avatar.set_halign(Gtk.Align.CENTER)
        avatar.get_style_context().add_class("signin-avatar")
        center.pack_start(avatar, False, False, 0)

        name_lbl = Gtk.Label(label=self.display_name)
        name_lbl.get_style_context().add_class("signin-name")
        center.pack_start(name_lbl, False, False, 0)

        entry_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        entry_row.set_halign(Gtk.Align.CENTER)
        self.pw_entry = Gtk.Entry()
        self.pw_entry.set_visibility(False)
        self.pw_entry.set_width_chars(22)
        self.pw_entry.set_placeholder_text("Password")
        self.pw_entry.get_style_context().add_class("signin-entry")
        self.pw_entry.connect("activate", self.on_submit)
        entry_row.pack_start(self.pw_entry, False, False, 0)

        self.eye_btn = Gtk.Button(label="👁")
        self.eye_btn.set_tooltip_text("Show / Hide Password")
        self.eye_btn.get_style_context().add_class("signin-eye")
        self.eye_btn.connect("clicked", self.on_toggle_eye)
        entry_row.pack_start(self.eye_btn, False, False, 0)

        go_btn = Gtk.Button(label="→")
        go_btn.get_style_context().add_class("signin-go")
        go_btn.connect("clicked", self.on_submit)
        entry_row.pack_start(go_btn, False, False, 0)
        center.pack_start(entry_row, False, False, 4)

        self.caps_lbl = Gtk.Label(label="")
        self.caps_lbl.get_style_context().add_class("signin-caps")
        center.pack_start(self.caps_lbl, False, False, 0)

        self.err_lbl = Gtk.Label(label="")
        self.err_lbl.get_style_context().add_class("signin-err")
        center.pack_start(self.err_lbl, False, False, 0)
        scrim.pack_start(center, True, True, 0)

        # Bottom-right power controls
        bottom = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        bottom.set_halign(Gtk.Align.END)
        bottom.set_margin_end(28)
        bottom.set_margin_bottom(24)
        for label, cmd in (
            ("Sleep", ["systemctl", "suspend"]),
            ("Restart", ["/usr/local/bin/refraction-shutdown-ui", "reboot"]),
            ("Shut Down", ["/usr/local/bin/refraction-shutdown-ui", "poweroff"]),
        ):
            btn = Gtk.Button(label=label)
            btn.get_style_context().add_class("signin-power")
            btn.connect("clicked", lambda b, c=cmd: subprocess.Popen(c, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
            bottom.pack_start(btn, False, False, 0)
        scrim.pack_end(bottom, False, False, 0)

        self.connect("draw", self.on_first_draw)
        self.connect("key-press-event", self.on_key_press)
        km = Gdk.Keymap.get_for_display(Gdk.Display.get_default())
        if km is not None:
            km.connect("state-changed", lambda k: self.update_caps_lock())

        self.update_clock()
        self.update_caps_lock()
        self.refresh_status_async()
        GLib.timeout_add_seconds(5, self.update_clock)
        GLib.timeout_add_seconds(15, self.refresh_status_async)
        self.show_all()
        GLib.idle_add(self.pw_entry.grab_focus)

    def apply_css(self):
        p = self.pal
        ar, ag, ab = [int(c * 255) for c in p["accent_rgb"]]
        provider = Gtk.CssProvider()
        css = f"""
        window, .signin-bg {{ background-color: {p['win_bg']}; }}
        .signin-scrim {{ background-color: {p['scrim_css']}; }}
        .signin-pill {{
            background: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: 12px;
            padding: 5px 12px;
            font-family: "Inter", sans-serif;
            font-size: 12px;
            color: {p['fg']};
        }}
        .signin-time {{ font-family: "Inter", sans-serif; font-size: 62px; font-weight: 300; color: {p['fg']}; }}
        .signin-date {{ font-family: "Inter", sans-serif; font-size: 15px; color: {p['sub']}; }}
        .signin-avatar {{
            background: rgba({ar},{ag},{ab},0.26);
            border: 1px solid {p['border_css']};
            border-radius: 43px;
            font-family: "Inter", sans-serif;
            font-size: 34px;
            font-weight: 500;
            color: {p['fg']};
        }}
        .signin-name {{ font-family: "Inter", sans-serif; font-size: 22px; font-weight: 500; color: {p['fg']}; margin-bottom: 4px; }}
        .signin-entry {{
            background: {p['glass_css']};
            color: {p['fg']};
            border: 1px solid {p['border_css']};
            border-radius: 10px;
            padding: 9px 14px;
            font-family: "Inter", sans-serif;
            font-size: 14px;
        }}
        .signin-entry:focus {{ border-color: {p['accent']}; }}
        .signin-eye {{
            background: {p['glass_css']};
            color: {p['sub']};
            border: 1px solid {p['border_css']};
            border-radius: 10px;
            padding: 8px 11px;
            box-shadow: none;
        }}
        .signin-eye:hover {{ color: {p['fg']}; border-color: {p['accent']}; }}
        .signin-go {{
            background: {p['accent']};
            color: {p['accent_fg']};
            border: none;
            border-radius: 10px;
            padding: 8px 15px;
            font-size: 15px;
            font-weight: 700;
            box-shadow: none;
        }}
        .signin-caps {{ font-family: "Inter", sans-serif; font-size: 12px; color: #fbbf24; min-height: 16px; }}
        .signin-err {{ font-family: "Inter", sans-serif; font-size: 12.5px; color: #f87171; min-height: 18px; }}
        .signin-power {{
            background: {p['glass_css']};
            color: {p['fg']};
            border: 1px solid {p['border_css']};
            border-radius: 10px;
            padding: 6px 14px;
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
            box-shadow: none;
        }}
        .signin-power:hover {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def on_first_draw(self, widget, cr):
        if not self.painted_once:
            self.painted_once = True
            try:
                with open(READY_FILE, "w", encoding="utf-8") as f:
                    f.write("ready\n")
            except Exception:
                pass
        return False

    def on_key_press(self, widget, event):
        GLib.idle_add(self.update_caps_lock)
        # Swallow shell shortcuts while locked
        if event.state & (Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.MOD1_MASK):
            return True
        if event.keyval in (Gdk.KEY_Super_L, Gdk.KEY_Super_R, Gdk.KEY_Print, Gdk.KEY_Sys_Req):
            return True
        return False

    def on_toggle_eye(self, btn):
        self.pw_shown = not self.pw_shown
        self.pw_entry.set_visibility(self.pw_shown)
        self.pw_entry.grab_focus()

    def update_caps_lock(self):
        try:
            km = Gdk.Keymap.get_for_display(Gdk.Display.get_default())
            on = km.get_caps_lock_state() if km is not None else False
            self.caps_lbl.set_text("Caps Lock is ON" if on else "")
        except Exception:
            pass
        return False

    def refresh_status_async(self):
        if self.unlocking:
            return False
        def worker():
            txt = read_status_summary()
            GLib.idle_add(self.status_lbl.set_text, txt)
        threading.Thread(target=worker, daemon=True).start()
        return True

    def update_clock(self):
        if self.unlocking:
            return False
        self.time_lbl.set_text(time.strftime("%H:%M"))
        self.date_lbl.set_text(time.strftime("%A, %d %B"))
        return True

    def on_submit(self, widget):
        if self.checking or self.unlocking:
            return
        pw = self.pw_entry.get_text()
        self.checking = True
        self.pw_entry.set_sensitive(False)
        self.err_lbl.set_text("")

        def worker():
            ok = verify_linux_password(self.username, pw)
            GLib.idle_add(self.on_auth_done, ok)

        threading.Thread(target=worker, daemon=True).start()

    def on_auth_done(self, ok):
        self.checking = False
        if ok:
            self.unlocking = True
            GLib.timeout_add(16, self.fade_out_step)
        else:
            self.pw_entry.set_sensitive(True)
            self.pw_entry.set_text("")
            self.err_lbl.set_text("Incorrect password. Please try again.")
            self.pw_entry.grab_focus()
        return False

    def fade_out_step(self):
        self.fade_alpha -= 0.09
        if self.fade_alpha <= 0.0:
            Gtk.main_quit()
            return False
        self.set_opacity(max(0.0, self.fade_alpha))
        return True


if __name__ == "__main__":
    try:
        if os.path.exists(READY_FILE):
            os.unlink(READY_FILE)
    except Exception:
        pass
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = SignInWindow()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-signin.py

# Lock wrapper with --sync mode for swayidle before-sleep (prevents lid-wake desktop flash)
cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
READY="${XDG_RUNTIME_DIR:-/tmp}/refraction-signin.ready"
if [ "${1:-}" = "--sync" ]; then
  rm -f "$READY"
  /usr/local/lib/refraction/refraction-signin.py >/dev/null 2>&1 &
  for _ in $(seq 1 30); do
    [ -f "$READY" ] && break
    sleep 0.05
  done
  exit 0
fi
exec /usr/local/lib/refraction/refraction-signin.py "$@"
EOF
chmod +x /usr/local/bin/refraction-lock

# ------------------------------------------------------------------------------
# 5. Low-Battery Guard Daemon (20% / 10% Alerts + Safe 5% Auto-Suspend)
# ------------------------------------------------------------------------------
echo "==> [5/6] Installing Low-Battery Guard daemon..."

cat << 'EOF' > /usr/local/lib/refraction/refraction-battery-guard.py
#!/usr/bin/env python3
import glob
import os
import subprocess
import time


def read_battery():
    for bat in sorted(glob.glob("/sys/class/power_supply/BAT*")):
        try:
            cap = int(open(os.path.join(bat, "capacity"), encoding="utf-8").read().strip())
            status = open(os.path.join(bat, "status"), encoding="utf-8").read().strip()
            return cap, status
        except Exception:
            continue
    return None, None


def notify(urgency, title, body):
    subprocess.Popen(
        ["notify-send", "-u", urgency, "-t", "6000", title, body],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )


def main():
    warned_20 = False
    warned_10 = False
    while True:
        cap, status = read_battery()
        if cap is not None:
            if status != "Discharging":
                warned_20 = False
                warned_10 = False
            else:
                if cap <= 5:
                    notify("critical", "Battery Critical (5%)", "Suspending laptop to protect your open work...")
                    time.sleep(3)
                    subprocess.Popen(["systemctl", "suspend"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    time.sleep(60)
                elif cap <= 10 and not warned_10:
                    warned_10 = True
                    warned_20 = True
                    notify("critical", f"Battery Very Low ({cap}%)", "Plug in your charger soon.")
                elif cap <= 20 and not warned_20:
                    warned_20 = True
                    notify("normal", f"Battery Low ({cap}%)", "Consider connecting power.")
        time.sleep(45)


if __name__ == "__main__":
    main()
EOF
chmod +x /usr/local/lib/refraction/refraction-battery-guard.py

# ------------------------------------------------------------------------------
# 6. Fix systemd --user Supervision, Nice=-5 Limits, Studio Toggles & Teardown
# ------------------------------------------------------------------------------
echo "==> [6/6] Fixing systemd --user supervision, Nice=-5 & clean session teardown..."

cat << 'EOF' > /etc/systemd/user.conf.d/99-refraction-nice.conf
[Manager]
DefaultLimitNICE=-10
EOF

cat << 'EOF' > /etc/systemd/user/refraction-session.target
[Unit]
Description=Refraction OS Desktop Shell Target
Wants=refraction-dock.service refraction-topbar.service refraction-launcher.service refraction-osd.service refraction-swaync.service refraction-clock.service refraction-focus.service refraction-desktop-menu.service refraction-thunar.service refraction-polkit.service refraction-idle.service refraction-battery.service
EOF

cat << 'EOF' > /etc/systemd/user/refraction-dock.service
[Unit]
Description=Refraction OS 60 FPS Taskbar & Dock
PartOf=refraction-session.target
After=refraction-session.target

[Service]
Nice=-5
ExecStart=/usr/local/lib/refraction/refraction-dock.py
Restart=on-failure
RestartSec=1
EOF

cat << 'EOF' > /etc/systemd/user/refraction-launcher.service
[Unit]
Description=Refraction OS Start Menu Daemon
PartOf=refraction-session.target
After=refraction-session.target

[Service]
Nice=-5
ExecStart=/usr/local/lib/refraction/refraction-launcher.py --daemon
Restart=on-failure
RestartSec=1
EOF

# Allow Refraction Studio pkill (SIGTERM=143) to toggle Clock/Focus off cleanly without respawn
cat << 'EOF' > /etc/systemd/user/refraction-clock.service
[Unit]
Description=Refraction OS Desktop Clock Widget
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/clock-widget.py
SuccessExitStatus=143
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
SuccessExitStatus=143
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-idle.service
[Unit]
Description=Swayidle Auto-Lock & Synchronous Sleep Lock
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/bin/swayidle -w timeout 600 '/usr/local/bin/refraction-lock' before-sleep '/usr/local/bin/refraction-lock --sync'
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-battery.service
[Unit]
Description=Refraction OS Low-Battery Guard
PartOf=refraction-session.target
After=refraction-session.target

[Service]
ExecStart=/usr/local/lib/refraction/refraction-battery-guard.py
Restart=on-failure
RestartSec=5
EOF

# Clean session teardown in .bash_profile (stops user services immediately when Wayfire exits)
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
    nice -n -5 wayfire >/dev/null 2>&1
  else
    wayfire >/dev/null 2>&1
  fi
  systemctl --user stop refraction-session.target >/dev/null 2>&1 || true
  exit 0
fi
EOF
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"

systemctl daemon-reload
chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Syntax-check every updated Python file before completing
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-signin.py \
  /usr/local/lib/refraction/refraction-battery-guard.py \
  /usr/local/bin/refraction-dock-app

echo "=== [Refraction OS v2.1.0] Installed cleanly — click Restart Now to apply all hardening & Peek fixes! ==="
