#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# Layer 1: Universal Core OS — Win11 Snap Layouts + Snap Assist, 16px Cursor,
#          Refraction Studio Display & Scale, C++20 Shell Pin & Browser Fixes
# ==============================================================================
OS_VER="${OS_VER:-2.9.6.3}"
SHELL_DEB_VER="${SHELL_DEB_VER:-2.9.6}"
PKG_NAME="refraction-shell_${SHELL_DEB_VER}_amd64.deb"
REPO="${REPO:-XeeksSID/refraction-os}"
SKEL_CFG="${SKEL_CFG:-/etc/skel/.config}"
MODE_FLAG="${MODE_FLAG:-iso}"
DEB_TMP="/tmp/${PKG_NAME}"

echo "==> [Layer 1/3] Applying Win11 Snap Layouts, 16px cursor, Display Scaling & desktop core..."

mkdir -p \
  "$SKEL_CFG/refraction" "$SKEL_CFG/gtk-3.0" "$SKEL_CFG/gtk-4.0" \
  /etc/systemd/user /etc/systemd/user/refraction-shell.service.d \
  /etc/brave/policies/managed /etc/opt/edge/policies/managed \
  /etc/refraction /usr/local/bin /usr/local/lib/refraction \
  /usr/share/icons/default /usr/share/xdg-desktop-portal

# 1. Remove Legacy Bars/Daemons Without Ever Touching user-setup or live-config
apt-mark manual user-setup live-boot live-config live-config-systemd sudo 2>/dev/null || true
apt-get purge -y \
  waybar sway-notification-center wf-shell wofi wlogout greetd preload celluloid \
  2>/dev/null || true

rm -rf \
  "$SKEL_CFG/waybar" "$SKEL_CFG/swaync" \
  /etc/xdg/autostart/*waybar* /etc/xdg/autostart/*swaync* \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/bin/refraction-start-swaync \
  /etc/systemd/user/refraction-osd.service \
  /etc/systemd/user/refraction-battery.service \
  /etc/systemd/user/refraction-topbar.service \
  /etc/systemd/user/refraction-dock.service \
  /etc/systemd/user/refraction-desktop-menu.service \
  /etc/systemd/user/refraction-clock.service \
  /etc/systemd/user/refraction-focus.service \
  /etc/systemd/user/refraction-launcher.service \
  /etc/systemd/user/refraction-swaync.service 2>/dev/null || true

# 2. Ensure Verified C++20 Shell (.deb v2.9.6) + LayerShell Binding for Snap Overlay
CUR_SHELL_VER=$(dpkg-query -W -f='${Version}' refraction-shell 2>/dev/null || true)
if [ "$CUR_SHELL_VER" != "$SHELL_DEB_VER" ]; then
  echo "    Installing ${PKG_NAME} from GitHub Releases..."
  DEB_URL=$(curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: RefractionOS" \
    "https://api.github.com/repos/${REPO}/releases?per_page=100" \
    | jq -r --arg name "$PKG_NAME" '.[].assets[] | select(.name == $name) | .browser_download_url' \
    | head -n 1)
  if [ -z "$DEB_URL" ] || [ "$DEB_URL" = "null" ]; then
    echo "ERROR: Could not find ${PKG_NAME} in GitHub Releases."
    exit 1
  fi
  curl -fsSL "$DEB_URL" -o "$DEB_TMP"
  dpkg-deb --info "$DEB_TMP" >/dev/null
  apt-get update -qq
  apt-get install -y --allow-downgrades "$DEB_TMP"
  rm -f "$DEB_TMP"
else
  echo "    refraction-shell ${SHELL_DEB_VER} already installed."
fi

NEED_UI_PKGS=()
for p in gir1.2-gtklayershell-0.1 wlr-randr; do
  dpkg -s "$p" >/dev/null 2>&1 || NEED_UI_PKGS+=("$p")
done
if [ "${#NEED_UI_PKGS[@]}" -gt 0 ]; then
  apt-get update -qq || true
  apt-get install -y --no-install-recommends "${NEED_UI_PKGS[@]}" 2>/dev/null || true
fi

HAS_WINSHADOWS=0
if dpkg -s wayfire-plugin-winshadows >/dev/null 2>&1 || apt-get install -y --no-install-recommends wayfire-plugin-winshadows 2>/dev/null; then
  HAS_WINSHADOWS=1
fi

# 3. Wayland Portals & Zero AT-SPI Lag
grep -q '^NO_AT_BRIDGE=1' /etc/environment 2>/dev/null || echo 'NO_AT_BRIDGE=1' >> /etc/environment
cat << 'EOF' > /usr/share/xdg-desktop-portal/wayfire-portals.conf
[preferred]
default=gtk;wlr
org.freedesktop.impl.portal.Screencast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
EOF

# 4. Priority-Scheduled systemd --user Session
cat << 'EOF' > /etc/systemd/user/refraction-session.target
[Unit]
Description=Refraction OS Desktop Shell Target
Wants=refraction-shell.service refraction-polkit.service refraction-idle.service refraction-thunar.service
EOF

cat << 'EOF' > /etc/systemd/user/refraction-shell.service.d/99-refraction-prio.conf
[Service]
Nice=-5
IOSchedulingClass=best-effort
IOSchedulingPriority=0
EOF

cat << 'EOF' > /etc/systemd/user/refraction-thunar.service
[Unit]
Description=Thunar Fast-Open File Manager Daemon
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=10
IOSchedulingClass=idle
ExecStartPre=/bin/sleep 4
ExecStart=/usr/bin/thunar --daemon
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-polkit.service
[Unit]
Description=LXPolkit Authentication Agent
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=5
IOSchedulingClass=idle
ExecStart=/usr/bin/lxpolkit
Restart=on-failure
RestartSec=2
EOF

cat << 'EOF' > /etc/systemd/user/refraction-idle.service
[Unit]
Description=Swayidle Auto-Lock & Sleep Lock
PartOf=refraction-session.target
After=refraction-shell.service
[Service]
Nice=5
IOSchedulingClass=idle
ExecStart=/usr/bin/swayidle -w timeout 600 '/usr/local/bin/refraction-lock' before-sleep '/usr/local/bin/refraction-lock'
Restart=on-failure
RestartSec=2
EOF

# 5. Complete Windows 11 Snap Layouts + Snap Assist + Progressive Win+Arrow Engine
#    On-demand only (0% idle CPU, 0 MB idle RAM)
cat << 'EOF' > /usr/local/lib/refraction/refraction-snap.py
#!/usr/bin/env python3
"""
Refraction OS — Windows 11 Snap Layouts, Snap Assist & Progressive Win+Arrow Engine.
On-demand Wayfire IPC controller (0% idle CPU, 0 MB idle RAM).
"""
import fcntl
import glob
import json
import math
import os
import signal
import socket
import struct
import sys
import time

import cairo
import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GLib

HAS_LAYER_SHELL = False
try:
    gi.require_version("GtkLayerShell", "0.1")
    from gi.repository import GtkLayerShell
    HAS_LAYER_SHELL = True
except Exception:
    HAS_LAYER_SHELL = False

RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
LOCK_FILE = os.path.join(RUNTIME_DIR, "refraction-snap.lock")
PID_FILE = os.path.join(RUNTIME_DIR, "refraction-snap.pid")
THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")

# All 6 official Windows 11 Snap Layouts (normalized [fx, fy, fw, fh])
LAYOUTS = [
    {
        "id": "50-50",
        "name": "50 / 50 Split",
        "zones": [
            (0.0, 0.0, 0.5, 1.0, "Left Half"),
            (0.5, 0.0, 0.5, 1.0, "Right Half"),
        ],
    },
    {
        "id": "66-33",
        "name": "66 / 33 Focus",
        "zones": [
            (0.0, 0.0, 2.0 / 3.0, 1.0, "Wide Left (66%)"),
            (2.0 / 3.0, 0.0, 1.0 / 3.0, 1.0, "Right Sidebar (33%)"),
        ],
    },
    {
        "id": "33-33-33",
        "name": "3 Equal Columns",
        "zones": [
            (0.0, 0.0, 1.0 / 3.0, 1.0, "Left Column"),
            (1.0 / 3.0, 0.0, 1.0 / 3.0, 1.0, "Center Column"),
            (2.0 / 3.0, 0.0, 1.0 / 3.0, 1.0, "Right Column"),
        ],
    },
    {
        "id": "50-25-25",
        "name": "50% Left + 2 Quarters",
        "zones": [
            (0.0, 0.0, 0.5, 1.0, "Left Half"),
            (0.5, 0.0, 0.5, 0.5, "Top-Right Quarter"),
            (0.5, 0.5, 0.5, 0.5, "Bottom-Right Quarter"),
        ],
    },
    {
        "id": "quads",
        "name": "4 Quadrants",
        "zones": [
            (0.0, 0.0, 0.5, 0.5, "Top-Left"),
            (0.5, 0.0, 0.5, 0.5, "Top-Right"),
            (0.0, 0.5, 0.5, 0.5, "Bottom-Left"),
            (0.5, 0.5, 0.5, 0.5, "Bottom-Right"),
        ],
    },
    {
        "id": "25-50-25",
        "name": "25 / 50 / 25 Center",
        "zones": [
            (0.0, 0.0, 0.25, 1.0, "Left Panel (25%)"),
            (0.25, 0.0, 0.5, 1.0, "Center Focus (50%)"),
            (0.75, 0.0, 0.25, 1.0, "Right Panel (25%)"),
        ],
    },
]

# ---------- Theme ----------

def load_theme():
    t = {
        "mode": "dark",
        "accent": "#73a9c6",
        "opacity": 0.86,
        "radius": 16,
        "snap_assist": True,
    }
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                t.update(json.load(f))
        except Exception:
            pass
    return t

def hex_to_rgb(h, default=(0.451, 0.663, 0.776)):
    try:
        s = str(h).strip().lstrip("#")
        if len(s) == 6:
            return (int(s[0:2], 16) / 255.0, int(s[2:4], 16) / 255.0, int(s[4:6], 16) / 255.0)
    except Exception:
        pass
    return default

def get_palette():
    t = load_theme()
    is_light = str(t.get("mode", "dark")).lower() == "light"
    acc = t.get("accent", "#73a9c6")
    ar, ag, ab = hex_to_rgb(acc)
    rad = max(10, min(22, int(t.get("radius", 16))))
    if is_light:
        return {
            "is_light": True,
            "accent": acc,
            "accent_rgb": (ar, ag, ab),
            "glass_css": "rgba(246, 241, 233, 0.96)",
            "card_css": "rgba(30, 41, 59, 0.06)",
            "card_hover_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.22)",
            "border_css": "rgba(30, 41, 59, 0.16)",
            "fg": "#1e293b",
            "sub": "rgba(30, 41, 59, 0.66)",
            "zone_rgb": (0.12, 0.16, 0.23),
            "radius": rad,
            "snap_assist": bool(t.get("snap_assist", True)),
        }
    return {
        "is_light": False,
        "accent": acc,
        "accent_rgb": (ar, ag, ab),
        "glass_css": "rgba(17, 23, 32, 0.96)",
        "card_css": "rgba(240, 244, 248, 0.06)",
        "card_hover_css": f"rgba({int(ar*255)}, {int(ag*255)}, {int(ab*255)}, 0.24)",
        "border_css": "rgba(240, 244, 248, 0.14)",
        "fg": "#e2e8f0",
        "sub": "rgba(220, 227, 238, 0.68)",
        "zone_rgb": (0.92, 0.95, 0.98),
        "radius": rad,
        "snap_assist": bool(t.get("snap_assist", True)),
    }

# ---------- Wayfire IPC ----------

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

def wf_call(method, data=None, timeout=0.6):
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

def get_outputs_map():
    outs = wf_call("window-rules/list-outputs")
    res = {}
    if isinstance(outs, list):
        for o in outs:
            oid = o.get("id")
            wa = o.get("workarea") or o.get("geometry") or {}
            if wa.get("width", 0) > 0 and wa.get("height", 0) > 0:
                res[oid] = {
                    "id": oid,
                    "name": o.get("name", ""),
                    "wa": (int(wa.get("x", 0)), int(wa.get("y", 0)), int(wa["width"]), int(wa["height"])),
                }
    if not res:
        # Fallback to GDK monitor geometry if IPC list-outputs is unavailable
        try:
            disp = Gdk.Display.get_default()
            if disp:
                mon = disp.get_primary_monitor() or disp.get_monitor(0)
                if mon:
                    g = mon.get_geometry()
                    res[1] = {"id": 1, "name": "default", "wa": (g.x, g.y, g.width, g.height)}
        except Exception:
            pass
    return res

def get_toplevel_views():
    views = wf_call("window-rules/list-views")
    if not isinstance(views, list):
        return []
    out = []
    for v in views:
        if not v.get("mapped"):
            continue
        vtype = v.get("type", "")
        vlayer = v.get("layer", "")
        if vtype and vtype != "toplevel":
            continue
        if vlayer and vlayer not in ("workspace", ""):
            continue
        aid = (v.get("app-id") or "").lower()
        if "refraction-snap" in aid or "refraction-shell" in aid:
            continue
        out.append(v)
    return out

def get_active_view(views):
    for v in views:
        if v.get("activated") and not v.get("minimized"):
            return v
    for v in views:
        if not v.get("minimized"):
            return v
    return None

def get_workarea_for_view(view, outputs):
    oid = view.get("output-id") if view else None
    if oid in outputs:
        return oid, outputs[oid]["wa"]
    if outputs:
        first_id = next(iter(outputs))
        return first_id, outputs[first_id]["wa"]
    return 1, (0, 0, 1366, 768)

def zone_to_rect(wa, fx, fy, fw, fh):
    wx, wy, ww, wh = wa
    x1 = wx + int(round(fx * ww))
    y1 = wy + int(round(fy * wh))
    x2 = wx + int(round((fx + fw) * ww))
    y2 = wy + int(round((fy + fh) * wh))
    return (x1, y1, max(120, x2 - x1), max(100, y2 - y1))

def apply_view_geometry(view, rect, output_id, tiled_edges=0, focus=True):
    vid = view.get("id")
    if vid is None:
        return
    if view.get("minimized"):
        wf_call("wm-actions/set-minimized", {"view_id": vid, "state": False})
    if view.get("fullscreen"):
        wf_call("wm-actions/set-fullscreen", {"view_id": vid, "state": False})
    geom = {"x": int(rect[0]), "y": int(rect[1]), "width": int(rect[2]), "height": int(rect[3])}
    payload = {"id": vid, "geometry": geom, "output_id": output_id, "tiled-edges": int(tiled_edges)}
    resp = wf_call("window-rules/configure-view", payload)
    if not resp or (isinstance(resp, dict) and resp.get("error")):
        wf_call("window-rules/configure-view", {"id": vid, "geometry": geom, "output_id": output_id})
    if focus:
        wf_call("window-rules/focus-view", {"id": vid})

def restore_center_view(view, wa, output_id):
    wx, wy, ww, wh = wa
    rw = max(520, int(round(ww * 0.72)))
    rh = max(380, int(round(wh * 0.76)))
    rx = wx + (ww - rw) // 2
    ry = wy + (wh - rh) // 2
    apply_view_geometry(view, (rx, ry, rw, rh), output_id, tiled_edges=0, focus=True)

def detect_zone(view, wa):
    """Classify a window's current geometry into Windows 11 snap states."""
    if view.get("tiled-edges", 0) == 15:
        return "max"
    vg = view.get("geometry") or view.get("bbox") or {}
    vx, vy = int(vg.get("x", 0)), int(vg.get("y", 0))
    vw, vh = int(vg.get("width", 0)), int(vg.get("height", 0))
    wx, wy, ww, wh = wa
    if vw <= 0 or vh <= 0:
        return "float"

    tol_x = max(34, int(ww * 0.035))
    tol_y = max(34, int(wh * 0.045))

    full_w = abs(vw - ww) <= tol_x and abs(vx - wx) <= tol_x
    full_h = abs(vh - wh) <= tol_y and abs(vy - wy) <= tol_y
    left_half = abs(vx - wx) <= tol_x and abs(vw - ww // 2) <= tol_x
    right_half = abs(vx - (wx + ww // 2)) <= tol_x and abs(vw - (ww - ww // 2)) <= tol_x
    top_half = abs(vy - wy) <= tol_y and abs(vh - wh // 2) <= tol_y
    bot_half = abs(vy - (wy + wh // 2)) <= tol_y and abs(vh - (wh - wh // 2)) <= tol_y

    if full_w and full_h:
        return "max"
    if left_half and full_h:
        return "left"
    if right_half and full_h:
        return "right"
    if full_w and top_half:
        return "top"
    if full_w and bot_half:
        return "bottom"
    if left_half and top_half:
        return "tl"
    if right_half and top_half:
        return "tr"
    if left_half and bot_half:
        return "bl"
    if right_half and bot_half:
        return "br"
    return "float"

NAMED_ZONES = {
    "left":   (0.0, 0.0, 0.5, 1.0, "Left Half"),
    "right":  (0.5, 0.0, 0.5, 1.0, "Right Half"),
    "top":    (0.0, 0.0, 1.0, 0.5, "Top Half"),
    "bottom": (0.0, 0.5, 1.0, 0.5, "Bottom Half"),
    "tl":     (0.0, 0.0, 0.5, 0.5, "Top-Left"),
    "tr":     (0.5, 0.0, 0.5, 0.5, "Top-Right"),
    "bl":     (0.0, 0.5, 0.5, 0.5, "Bottom-Left"),
    "br":     (0.5, 0.5, 0.5, 0.5, "Bottom-Right"),
}

# ---------- Drawing Helper ----------

def rounded_rect(cr, x, y, w, h, r):
    r = max(0.0, min(r, w / 2.0, h / 2.0))
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2.0, 0.0)
    cr.arc(x + w - r, y + h - r, r, 0.0, math.pi / 2.0)
    cr.arc(x + r, y + h - r, r, math.pi / 2.0, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    cr.close_path()

def configure_overlay_window(win, namespace):
    win.set_title(namespace)
    win.set_wmclass(namespace, namespace)
    win.set_app_paintable(True)
    win.set_decorated(False)
    win.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.KEY_PRESS_MASK)
    visual = win.get_screen().get_rgba_visual()
    if visual:
        win.set_visual(visual)
    if HAS_LAYER_SHELL:
        GtkLayerShell.init_for_window(win)
        GtkLayerShell.set_layer(win, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_exclusive_zone(win, -1)
        for edge in (
            GtkLayerShell.Edge.TOP,
            GtkLayerShell.Edge.BOTTOM,
            GtkLayerShell.Edge.LEFT,
            GtkLayerShell.Edge.RIGHT,
        ):
            GtkLayerShell.set_anchor(win, edge, True)
        GtkLayerShell.set_namespace(win, namespace)
        try:
            GtkLayerShell.set_keyboard_mode(win, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(win, True)
    else:
        win.set_keep_above(True)
        win.fullscreen()

# ---------- Snap Assist Overlay (Fills Remaining Empty Zones) ----------

class SnapAssistWindow(Gtk.Window):
    def __init__(self, pal, workarea, output_id, remaining_zones, used_ids):
        super().__init__()
        self.pal = pal
        self.wa = workarea
        self.output_id = output_id
        self.remaining = list(remaining_zones)
        self.used_ids = set(used_ids)
        self.candidates = []
        self.sel_idx = 0

        configure_overlay_window(self, "refraction-snap-assist")
        self.apply_css()

        self.fixed = Gtk.Fixed()
        self.add(self.fixed)

        self.zone_frame = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.zone_frame.get_style_context().add_class("sa-zone-outline")
        self.fixed.put(self.zone_frame, 0, 0)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        self.card.get_style_context().add_class("sa-card")
        self.zone_frame.set_halign(Gtk.Align.FILL)
        self.zone_frame.set_valign(Gtk.Align.FILL)
        self.card.set_halign(Gtk.Align.CENTER)
        self.card.set_valign(Gtk.Align.CENTER)
        self.zone_frame.pack_start(self.card, True, True, 0)

        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.title_lbl = Gtk.Label(label="Snap Assist")
        self.title_lbl.set_xalign(0)
        self.title_lbl.get_style_context().add_class("sa-title")
        hdr.pack_start(self.title_lbl, True, True, 0)

        skip_btn = Gtk.Button(label="Skip (Esc)")
        skip_btn.get_style_context().add_class("sa-skip")
        skip_btn.connect("clicked", lambda b: Gtk.main_quit())
        hdr.pack_end(skip_btn, False, False, 0)
        self.card.pack_start(hdr, False, False, 0)

        self.sub_lbl = Gtk.Label(label="")
        self.sub_lbl.set_xalign(0)
        self.sub_lbl.get_style_context().add_class("sa-sub")
        self.card.pack_start(self.sub_lbl, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_vexpand(True)
        self.card.pack_start(scroll, True, True, 0)

        self.listbox = Gtk.ListBox()
        self.listbox.set_selection_mode(Gtk.SelectionMode.SINGLE)
        self.listbox.connect("row-activated", self.on_row_activated)
        scroll.add(self.listbox)

        self.connect("button-press-event", self.on_bg_click)
        self.connect("key-press-event", self.on_key)

        if not self.load_next_zone():
            GLib.idle_add(Gtk.main_quit)
            return
        self.show_all()

    def apply_css(self):
        p = self.pal
        ar, ag, ab = [int(c * 255) for c in p["accent_rgb"]]
        prov = Gtk.CssProvider()
        css = f"""
        window {{ background-color: rgba(8, 12, 18, 0.20); }}
        .sa-zone-outline {{
            background: rgba({ar}, {ag}, {ab}, 0.08);
            border: 2px solid rgba({ar}, {ag}, {ab}, 0.65);
            border-radius: 12px;
        }}
        .sa-card {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: {p['radius']}px;
            padding: 14px 16px;
            box-shadow: 0 22px 54px rgba(0, 0, 0, 0.55);
        }}
        .sa-title {{ font-family: "Inter", sans-serif; font-size: 14px; font-weight: 600; color: {p['fg']}; }}
        .sa-sub {{ font-family: "Inter", sans-serif; font-size: 11.5px; color: {p['sub']}; }}
        .sa-skip {{
            background: {p['card_css']};
            color: {p['sub']};
            border: 1px solid {p['border_css']};
            border-radius: 8px;
            padding: 3px 9px;
            font-size: 11px;
            box-shadow: none;
        }}
        .sa-skip:hover {{ color: {p['fg']}; border-color: {p['accent']}; }}
        list, listbox {{ background: transparent; }}
        row {{
            background: {p['card_css']};
            border: 1px solid {p['border_css']};
            border-radius: 10px;
            padding: 8px 10px;
            margin: 3px 0;
        }}
        row:hover, row:selected {{ background: {p['card_hover_css']}; border-color: {p['accent']}; }}
        .sa-win-title {{ font-family: "Inter", sans-serif; font-size: 12.5px; font-weight: 500; color: {p['fg']}; }}
        .sa-win-meta {{ font-family: "Inter", sans-serif; font-size: 11px; color: {p['sub']}; }}
        .sa-num {{
            font-family: "JetBrains Mono", monospace;
            font-size: 11px;
            font-weight: 600;
            color: {p['accent']};
            background: rgba({ar}, {ag}, {ab}, 0.16);
            border-radius: 6px;
            padding: 2px 6px;
        }}
        """
        prov.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), prov, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def load_next_zone(self):
        if not self.remaining:
            return False
        views = get_toplevel_views()
        self.candidates = [v for v in views if v.get("id") not in self.used_ids]
        # Prefer visible windows first, then minimized
        self.candidates.sort(key=lambda v: (bool(v.get("minimized")), (v.get("title") or "").lower()))
        if not self.candidates:
            return False

        fx, fy, fw, fh, zname = self.remaining[0]
        rx, ry, rw, rh = zone_to_rect(self.wa, fx, fy, fw, fh)
        wx, wy, _, _ = self.wa
        lx, ly = max(4, rx - wx + 6), max(4, ry - wy + 6)
        lw, lh = max(220, rw - 12), max(180, rh - 12)

        self.fixed.move(self.zone_frame, lx, ly)
        self.zone_frame.set_size_request(lw, lh)
        self.card.set_size_request(min(360, max(210, lw - 28)), min(300, max(150, lh - 28)))

        self.title_lbl.set_text(f"Fill {zname}")
        rem_n = len(self.remaining)
        self.sub_lbl.set_text(
            f"Click a window or press 1–{min(9, len(self.candidates))}"
            + (f" ({rem_n} zones left)" if rem_n > 1 else "")
        )

        for ch in self.listbox.get_children():
            self.listbox.remove(ch)

        for idx, v in enumerate(self.candidates[:9]):
            row = Gtk.ListBoxRow()
            row.view = v
            hb = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)

            num = Gtk.Label(label=str(idx + 1))
            num.get_style_context().add_class("sa-num")
            num.set_valign(Gtk.Align.CENTER)
            hb.pack_start(num, False, False, 0)

            vb = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
            title = (v.get("title") or v.get("app-id") or "Window").strip()
            if len(title) > 34:
                title = title[:33] + "…"
            tl = Gtk.Label(label=title)
            tl.set_xalign(0)
            tl.get_style_context().add_class("sa-win-title")
            app = (v.get("app-id") or "App").split(".")[-1]
            meta_txt = f"{app} · Minimized" if v.get("minimized") else app
            ml = Gtk.Label(label=meta_txt)
            ml.set_xalign(0)
            ml.get_style_context().add_class("sa-win-meta")
            vb.pack_start(tl, False, False, 0)
            vb.pack_start(ml, False, False, 0)
            hb.pack_start(vb, True, True, 0)

            row.add(hb)
            self.listbox.add(row)

        self.listbox.show_all()
        first = self.listbox.get_row_at_index(0)
        if first:
            self.listbox.select_row(first)
        return True

    def place_candidate(self, view):
        if not self.remaining:
            Gtk.main_quit()
            return
        fx, fy, fw, fh, _ = self.remaining.pop(0)
        rect = zone_to_rect(self.wa, fx, fy, fw, fh)
        apply_view_geometry(view, rect, self.output_id, tiled_edges=0, focus=True)
        self.used_ids.add(view.get("id"))
        if not self.load_next_zone():
            Gtk.main_quit()

    def on_row_activated(self, box, row):
        if hasattr(row, "view"):
            self.place_candidate(row.view)

    def on_bg_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            al = self.card.get_allocation()
            if not (cx <= event.x <= cx + al.width and cy <= event.y <= cy + al.height):
                Gtk.main_quit()
                return True
        return False

    def on_key(self, widget, event):
        kv = event.keyval
        if kv == Gdk.KEY_Escape:
            Gtk.main_quit()
            return True
        if Gdk.KEY_1 <= kv <= Gdk.KEY_9:
            idx = kv - Gdk.KEY_1
            if idx < len(self.candidates):
                self.place_candidate(self.candidates[idx])
            return True
        if kv in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            row = self.listbox.get_selected_row() or self.listbox.get_row_at_index(0)
            if row and hasattr(row, "view"):
                self.place_candidate(row.view)
            return True
        if kv in (Gdk.KEY_Down, Gdk.KEY_Up):
            cur = self.listbox.get_selected_row()
            idx = cur.get_index() if cur else -1
            nxt = idx + (1 if kv == Gdk.KEY_Down else -1)
            row = self.listbox.get_row_at_index(nxt)
            if row:
                self.listbox.select_row(row)
            return True
        return False

# ---------- Win+Z Snap Layouts Flyout (All 6 Layouts) ----------

class LayoutTile(Gtk.DrawingArea):
    def __init__(self, layout_idx, layout, pal, on_hover, on_pick):
        super().__init__()
        self.layout_idx = layout_idx
        self.layout = layout
        self.pal = pal
        self.on_hover_cb = on_hover
        self.on_pick_cb = on_pick
        self.hover_zone = -1
        self.kb_zone = -1
        self.set_size_request(124, 72)
        self.add_events(
            Gdk.EventMask.POINTER_MOTION_MASK
            | Gdk.EventMask.LEAVE_NOTIFY_MASK
            | Gdk.EventMask.BUTTON_PRESS_MASK
        )
        self.connect("draw", self.on_draw)
        self.connect("motion-notify-event", self.on_motion)
        self.connect("leave-notify-event", self.on_leave)
        self.connect("button-press-event", self.on_press)

    def zone_rects(self, w, h):
        pad = 6.0
        gap = 4.0
        iw = w - pad * 2.0
        ih = h - pad * 2.0
        rects = []
        for fx, fy, fw, fh, _ in self.layout["zones"]:
            rx = pad + fx * iw + (gap / 2.0 if fx > 0.01 else 0.0)
            ry = pad + fy * ih + (gap / 2.0 if fy > 0.01 else 0.0)
            rx2 = pad + (fx + fw) * iw - (gap / 2.0 if (fx + fw) < 0.99 else 0.0)
            ry2 = pad + (fy + fh) * ih - (gap / 2.0 if (fy + fh) < 0.99 else 0.0)
            rects.append((rx, ry, max(8.0, rx2 - rx), max(8.0, ry2 - ry)))
        return rects

    def hit_zone(self, px, py):
        w, h = self.get_allocated_width(), self.get_allocated_height()
        for idx, (rx, ry, rw, rh) in enumerate(self.zone_rects(w, h)):
            if rx - 2 <= px <= rx + rw + 2 and ry - 2 <= py <= ry + rh + 2:
                return idx
        return -1

    def on_motion(self, widget, event):
        z = self.hit_zone(event.x, event.y)
        if z != self.hover_zone:
            self.hover_zone = z
            self.queue_draw()
            self.on_hover_cb(self.layout_idx, z)
        return False

    def on_leave(self, widget, event):
        if self.hover_zone != -1:
            self.hover_zone = -1
            self.queue_draw()
            self.on_hover_cb(-1, -1)
        return False

    def on_press(self, widget, event):
        if event.button == 1:
            z = self.hit_zone(event.x, event.y)
            if z >= 0:
                self.on_pick_cb(self.layout_idx, z)
                return True
        return False

    def on_draw(self, widget, cr):
        w, h = float(widget.get_allocated_width()), float(widget.get_allocated_height())
        p = self.pal
        ar, ag, ab = p["accent_rgb"]
        zr, zg, zb = p["zone_rgb"]
        active_any = (self.hover_zone >= 0) or (self.kb_zone >= 0)

        # Outer mini-screen container
        rounded_rect(cr, 1.0, 1.0, w - 2.0, h - 2.0, 10.0)
        cr.set_source_rgba(zr, zg, zb, 0.07 if active_any else 0.04)
        cr.fill_preserve()
        cr.set_line_width(1.2 if active_any else 1.0)
        if active_any:
            cr.set_source_rgba(ar, ag, ab, 0.55)
        else:
            cr.set_source_rgba(zr, zg, zb, 0.14)
        cr.stroke()

        # Individual snap zones
        for idx, (rx, ry, rw, rh) in enumerate(self.zone_rects(w, h)):
            is_sel = (idx == self.hover_zone) or (idx == self.kb_zone)
            rounded_rect(cr, rx, ry, rw, rh, 5.5)
            if is_sel:
                cr.set_source_rgba(ar, ag, ab, 0.78)
            else:
                cr.set_source_rgba(zr, zg, zb, 0.15 if p["is_light"] else 0.14)
            cr.fill_preserve()
            cr.set_line_width(1.0)
            if is_sel:
                cr.set_source_rgba(ar, ag, ab, 1.0)
            else:
                cr.set_source_rgba(zr, zg, zb, 0.22)
            cr.stroke()

        # Subtle layout shortcut badge (1..6) in bottom-right corner
        cr.select_font_face("Inter", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
        cr.set_font_size(9.5)
        cr.set_source_rgba(zr, zg, zb, 0.45 if not active_any else 0.90)
        cr.move_to(w - 13.0, h - 7.0)
        cr.show_text(str(self.layout_idx + 1))
        return False


class SnapLayoutsFlyout(Gtk.Window):
    def __init__(self, target_view, workarea, output_id):
        super().__init__()
        self.pal = get_palette()
        self.target_view = target_view
        self.wa = workarea
        self.output_id = output_id
        self.selected_layout = -1
        self.selected_zone = 0
        self.picked_result = None
        self.tiles = []

        configure_overlay_window(self, "refraction-snap-flyout")
        self.apply_css()

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.set_halign(Gtk.Align.CENTER)
        outer.set_valign(Gtk.Align.START)
        outer.set_margin_top(54)
        self.add(outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.card.get_style_context().add_class("sl-card")
        outer.pack_start(self.card, False, False, 0)

        hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        tname = (target_view.get("title") or target_view.get("app-id") or "Active Window").strip()
        if len(tname) > 38:
            tname = tname[:37] + "…"
        title = Gtk.Label(label="Snap Layouts")
        title.set_xalign(0)
        title.get_style_context().add_class("sl-title")
        hdr.pack_start(title, False, False, 0)

        win_lbl = Gtk.Label(label=f"·  {tname}")
        win_lbl.set_xalign(0)
        win_lbl.get_style_context().add_class("sl-sub")
        hdr.pack_start(win_lbl, True, True, 0)
        self.card.pack_start(hdr, False, False, 0)

        grid = Gtk.Grid(column_spacing=10, row_spacing=10)
        for i, lay in enumerate(LAYOUTS):
            tile = LayoutTile(i, lay, self.pal, self.on_tile_hover, self.on_tile_pick)
            self.tiles.append(tile)
            grid.attach(tile, i % 3, i // 3, 1, 1)
        self.card.pack_start(grid, False, False, 0)

        self.hint_lbl = Gtk.Label(label="Click any zone · or press 1–6 to pick a layout, then 1–4 · Esc to cancel")
        self.hint_lbl.set_xalign(0)
        self.hint_lbl.get_style_context().add_class("sl-sub")
        self.card.pack_start(self.hint_lbl, False, False, 0)

        self.connect("button-press-event", self.on_bg_click)
        self.connect("key-press-event", self.on_key)
        self.show_all()

    def apply_css(self):
        p = self.pal
        prov = Gtk.CssProvider()
        css = f"""
        window {{ background-color: rgba(8, 12, 18, 0.22); }}
        .sl-card {{
            background-color: {p['glass_css']};
            border: 1px solid {p['border_css']};
            border-radius: {p['radius']}px;
            padding: 16px 18px;
            box-shadow: 0 24px 60px rgba(0, 0, 0, 0.60);
        }}
        .sl-title {{ font-family: "Inter", sans-serif; font-size: 14px; font-weight: 600; color: {p['fg']}; }}
        .sl-sub {{ font-family: "Inter", sans-serif; font-size: 11.5px; color: {p['sub']}; }}
        """
        prov.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), prov, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def clear_kb_highlights(self):
        for t in self.tiles:
            if t.kb_zone != -1:
                t.kb_zone = -1
                t.queue_draw()

    def on_tile_hover(self, l_idx, z_idx):
        if l_idx >= 0 and z_idx >= 0:
            lay = LAYOUTS[l_idx]
            zname = lay["zones"][z_idx][4]
            self.hint_lbl.set_text(f"Layout {l_idx + 1} ({lay['name']}) → {zname}")
        elif self.selected_layout >= 0:
            lay = LAYOUTS[self.selected_layout]
            zname = lay["zones"][self.selected_zone][4]
            self.hint_lbl.set_text(f"Layout {self.selected_layout + 1} ({lay['name']}) → Press 1–{len(lay['zones'])} or Enter ({zname})")
        else:
            self.hint_lbl.set_text("Click any zone · or press 1–6 to pick a layout, then 1–4 · Esc to cancel")

    def on_tile_pick(self, l_idx, z_idx):
        self.picked_result = (l_idx, z_idx)
        Gtk.main_quit()

    def on_bg_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            al = self.card.get_allocation()
            if not (cx <= event.x <= cx + al.width and cy <= event.y <= cy + al.height):
                Gtk.main_quit()
                return True
        return False

    def on_key(self, widget, event):
        kv = event.keyval
        if kv == Gdk.KEY_Escape:
            Gtk.main_quit()
            return True

        # Keyboard step 1: pick layout 1..6; step 2: pick zone 1..N or arrows + Enter
        if self.selected_layout < 0:
            if Gdk.KEY_1 <= kv <= Gdk.KEY_6:
                self.selected_layout = kv - Gdk.KEY_1
                self.selected_zone = 0
                self.clear_kb_highlights()
                self.tiles[self.selected_layout].kb_zone = 0
                self.tiles[self.selected_layout].queue_draw()
                self.on_tile_hover(-1, -1)
                return True
            if kv in (Gdk.KEY_Right, Gdk.KEY_Left, Gdk.KEY_Down, Gdk.KEY_Up, Gdk.KEY_Tab):
                self.selected_layout = 0
                self.selected_zone = 0
                self.tiles[0].kb_zone = 0
                self.tiles[0].queue_draw()
                self.on_tile_hover(-1, -1)
                return True
        else:
            lay = LAYOUTS[self.selected_layout]
            nz = len(lay["zones"])
            if Gdk.KEY_1 <= kv <= Gdk.KEY_4:
                zi = kv - Gdk.KEY_1
                if zi < nz:
                    self.on_tile_pick(self.selected_layout, zi)
                return True
            if kv == Gdk.KEY_BackSpace:
                self.selected_layout = -1
                self.clear_kb_highlights()
                self.on_tile_hover(-1, -1)
                return True
            if kv in (Gdk.KEY_Right, Gdk.KEY_Tab):
                self.selected_zone = (self.selected_zone + 1) % nz
                self.tiles[self.selected_layout].kb_zone = self.selected_zone
                self.tiles[self.selected_layout].queue_draw()
                self.on_tile_hover(-1, -1)
                return True
            if kv == Gdk.KEY_Left:
                self.selected_zone = (self.selected_zone - 1) % nz
                self.tiles[self.selected_layout].kb_zone = self.selected_zone
                self.tiles[self.selected_layout].queue_draw()
                self.on_tile_hover(-1, -1)
                return True
            if kv in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
                self.on_tile_pick(self.selected_layout, self.selected_zone)
                return True
        return False

# ---------- Entry Actions ----------

def maybe_run_snap_assist(pal, wa, oid, remaining_zones, used_ids):
    if not pal.get("snap_assist", True) or not remaining_zones:
        return
    others = [v for v in get_toplevel_views() if v.get("id") not in used_ids]
    if not others:
        return
    win = SnapAssistWindow(pal, wa, oid, remaining_zones, used_ids)
    Gtk.main()
    win.destroy()

def run_flyout():
    # Toggle off if already running
    if os.path.exists(PID_FILE):
        try:
            old_pid = int(open(PID_FILE, encoding="utf-8").read().strip())
            if old_pid != os.getpid():
                os.kill(old_pid, signal.SIGTERM)
                return
        except Exception:
            pass

    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        return

    with open(PID_FILE, "w", encoding="utf-8") as pf:
        pf.write(str(os.getpid()))

    try:
        views = get_toplevel_views()
        active = get_active_view(views)
        if active is None:
            return
        outputs = get_outputs_map()
        oid, wa = get_workarea_for_view(active, outputs)

        fly = SnapLayoutsFlyout(active, wa, oid)
        Gtk.main()
        picked = fly.picked_result
        fly.destroy()
        while Gtk.events_pending():
            Gtk.main_iteration_do(False)

        if picked is None:
            return
        l_idx, z_idx = picked
        zones = LAYOUTS[l_idx]["zones"]
        fx, fy, fw, fh, _ = zones[z_idx]
        rect = zone_to_rect(wa, fx, fy, fw, fh)
        apply_view_geometry(active, rect, oid, tiled_edges=0, focus=True)

        remaining = [zones[i] for i in range(len(zones)) if i != z_idx]
        maybe_run_snap_assist(get_palette(), wa, oid, remaining, {active.get("id")})
    finally:
        try:
            if os.path.exists(PID_FILE):
                os.unlink(PID_FILE)
        except Exception:
            pass

def run_direction(direction):
    views = get_toplevel_views()
    active = get_active_view(views)
    if active is None:
        return
    outputs = get_outputs_map()
    oid, wa = get_workarea_for_view(active, outputs)
    cur = detect_zone(active, wa)
    pal = get_palette()
    target = None
    assist_zones = []

    if direction == "left":
        if cur == "right":
            restore_center_view(active, wa, oid)
            return
        elif cur == "tr":
            target = "tl"
        elif cur == "br":
            target = "bl"
        else:
            target = "left"
            assist_zones = [NAMED_ZONES["right"]]

    elif direction == "right":
        if cur == "left":
            restore_center_view(active, wa, oid)
            return
        elif cur == "tl":
            target = "tr"
        elif cur == "bl":
            target = "br"
        else:
            target = "right"
            assist_zones = [NAMED_ZONES["left"]]

    elif direction == "up":
        if cur == "left":
            target = "tl"
            assist_zones = [NAMED_ZONES["bl"]]
        elif cur == "right":
            target = "tr"
            assist_zones = [NAMED_ZONES["br"]]
        elif cur == "bl":
            target = "left"
        elif cur == "br":
            target = "right"
        elif cur == "bottom":
            restore_center_view(active, wa, oid)
            return
        else:
            apply_view_geometry(active, wa, oid, tiled_edges=15, focus=True)
            return

    elif direction == "down":
        if cur == "max":
            restore_center_view(active, wa, oid)
            return
        elif cur == "tl":
            target = "left"
        elif cur == "tr":
            target = "right"
        elif cur == "left":
            target = "bl"
            assist_zones = [NAMED_ZONES["tl"]]
        elif cur == "right":
            target = "br"
            assist_zones = [NAMED_ZONES["tr"]]
        elif cur == "top":
            restore_center_view(active, wa, oid)
            return
        else:
            wf_call("wm-actions/set-minimized", {"view_id": active.get("id"), "state": True})
            return

    elif direction == "top":
        target = "top"
        assist_zones = [NAMED_ZONES["bottom"]]

    elif direction == "bottom":
        target = "bottom"
        assist_zones = [NAMED_ZONES["top"]]

    if target and target in NAMED_ZONES:
        fx, fy, fw, fh, _ = NAMED_ZONES[target]
        rect = zone_to_rect(wa, fx, fy, fw, fh)
        apply_view_geometry(active, rect, oid, tiled_edges=0, focus=True)
        if assist_zones:
            # Tiny settle delay so Wayfire updates geometry before Snap Assist opens
            time.sleep(0.05)
            maybe_run_snap_assist(pal, wa, oid, assist_zones, {active.get("id")})

if __name__ == "__main__":
    arg = sys.argv[1].strip().lower() if len(sys.argv) > 1 else "flyout"
    if arg == "flyout":
        run_flyout()
    elif arg in ("left", "right", "up", "down", "top", "bottom"):
        run_direction(arg)
EOF
chmod 755 /usr/local/lib/refraction/refraction-snap.py

cat << 'EOF' > /usr/local/bin/refraction-snap
#!/bin/bash
exec /usr/local/lib/refraction/refraction-snap.py "$@"
EOF

# 6. Clean Managed Browser Policies & Initial Preferences
cat << 'EOF' > /etc/brave/policies/managed/refraction.json
{
  "BraveRewardsDisabled": true,
  "BraveWalletDisabled": true,
  "BraveVPNDisabled": true,
  "BraveAIChatEnabled": false,
  "BraveNewsDisabled": true,
  "HighEfficiencyModeEnabled": true,
  "HighEfficiencyModeTimeBeforeDiscardInMinutes": 15,
  "MetricsReportingEnabled": false
}
EOF

cat << 'EOF' > /etc/opt/edge/policies/managed/refraction.json
{
  "StartupBoostEnabled": false,
  "BackgroundModeEnabled": false,
  "SleepingTabsEnabled": true,
  "SleepingTabsTimeout": 900,
  "HardwareAccelerationModeEnabled": true,
  "HideFirstRunExperience": true,
  "MetricsReportingEnabled": false
}
EOF

for bdir in /opt/brave.com/brave /opt/microsoft/msedge; do
  if [ -d "$bdir" ]; then
    printf '{"browser":{"custom_chrome_frame":true}}\n' > "$bdir/initial_preferences"
  fi
done

# 7. Scale-Aware, RAM-Cached Browser Wrappers (Reads ~/.config/refraction/display.env)
cat << 'EOF' > /usr/local/bin/refraction-brave
#!/bin/bash
BRAVE_CACHE=134217728
BROWSER_SCALE="1.0"
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
[ -f "$HOME/.config/refraction/display.env" ] && source "$HOME/.config/refraction/display.env"
CACHE_DIR="/dev/shm/refraction-cache-$USER/brave"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true

if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  BASE="$HOME/.config/BraveSoftware/Brave-Browser"
  mkdir -p "$BASE/Default"
  for fp in "$BASE/Default/Preferences" "$BASE"/Profile*/Preferences; do
    if [ -f "$fp" ]; then
      if [ "$(jq -r '.browser.custom_chrome_frame // false' "$fp" 2>/dev/null || echo false)" != "true" ]; then
        tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
      fi
    elif [ "$fp" = "$BASE/Default/Preferences" ]; then
      printf '{"browser":{"custom_chrome_frame":true}}\n' > "$fp"
    fi
  done
fi

SCALE_ARGS=()
if [ -n "${BROWSER_SCALE:-}" ] && [ "$BROWSER_SCALE" != "1.0" ] && [ "$BROWSER_SCALE" != "1" ]; then
  SCALE_ARGS+=(--force-device-scale-factor="$BROWSER_SCALE")
fi

/usr/bin/brave-browser \
  --ozone-platform=wayland --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$BRAVE_CACHE" \
  "${SCALE_ARGS[@]}" "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/brave.com/brave/brave" | xargs -r ps -o args= -p 2>/dev/null | grep -vq "refraction-gemini"; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
EDGE_CACHE=134217728
BROWSER_SCALE="1.0"
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
[ -f "$HOME/.config/refraction/display.env" ] && source "$HOME/.config/refraction/display.env"
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
CACHE_DIR="/dev/shm/refraction-cache-$USER/edge"
mkdir -p "$CACHE_DIR" && chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true

if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  BASE="$HOME/.config/microsoft-edge"
  mkdir -p "$BASE/Default"
  for fp in "$BASE/Default/Preferences" "$BASE"/Profile*/Preferences; do
    if [ -f "$fp" ]; then
      if [ "$(jq -r '.browser.custom_chrome_frame // false' "$fp" 2>/dev/null || echo false)" != "true" ]; then
        tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
      fi
    elif [ "$fp" = "$BASE/Default/Preferences" ]; then
      printf '{"browser":{"custom_chrome_frame":true}}\n' > "$fp"
    fi
  done
fi

SCALE_ARGS=()
if [ -n "${BROWSER_SCALE:-}" ] && [ "$BROWSER_SCALE" != "1.0" ] && [ "$BROWSER_SCALE" != "1" ]; then
  SCALE_ARGS+=(--force-device-scale-factor="$BROWSER_SCALE")
fi

/usr/bin/microsoft-edge-stable \
  --ozone-platform=x11 --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$EDGE_CACHE" \
  "${SCALE_ARGS[@]}" "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "/opt/microsoft/msedge/msedge" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

cat << 'EOF' > /usr/local/bin/refraction-gemini
#!/bin/bash
GEMINI_CACHE=83886080
BROWSER_SCALE="1.0"
[ -f /etc/refraction/mem-profile.env ] && source /etc/refraction/mem-profile.env
[ -f "$HOME/.config/refraction/display.env" ] && source "$HOME/.config/refraction/display.env"
CACHE_DIR="/dev/shm/refraction-cache-$USER/gemini"
mkdir -p "$HOME/.local/share/refraction-gemini" "$CACHE_DIR"
chmod 700 "/dev/shm/refraction-cache-$USER" 2>/dev/null || true

SCALE_ARGS=()
if [ -n "${BROWSER_SCALE:-}" ] && [ "$BROWSER_SCALE" != "1.0" ] && [ "$BROWSER_SCALE" != "1" ]; then
  SCALE_ARGS+=(--force-device-scale-factor="$BROWSER_SCALE")
fi

/usr/bin/brave-browser \
  --ozone-platform=wayland --password-store=basic --ignore-gpu-blocklist \
  --no-first-run --no-default-browser-check \
  --enable-gpu-rasterization --enable-oop-rasterization --enable-smooth-scrolling \
  --enable-features=VaapiVideoDecodeLinuxGL,CanvasOopRasterization \
  --disk-cache-dir="$CACHE_DIR" --disk-cache-size="$GEMINI_CACHE" \
  --user-data-dir="$HOME/.local/share/refraction-gemini" \
  --app=https://gemini.google.com --class=refraction-gemini \
  "${SCALE_ARGS[@]}" "$@"
RC=$?
sleep 1
if ! pgrep -u "$USER" -f "refraction-gemini" >/dev/null 2>&1; then
  rm -rf "$CACHE_DIR" 2>/dev/null || true
fi
exit $RC
EOF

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

# 8. Native C++20 refraction-ctl Shims & Live Display/Cursor/Theme Applier
cat << 'EOF' > /usr/local/bin/refraction-launcher
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-start
EOF

cat << 'EOF' > /usr/local/bin/refraction-spotlight
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-spotlight
EOF

cat << 'EOF' > /usr/local/bin/refraction-taskview
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-taskview
EOF

cat << 'EOF' > /usr/local/bin/refraction-power
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-power
EOF

cat << 'EOF' > /usr/local/bin/refraction-sysmon
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-sysmon
EOF

cat << 'EOF' > /usr/local/bin/refraction-clipboard
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-clipboard
EOF

cat << 'EOF' > /usr/local/bin/refraction-control-center
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-control
EOF

cat << 'EOF' > /usr/local/bin/refraction-brightness
#!/bin/bash
case "${1:-}" in
  up)   exec /usr/bin/refraction-ctl brightness up ;;
  down) exec /usr/bin/refraction-ctl brightness down ;;
esac
EOF

cat << 'EOF' > /usr/local/bin/refraction-volume
#!/bin/bash
case "${1:-}" in
  up)   wpctl set-mute @DEFAULT_AUDIO_SINK@ 0; wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ ;;
  down) wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
  mute) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
esac
OUT=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || echo "Volume: 0.50")
PCT=$(awk '{printf "%d", $2 * 100 + 0.5}' <<< "$OUT")
MUTED=0
[[ "$OUT" == *"MUTED"* ]] && MUTED=1
exec /usr/bin/refraction-ctl osd volume "$PCT" "$MUTED"
EOF

cat << 'EOF' > /usr/local/bin/refraction-screenshot
#!/bin/bash
set -euo pipefail
MODE="${1:-area}"
SAVE_DIR="$HOME/Pictures/Screenshots"
mkdir -p "$SAVE_DIR"
FILE="$SAVE_DIR/Screenshot_$(date +%Y-%m-%d_%H-%M-%S).png"
if [ "$MODE" = "area" ]; then
  pgrep -x slurp >/dev/null && exit 0
  REGION=$(slurp -d -b '#0b121588' -c '#73a9c6ff' -s '#73a9c622' -w 2 || true)
  [ -z "$REGION" ] && exit 0
  grim -g "$REGION" "$FILE"
  LABEL="Snipped to Clipboard"
else
  grim "$FILE"
  LABEL="Full Screen Captured"
fi
wl-copy --type image/png < "$FILE"
notify-send -t 3000 "$LABEL" "Saved to Pictures/Screenshots (Ctrl+V to paste)" || true
EOF

cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
pgrep -x swaylock >/dev/null 2>&1 && exit 0
CFG="$HOME/.config/refraction/theme.json"
MODE="dark"; ACC="73a9c6"; WP=""
if [ -f "$CFG" ]; then
  MODE=$(jq -r '.mode // "dark"' "$CFG" 2>/dev/null || echo "dark")
  ACC=$(jq -r '.accent // "#73a9c6"' "$CFG" 2>/dev/null | tr -d '#')
  [ "${#ACC}" -ne 6 ] && ACC="73a9c6"
  for k in wallpaper_blur wallpaper; do
    cand=$(jq -r ".${k} // empty" "$CFG" 2>/dev/null || true)
    cand="${cand/#\~/$HOME}"
    if [ -n "$cand" ] && [ -f "$cand" ]; then WP="$cand"; break; fi
  done
fi
if [ -z "$WP" ]; then
  for cand in /usr/share/backgrounds/refraction/misty-forest-blur.png /usr/share/backgrounds/refraction/misty-forest.png; do
    [ -f "$cand" ] && WP="$cand" && break
  done
fi
if [ "$MODE" = "light" ]; then
  BG="f4efe8"; INSIDE="f6f1e9cc"; RING="1e293b44"; TEXT="1e293bff"
else
  BG="0d131a"; INSIDE="111720cc"; RING="f0f4f833"; TEXT="e2e8f0ff"
fi
ARGS=(
  -f -c "$BG" --font Inter --indicator-radius 92 --indicator-thickness 7
  --inside-color "$INSIDE" --ring-color "$RING" --key-hl-color "${ACC}ff"
  --bs-hl-color "f87171ff" --text-color "$TEXT" --line-color "00000000"
  --separator-color "00000000" --inside-ver-color "$INSIDE" --ring-ver-color "${ACC}ff"
  --text-ver-color "$TEXT" --inside-wrong-color "$INSIDE" --ring-wrong-color "f87171ff"
  --text-wrong-color "f87171ff" --ring-caps-lock-color "fbbf24ff" --text-caps-lock-color "fbbf24ff"
  --show-failed-attempts --ignore-empty-password
)
[ -n "$WP" ] && ARGS+=(-i "$WP" -s fill)
exec /usr/bin/swaylock "${ARGS[@]}"
EOF

cat << 'EOF' > /usr/local/bin/refraction-start-nightlight
#!/bin/bash
pkill -x wlsunset 2>/dev/null || true
CFG="$HOME/.config/refraction/theme.json"
if [ -f "$CFG" ] && [ "$(jq -r '.night_light // false' "$CFG" 2>/dev/null)" = "true" ]; then
  TEMP=$(jq -r '.night_temp // 4200' "$CFG" 2>/dev/null || echo 4200)
  exec wlsunset -T 6500 -t "$TEMP"
fi
EOF

cat << 'EOF' > /usr/local/bin/refraction-power-action
#!/bin/bash
set -euo pipefail
dmesg -n 1 2>/dev/null || true
if [ "${1:-poweroff}" = "reboot" ]; then
  exec systemctl reboot -i --no-block
else
  exec systemctl poweroff -i --no-block
fi
EOF

cat << 'EOF' > /usr/local/bin/refraction-shutdown-ui
#!/bin/bash
exec sudo /usr/local/bin/refraction-power-action "${1:-poweroff}"
EOF

# Unified Live Theme + Display Scale + UI Density + Cursor Size Applier
cat << 'EOF' > /usr/local/bin/refraction-apply-theme
#!/bin/bash
set -euo pipefail
CFG="$HOME/.config/refraction/theme.json"
[ -f "$CFG" ] || exit 0

MODE=$(jq -r '.mode // "dark"' "$CFG" 2>/dev/null || echo "dark")
WP=$(jq -r '.wallpaper // "/usr/share/backgrounds/refraction/misty-forest.png"' "$CFG" 2>/dev/null)
WP="${WP/#\~/$HOME}"
DISPLAY_SCALE=$(jq -r '.display_scale // 1.0' "$CFG" 2>/dev/null || echo "1.0")
UI_DENSITY=$(jq -r '.ui_density // "compact"' "$CFG" 2>/dev/null || echo "compact")
CURSOR_SIZE=$(jq -r '.cursor_size // 16' "$CFG" 2>/dev/null || echo "16")

# Guard numeric bounds cleanly
[[ "$CURSOR_SIZE" =~ ^(16|20|22|24|28|32)$ ]] || CURSOR_SIZE="16"
[[ "$DISPLAY_SCALE" =~ ^(0\.80|0\.8|0\.85|0\.90|0\.9|1\.00|1\.0|1|1\.15|1\.25|1\.50|1\.5)$ ]] || DISPLAY_SCALE="1.0"

case "$UI_DENSITY" in
  compact)
    FONT_NAME="Inter 9"
    TEXT_SCALE="0.90"
    BROWSER_SCALE="0.90"
    ;;
  comfortable)
    FONT_NAME="Inter 11"
    TEXT_SCALE="1.12"
    BROWSER_SCALE="1.12"
    ;;
  *)
    FONT_NAME="Inter 10"
    TEXT_SCALE="1.0"
    BROWSER_SCALE="1.0"
    ;;
esac

# Save display/cursor env for session & browsers
mkdir -p "$HOME/.config/refraction"
cat << ENVEOF > "$HOME/.config/refraction/display.env"
export XCURSOR_THEME=Bibata-Modern-Classic
export XCURSOR_SIZE=${CURSOR_SIZE}
export BROWSER_SCALE=${BROWSER_SCALE}
ENVEOF

if [ -f "$WP" ]; then
  pkill -x swaybg 2>/dev/null || true
  nohup swaybg -i "$WP" -m fill >/dev/null 2>&1 &
fi

if [ "$MODE" = "light" ]; then
  GTK_THEME="Adwaita"; DARK_FLAG=0; SCHEME="prefer-light"
  TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
  WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
else
  GTK_THEME="Adwaita-dark"; DARK_FLAG=1; SCHEME="prefer-dark"
  TB_BG="#151b24"; TB_INACT="#10151d"; TB_FG="#e2e8f0"; TB_BORDER="rgba(240, 244, 248, 0.10)"
  WF_ACT="0.082 0.106 0.141 1.0"; WF_INACT="0.063 0.082 0.114 1.0"
fi

for gtkver in gtk-3.0 gtk-4.0; do
  mkdir -p "$HOME/.config/$gtkver"
  cat << INIEOF > "$HOME/.config/$gtkver/settings.ini"
[Settings]
gtk-theme-name=${GTK_THEME}
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=${FONT_NAME}
gtk-application-prefer-dark-theme=${DARK_FLAG}
gtk-cursor-theme-name=Bibata-Modern-Classic
gtk-cursor-theme-size=${CURSOR_SIZE}
gtk-decoration-layout=:minimize,maximize,close
INIEOF
  cat << CSSEOF > "$HOME/.config/$gtkver/gtk.css"
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 14px; min-height: 14px; padding: 0; margin: 0 4px; border-radius: 9999px; border: none; box-shadow: none; background-image: none; color: transparent; }
headerbar button.titlebutton image, .titlebar button.titlebutton image { -gtk-icon-transform: scale(0.65); }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.25); color: transparent; }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0, 0, 0, 0.78); background-image: none; box-shadow: none; opacity: 0.94; }
CSSEOF
done

# Detect connected DRM outputs & apply live scale + cursor_size into wayfire.ini
WF_INI="$HOME/.config/wayfire.ini"
if [ -f "$WF_INI" ]; then
  sed -i \
    -e "s|^active_color = .*|active_color = ${WF_ACT}|" \
    -e "s|^inactive_color = .*|inactive_color = ${WF_INACT}|" \
    -e "s|^cursor_size = .*|cursor_size = ${CURSOR_SIZE}|" \
    "$WF_INI"

  # Collect connected output names (e.g., eDP-1, HDMI-A-1)
  OUT_NAMES=()
  for st in /sys/class/drm/card*-*/status; do
    [ -f "$st" ] || continue
    if [ "$(cat "$st" 2>/dev/null || true)" = "connected" ]; then
      base=$(basename "$(dirname "$st")")
      oname="${base#card*-}"
      OUT_NAMES+=("$oname")
    fi
  done
  [ "${#OUT_NAMES[@]}" -eq 0 ] && OUT_NAMES=("eDP-1")

  # Strip old [output:*] sections managed by Refraction Studio and append fresh live scale sections
  awk '
    /^\[output:.*\]/ { skip=1; next }
    /^\[/ { skip=0 }
    !skip { print }
  ' "$WF_INI" > "${WF_INI}.tmp" && mv "${WF_INI}.tmp" "$WF_INI"

  for oname in "${OUT_NAMES[@]}"; do
    printf '\n[output:%s]\nscale = %s\n' "$oname" "$DISPLAY_SCALE" >> "$WF_INI"
    if command -v wlr-randr >/dev/null 2>&1; then
      wlr-randr --output "$oname" --scale "$DISPLAY_SCALE" >/dev/null 2>&1 || true
    fi
  done
fi

gsettings set org.gnome.desktop.interface color-scheme "$SCHEME" 2>/dev/null || true
gsettings set org.gnome.desktop.interface font-name "$FONT_NAME" 2>/dev/null || true
gsettings set org.gnome.desktop.interface text-scaling-factor "$TEXT_SCALE" 2>/dev/null || true
gsettings set org.gnome.desktop.interface cursor-size "$CURSOR_SIZE" 2>/dev/null || true
gsettings set org.gnome.desktop.wm.preferences button-layout ":minimize,maximize,close" 2>/dev/null || true

# Propagate updated XCURSOR_SIZE into systemd --user & refresh C++ shell cleanly
export XCURSOR_SIZE="$CURSOR_SIZE"
systemctl --user import-environment XCURSOR_SIZE 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &
/usr/bin/refraction-ctl reload-theme 2>/dev/null || true

# If scale or cursor changed, restart refraction-shell cleanly (~0.3s) so C++ dock/topbar adopt new scale/cursor
PREV_SIG=$(cat /tmp/refraction-display-sig-"$(id -u)" 2>/dev/null || true)
CUR_SIG="${DISPLAY_SCALE}:${CURSOR_SIZE}"
if [ "$PREV_SIG" != "$CUR_SIG" ]; then
  echo "$CUR_SIG" > /tmp/refraction-display-sig-"$(id -u)"
  systemctl --user restart --no-block refraction-shell.service 2>/dev/null || true
fi
EOF

# Frame-0 wallpaper + non-blocking session startup (sources display.env for 16px cursor & scale)
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
[ -f "$HOME/.config/refraction/display.env" ] && source "$HOME/.config/refraction/display.env"

WP="/usr/share/backgrounds/refraction/misty-forest.png"
if [ -f "$HOME/.config/refraction/theme.json" ]; then
  CAND=$(jq -r '.wallpaper // empty' "$HOME/.config/refraction/theme.json" 2>/dev/null || true)
  CAND="${CAND/#\~/$HOME}"
  [ -n "$CAND" ] && [ -f "$CAND" ] && WP="$CAND"
fi
pkill -x swaybg 2>/dev/null || true
swaybg -i "$WP" -m fill >/dev/null 2>&1 &

if [ -z "${WAYFIRE_SOCKET:-}" ]; then
  WAYFIRE_SOCKET=$(ls -1 /run/user/"$(id -u)"/wayfire-wayland-*.socket /tmp/wayfire-wayland-*.socket 2>/dev/null | tail -n 1 || true)
  export WAYFIRE_SOCKET
fi
if [ -z "${DISPLAY:-}" ]; then
  XDISP=$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="${XDISP:-:0}"
fi
export XCURSOR_THEME="${XCURSOR_THEME:-Bibata-Modern-Classic}"
export XCURSOR_SIZE="${XCURSOR_SIZE:-16}"

timeout 3 dbus-update-activation-environment --systemd \
  WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
  LIBVA_DRIVER_NAME VDPAU_DRIVER AMD_VULKAN_ICD MESA_SHADER_CACHE_MAX_SIZE \
  XCURSOR_THEME XCURSOR_SIZE >/dev/null 2>&1 || \
  systemctl --user import-environment \
    WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP WAYFIRE_SOCKET GDK_BACKEND NO_AT_BRIDGE \
    XCURSOR_THEME XCURSOR_SIZE 2>/dev/null || true

(xdg-user-dirs-update >/dev/null 2>&1 || true) &

systemctl --user daemon-reload 2>/dev/null || true
systemctl --user restart --no-block refraction-session.target 2>/dev/null || true
/usr/local/bin/refraction-start-nightlight >/dev/null 2>&1 &

(sleep 15; exec ionice -c 3 nice -n 19 /usr/bin/refraction-warmer) >/dev/null 2>&1 &
EOF

# 9. Upgraded Refraction Studio (Adds Display & Scale Tab: 80%–150% Scale, Sharp UI Density, Cursor 16/20/24px, Snap Assist)
cat << 'EOF' > /usr/local/lib/refraction/refraction-studio.py
#!/usr/bin/env python3
import json, os, shutil, subprocess, gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GdkPixbuf
from PIL import Image, ImageFilter

HOME = os.path.expanduser("~")
REF_DIR = os.path.join(HOME, ".config", "refraction")
THEME_FILE = os.path.join(REF_DIR, "theme.json")
BG_DIR = "/usr/share/backgrounds/refraction"

PRESETS = [
    {"id": "misty-forest", "name": "Misty Forest", "mode": "dark", "wallpaper": f"{BG_DIR}/misty-forest.png", "wallpaper_blur": f"{BG_DIR}/misty-forest-blur.png", "accent": "#73a9c6", "opacity": 0.82, "radius": 16},
    {"id": "warm-paper", "name": "Warm Paper", "mode": "light", "wallpaper": f"{BG_DIR}/warm-paper.png", "wallpaper_blur": f"{BG_DIR}/warm-paper-blur.png", "accent": "#8c6d46", "opacity": 0.86, "radius": 16},
    {"id": "midnight-oled", "name": "Midnight OLED", "mode": "dark", "wallpaper": f"{BG_DIR}/midnight-oled.png", "wallpaper_blur": f"{BG_DIR}/midnight-oled-blur.png", "accent": "#60a5fa", "opacity": 0.88, "radius": 14},
    {"id": "pastel-blossom", "name": "Pastel Blossom", "mode": "light", "wallpaper": f"{BG_DIR}/pastel-blossom.png", "wallpaper_blur": f"{BG_DIR}/pastel-blossom-blur.png", "accent": "#9b6b9e", "opacity": 0.84, "radius": 18},
]

SCALE_OPTIONS = [
    ("0.80", "80%  (Ultra Compact)"),
    ("0.85", "85%  (Compact)"),
    ("0.90", "90%  (Roomy)"),
    ("1.00", "100% (Native Sharp — Recommended)"),
    ("1.15", "115% (Comfortable)"),
    ("1.25", "125% (Zoomed)"),
    ("1.50", "150% (Large)"),
]

DENSITY_OPTIONS = [
    ("compact", "Compact — Windows 100% Feel (Sharp, Zero Blur)"),
    ("standard", "Standard — Native 100% Fonts"),
    ("comfortable", "Comfortable — Larger Text (112%)"),
]

CURSOR_OPTIONS = [
    ("16", "16 px  (Compact — Default)"),
    ("20", "20 px  (Medium)"),
    ("24", "24 px  (Large)"),
]

class RefractionStudio(Gtk.Window):
    def __init__(self):
        super().__init__(title="Refraction Studio")
        self.set_wmclass("refraction-studio", "refraction-studio")
        self.set_default_size(760, 500)
        self.set_resizable(False)
        self.set_position(Gtk.WindowPosition.CENTER)

        hb = Gtk.HeaderBar()
        hb.set_show_close_button(True)
        hb.set_title("Refraction Studio")
        self.set_titlebar(hb)

        self.theme = self.load_theme()
        self.css_provider = Gtk.CssProvider()
        self.apply_css()

        root = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        self.add(root)

        sidebar = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        sidebar.set_size_request(198, -1)
        sidebar.get_style_context().add_class("studio-sidebar")
        root.pack_start(sidebar, False, False, 0)

        brand = Gtk.Label(label="Personalize")
        brand.set_xalign(0)
        brand.get_style_context().add_class("studio-brand")
        sidebar.pack_start(brand, False, False, 0)

        self.stack = Gtk.Stack()
        self.stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self.stack.set_transition_duration(130)

        self.nav_buttons = {}
        nav_items = (
            ("appearance", "Themes & Wallpaper"),
            ("display", "Display, Scale & Snap"),
            ("glass", "Glass & Mode"),
            ("widgets", "Desktop Widgets"),
            ("eyecare", "Night Shift"),
        )
        for key, label in nav_items:
            btn = Gtk.Button(label=label)
            btn.get_child().set_xalign(0)
            btn.get_style_context().add_class("nav-btn")
            btn.connect("clicked", lambda b, k=key: self.set_active_nav(k))
            sidebar.pack_start(btn, False, False, 0)
            self.nav_buttons[key] = btn

        right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        right.get_style_context().add_class("studio-main")
        root.pack_start(right, True, True, 0)
        right.pack_start(self.stack, True, True, 0)

        self.stack.add_named(self.build_appearance_page(), "appearance")
        self.stack.add_named(self.build_display_page(), "display")
        self.stack.add_named(self.build_glass_page(), "glass")
        self.stack.add_named(self.build_widgets_page(), "widgets")
        self.stack.add_named(self.build_eyecare_page(), "eyecare")

        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        self.status_lbl = Gtk.Label(label="")
        self.status_lbl.set_xalign(0)
        self.status_lbl.get_style_context().add_class("studio-sub")
        footer.pack_start(self.status_lbl, True, True, 0)

        apply_btn = Gtk.Button(label="Apply Live")
        apply_btn.get_style_context().add_class("primary-btn")
        apply_btn.connect("clicked", self.on_apply)
        footer.pack_end(apply_btn, False, False, 0)
        right.pack_end(footer, False, False, 0)

        self.set_active_nav("appearance")

    def apply_css(self):
        is_light = str(self.theme.get("mode", "dark")).lower() == "light"
        acc = self.theme.get("accent", "#73a9c6")
        if is_light:
            bg, side, fg, sub = "#f4efe8", "#ebe4da", "#1e293b", "rgba(30,41,59,0.64)"
            card, border, acc_fg = "rgba(30,41,59,0.05)", "rgba(30,41,59,0.12)", "#ffffff"
        else:
            bg, side, fg, sub = "#131922", "#0e131a", "#e2e8f0", "rgba(220,227,238,0.62)"
            card, border, acc_fg = "rgba(240,244,248,0.04)", "rgba(240,244,248,0.09)", "#0e131a"

        css = f"""
        window {{ background-color: {bg}; color: {fg}; font-family: "Inter", sans-serif; }}
        .studio-sidebar {{ background-color: {side}; border-right: 1px solid {border}; padding: 18px 14px; }}
        .studio-main {{ background-color: {bg}; padding: 20px 24px; }}
        .studio-brand {{ font-size: 13px; font-weight: 600; color: {sub}; margin-bottom: 8px; padding-left: 8px; }}
        .studio-sub {{ font-size: 11.5px; color: {sub}; }}
        .nav-btn {{ background: transparent; color: {sub}; border: none; box-shadow: none; border-radius: 10px; padding: 9px 12px; font-size: 12.5px; }}
        .nav-btn:hover {{ background: {card}; color: {fg}; }}
        .nav-active {{ background: rgba(115,169,198,0.22); color: {fg}; font-weight: 600; }}
        .preset-card {{ background: {card}; border: 1px solid {border}; border-radius: 13px; padding: 10px; box-shadow: none; }}
        .preset-selected {{ border: 2px solid {acc}; background: rgba(115,169,198,0.16); }}
        .row-card {{ background: {card}; border: 1px solid {border}; border-radius: 12px; padding: 11px 14px; }}
        .secondary-btn {{ background: {card}; color: {fg}; border: 1px solid {border}; border-radius: 10px; padding: 7px 14px; box-shadow: none; }}
        .primary-btn {{ background: {acc}; color: {acc_fg}; border: none; border-radius: 10px; padding: 9px 22px; font-weight: 600; box-shadow: none; }}
        switch {{ background: {border}; border: none; border-radius: 14px; min-width: 44px; min-height: 24px; }}
        switch:checked {{ background: {acc}; }}
        switch slider {{ background: #ffffff; border-radius: 50%; min-width: 18px; min-height: 18px; margin: 3px; }}
        """
        self.css_provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), self.css_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def load_theme(self):
        d = {
            "preset": "misty-forest",
            "mode": "dark",
            "wallpaper": f"{BG_DIR}/misty-forest.png",
            "wallpaper_blur": f"{BG_DIR}/misty-forest-blur.png",
            "opacity": 0.82,
            "radius": 16,
            "accent": "#73a9c6",
            "show_clock": True,
            "show_focus": True,
            "night_light": False,
            "night_temp": 4200,
            "display_scale": 1.0,
            "ui_density": "compact",
            "cursor_size": 16,
            "snap_assist": True,
        }
        if os.path.exists(THEME_FILE):
            try:
                d.update(json.load(open(THEME_FILE, encoding="utf-8")))
            except Exception:
                pass
        return d

    def set_active_nav(self, key):
        self.stack.set_visible_child_name(key)
        for k, btn in self.nav_buttons.items():
            ctx = btn.get_style_context()
            ctx.add_class("nav-active") if k == key else ctx.remove_class("nav-active")

    def build_appearance_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        grid = Gtk.Grid(column_spacing=12, row_spacing=12)
        grid.set_column_homogeneous(True)
        self.preset_btns = {}
        for i, p in enumerate(PRESETS):
            btn = Gtk.Button()
            btn.get_style_context().add_class("preset-card")
            inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
            if os.path.exists(p["wallpaper"]):
                try:
                    inner.pack_start(Gtk.Image.new_from_pixbuf(GdkPixbuf.Pixbuf.new_from_file_at_scale(p["wallpaper"], 190, 96, False)), False, False, 0)
                except Exception:
                    pass
            inner.pack_start(Gtk.Label(label=p["name"]), False, False, 0)
            btn.add(inner)
            btn.connect("clicked", self.on_select_preset, p)
            grid.attach(btn, i % 2, i // 2, 1, 1)
            self.preset_btns[p["id"]] = btn
        self.highlight_preset(self.theme.get("preset", "misty-forest"))
        box.pack_start(grid, False, False, 0)

        wp_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        wp_row.get_style_context().add_class("row-card")
        self.wp_lbl = Gtk.Label(label=f"Wallpaper: {os.path.basename(self.theme['wallpaper'])}")
        self.wp_lbl.set_xalign(0)
        self.wp_lbl.set_ellipsize(3)
        wp_row.pack_start(self.wp_lbl, True, True, 0)
        pick = Gtk.Button(label="Choose Image")
        pick.get_style_context().add_class("secondary-btn")
        pick.connect("clicked", self.on_pick_wallpaper)
        wp_row.pack_end(pick, False, False, 0)
        box.pack_start(wp_row, False, False, 0)
        return box

    def build_display_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)

        # 1. Display Scale (Windows-style live Wayfire output scale)
        sc_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        sc_card.get_style_context().add_class("row-card")
        sc_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        sc_lbl = Gtk.Label(label="Display Scale (Output)")
        sc_lbl.set_xalign(0)
        sc_row.pack_start(sc_lbl, True, True, 0)
        self.cb_scale = Gtk.ComboBoxText()
        for sid, label in SCALE_OPTIONS:
            self.cb_scale.append(sid, label)
        cur_scale = f"{float(self.theme.get('display_scale', 1.0)):.2f}"
        if not self.cb_scale.set_active_id(cur_scale):
            self.cb_scale.set_active_id("1.00")
        sc_row.pack_end(self.cb_scale, False, False, 0)
        sc_card.pack_start(sc_row, False, False, 0)
        sc_hint = Gtk.Label(label="100% is pixel-sharp native resolution. Use 85%–90% for extra room on 1366×768 screens.")
        sc_hint.set_xalign(0)
        sc_hint.get_style_context().add_class("studio-sub")
        sc_card.pack_start(sc_hint, False, False, 0)
        box.pack_start(sc_card, False, False, 0)

        # 2. Sharp UI & Text Density (zero-blur alternative to fractional scaling)
        dn_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        dn_card.get_style_context().add_class("row-card")
        dn_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        dn_lbl = Gtk.Label(label="UI & Text Density")
        dn_lbl.set_xalign(0)
        dn_row.pack_start(dn_lbl, True, True, 0)
        self.cb_density = Gtk.ComboBoxText()
        for did, label in DENSITY_OPTIONS:
            self.cb_density.append(did, label)
        if not self.cb_density.set_active_id(str(self.theme.get("ui_density", "compact"))):
            self.cb_density.set_active_id("compact")
        dn_row.pack_end(self.cb_density, False, False, 0)
        dn_card.pack_start(dn_row, False, False, 0)
        dn_hint = Gtk.Label(label="Applies cleanly to new app windows & browsers with zero fractional scaling blur.")
        dn_hint.set_xalign(0)
        dn_hint.get_style_context().add_class("studio-sub")
        dn_card.pack_start(dn_hint, False, False, 0)
        box.pack_start(dn_card, False, False, 0)

        # 3. Cursor Size (Native Bibata sizes)
        cur_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        cur_row.get_style_context().add_class("row-card")
        cur_lbl = Gtk.Label(label="Pointer / Cursor Size")
        cur_lbl.set_xalign(0)
        cur_row.pack_start(cur_lbl, True, True, 0)
        self.cb_cursor = Gtk.ComboBoxText()
        for cid, label in CURSOR_OPTIONS:
            self.cb_cursor.append(cid, label)
        if not self.cb_cursor.set_active_id(str(int(self.theme.get("cursor_size", 16)))):
            self.cb_cursor.set_active_id("16")
        cur_row.pack_end(self.cb_cursor, False, False, 0)
        box.pack_start(cur_row, False, False, 0)

        # 4. Windows 11 Snap Assist Toggle + Shortcut Reference
        self.sw_snap_assist = self.add_toggle(
            box,
            "Show Snap Assist (Suggest next window after snapping)",
            self.theme.get("snap_assist", True),
        )
        snap_info = Gtk.Label(
            label="Snap Shortcuts:  Win+Z (All 6 Layouts) · Win+Arrows (Halves & Quarters) · Win+Alt+Up/Down (Top/Bottom) · Drag to Edge"
        )
        snap_info.set_xalign(0)
        snap_info.set_line_wrap(True)
        snap_info.get_style_context().add_class("studio-sub")
        box.pack_start(snap_info, False, False, 0)
        return box

    def highlight_preset(self, pid):
        for k, btn in self.preset_btns.items():
            ctx = btn.get_style_context()
            ctx.add_class("preset-selected") if k == pid else ctx.remove_class("preset-selected")

    def on_select_preset(self, btn, p):
        self.theme.update(p)
        self.sc_opacity.set_value(int(p["opacity"] * 100))
        self.sc_radius.set_value(p["radius"])
        self.cb_mode.set_active_id(p["mode"])
        self.wp_lbl.set_text(f"Wallpaper: {os.path.basename(p['wallpaper'])}")
        self.highlight_preset(p["id"])
        self.on_apply(None)

    def on_pick_wallpaper(self, btn):
        dlg = Gtk.FileChooserDialog(title="Choose Wallpaper", parent=self, action=Gtk.FileChooserAction.OPEN)
        dlg.add_buttons(Gtk.STOCK_CANCEL, Gtk.ResponseType.CANCEL, Gtk.STOCK_OPEN, Gtk.ResponseType.OK)
        flt = Gtk.FileFilter()
        flt.set_name("Images")
        [flt.add_pattern(x) for x in ("*.png", "*.jpg", "*.jpeg", "*.webp")]
        dlg.add_filter(flt)
        if dlg.run() == Gtk.ResponseType.OK:
            src = dlg.get_filename()
            os.makedirs(REF_DIR, exist_ok=True)
            dst = os.path.join(REF_DIR, "custom-wallpaper.png")
            blur_dst = os.path.join(REF_DIR, "custom-wallpaper-blur.png")
            shutil.copy2(src, dst)
            try:
                Image.open(src).convert("RGB").filter(ImageFilter.GaussianBlur(radius=22)).save(blur_dst)
            except Exception:
                blur_dst = dst
            self.theme.update({"preset": "custom", "wallpaper": dst, "wallpaper_blur": blur_dst})
            self.wp_lbl.set_text(f"Wallpaper: {os.path.basename(src)}")
            self.highlight_preset("")
            self.on_apply(None)
        dlg.destroy()

    def build_glass_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sc_opacity = self.add_slider(box, "Glass Opacity (%)", 60, 96, 2, int(self.theme.get("opacity", 0.82) * 100))
        self.sc_radius = self.add_slider(box, "Corner Radius (px)", 10, 22, 1, self.theme.get("radius", 16))
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        row.get_style_context().add_class("row-card")
        lbl = Gtk.Label(label="Appearance Mode")
        lbl.set_xalign(0)
        row.pack_start(lbl, True, True, 0)
        self.cb_mode = Gtk.ComboBoxText()
        self.cb_mode.append("dark", "Dark Glass")
        self.cb_mode.append("light", "Warm Paper Light")
        self.cb_mode.set_active_id(self.theme.get("mode", "dark"))
        row.pack_end(self.cb_mode, False, False, 0)
        box.pack_start(row, False, False, 0)
        return box

    def build_widgets_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sw_clock = self.add_toggle(box, "Show Desktop Clock", self.theme.get("show_clock", True))
        self.sw_focus = self.add_toggle(box, "Show Focus Checklist Card", self.theme.get("show_focus", True))
        return box

    def build_eyecare_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.sw_night = self.add_toggle(box, "Enable Night Shift (Blue-Light Filter)", self.theme.get("night_light", False))
        self.sc_temp = self.add_slider(box, "Warmth Temperature (K)", 3200, 5200, 100, self.theme.get("night_temp", 4200))
        return box

    def add_slider(self, parent, title, low, high, step, val):
        c = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        c.get_style_context().add_class("row-card")
        l = Gtk.Label(label=title)
        l.set_xalign(0)
        c.pack_start(l, False, False, 0)
        sc = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, low, high, step)
        sc.set_value(val)
        sc.set_digits(0)
        sc.set_value_pos(Gtk.PositionType.RIGHT)
        c.pack_start(sc, False, False, 0)
        parent.pack_start(c, False, False, 0)
        return sc

    def add_toggle(self, parent, title, active):
        r = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        r.get_style_context().add_class("row-card")
        l = Gtk.Label(label=title)
        l.set_xalign(0)
        r.pack_start(l, True, True, 0)
        sw = Gtk.Switch()
        sw.set_active(bool(active))
        sw.set_valign(Gtk.Align.CENTER)
        r.pack_end(sw, False, False, 0)
        parent.pack_start(r, False, False, 0)
        return sw

    def on_apply(self, btn):
        self.theme.update({
            "opacity": round(self.sc_opacity.get_value() / 100.0, 2),
            "radius": int(self.sc_radius.get_value()),
            "mode": self.cb_mode.get_active_id() or "dark",
            "show_clock": self.sw_clock.get_active(),
            "show_focus": self.sw_focus.get_active(),
            "night_light": self.sw_night.get_active(),
            "night_temp": int(self.sc_temp.get_value()),
            "display_scale": float(self.cb_scale.get_active_id() or "1.00"),
            "ui_density": self.cb_density.get_active_id() or "compact",
            "cursor_size": int(self.cb_cursor.get_active_id() or "16"),
            "snap_assist": self.sw_snap_assist.get_active(),
        })
        os.makedirs(REF_DIR, exist_ok=True)
        with open(THEME_FILE, "w", encoding="utf-8") as f:
            json.dump(self.theme, f, indent=2)
        self.apply_css()
        subprocess.Popen(["/usr/local/bin/refraction-apply-theme"])
        self.status_lbl.set_text("Applied live (reopen browsers if you changed UI Density).")

if __name__ == "__main__":
    w = RefractionStudio()
    w.connect("destroy", Gtk.main_quit)
    w.show_all()
    Gtk.main()
EOF
chmod 755 /usr/local/lib/refraction/refraction-studio.py

cat << 'EOF' > /usr/local/bin/refraction-studio
#!/bin/bash
exec /usr/local/lib/refraction/refraction-studio.py "$@"
EOF

# 10. Channel-Aware OTA Engine & Preserved Settings Wrappers
cat << 'EOF' > /usr/local/bin/refraction-apply-ota
#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
MODE="${1:-}"
if [ "$MODE" = "--ota" ]; then
  SCRIPT="${2:-}"; NEW_VER="${3:-}"; TARGET_USER="${4:-refraction}"; TARGET_HOME="${5:-/home/refraction}"
  [ -n "$SCRIPT" ] && [ -f "$SCRIPT" ] || { echo "Error: Missing update script."; exit 1; }
  export REFRACTION_USER="$TARGET_USER" REFRACTION_HOME="$TARGET_HOME"
  chmod +x "$SCRIPT"
  echo "==> Running Refraction OS patch (target version: ${NEW_VER:-custom})..."
  bash "$SCRIPT"
  if [ -n "$NEW_VER" ]; then mkdir -p /etc/refraction; echo "$NEW_VER" > /etc/refraction/version; fi
  echo "==> Patch completed successfully."
  exit 0
fi
if [ "$MODE" = "--apt" ]; then
  echo "==> Checking Debian, Browser & Driver repositories..."
  apt-get update
  apt-get -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade
  apt-get -y autoremove && apt-get clean
  echo "==> All system packages, drivers & browsers are up to date."
  exit 0
fi
exit 1
EOF

cat << 'EOF' > /usr/local/bin/refraction-ota
#!/bin/bash
set -euo pipefail
REPO="XeeksSID/refraction-os"
CONF="/etc/refraction/machine.conf"
VER_FILE="/etc/refraction/version"
API_HDR=(-H "Accept: application/vnd.github.raw+json" -H "User-Agent: RefractionOTA")

CHANNEL="stable"
BOOT_LOCKED="true"
[ -f "$CONF" ] && source "$CONF"

save_conf() {
  mkdir -p /etc/refraction
  printf 'CHANNEL=%s\nBOOT_LOCKED=%s\n' "$CHANNEL" "$BOOT_LOCKED" > "$CONF"
}

manifest_path() {
  if [ "$CHANNEL" = "beta" ]; then echo "ota/manifest-beta.json"; else echo "ota/manifest.json"; fi
}

CMD="${1:-status}"
case "$CMD" in
  status|check)
    CUR=$(cat "$VER_FILE" 2>/dev/null || echo "unknown")
    MP=$(manifest_path)
    JSON=$(curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/${MP}")
    LATEST=$(jq -r '.version // "unknown"' <<< "$JSON")
    TITLE=$(jq -r '.title // ""' <<< "$JSON")
    echo "Installed : v${CUR}"
    echo "Channel   : ${CHANNEL} (${MP})"
    echo "Boot Lock : ${BOOT_LOCKED}"
    echo "Latest    : v${LATEST} — ${TITLE}"
    ;;
  channel)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota channel beta|stable"; exit 1; }
    NEW_CH="${2:-}"
    [[ "$NEW_CH" =~ ^(beta|stable)$ ]] || { echo "Usage: sudo refraction-ota channel beta|stable"; exit 1; }
    CHANNEL="$NEW_CH"
    save_conf
    echo "Switched update channel to: ${CHANNEL}"
    ;;
  lock-boot)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
    BOOT_LOCKED="true"; save_conf; echo "BOOT_LOCKED=true (GRUB/Plymouth/initramfs protected)."
    ;;
  unlock-boot)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo."; exit 1; }
    BOOT_LOCKED="false"; save_conf; echo "BOOT_LOCKED=false (next upgrade may update boot layer, then auto-relocks)."
    ;;
  upgrade)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota upgrade [--unlock-boot]"; exit 1; }
    EXTRA_FLAG=""
    [ "${2:-}" = "--unlock-boot" ] && EXTRA_FLAG="--unlock-boot"
    MP=$(manifest_path)
    JSON=$(curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/${MP}")
    LATEST=$(jq -r '.version' <<< "$JSON")
    echo "==> Fetching update v${LATEST} (${CHANNEL} channel)..."
    TMP_UPD=$(mktemp /tmp/refraction-ota-XXXXXX.sh)
    trap 'rm -f "$TMP_UPD"' EXIT
    curl -fsSL "${API_HDR[@]}" "https://api.github.com/repos/${REPO}/contents/ota/update.sh" -o "$TMP_UPD"
    chmod 755 "$TMP_UPD"
    TARGET_USER="${SUDO_USER:-$(awk -F: '$3 >= 1000 && $3 < 65000 && $6 ~ /^\/home\// { print $1; exit }' /etc/passwd || true)}"
    TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6 || echo "/home/$TARGET_USER")
    REFRACTION_USER="$TARGET_USER" REFRACTION_HOME="$TARGET_HOME" bash "$TMP_UPD" $EXTRA_FLAG
    ;;
  rollback)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo refraction-ota rollback"; exit 1; }
    exec /usr/local/sbin/refraction-rollback
    ;;
  *)
    echo "Usage: refraction-ota {status|channel beta|stable|lock-boot|unlock-boot|upgrade [--unlock-boot]|rollback}"
    exit 1
    ;;
esac
EOF

if [ ! -x /usr/local/bin/refraction-bluetooth ]; then
  cat << 'EOF' > /usr/local/bin/refraction-bluetooth
#!/bin/bash
/usr/sbin/rfkill unblock bluetooth 2>/dev/null || true
bluetoothctl power on >/dev/null 2>&1 || true
exec blueman-manager "$@"
EOF
fi

if [ ! -x /usr/local/bin/refraction-wifi ]; then
  cat << 'EOF' > /usr/local/bin/refraction-wifi
#!/bin/bash
/usr/sbin/rfkill unblock wifi 2>/dev/null || true
exec foot --app-id=refraction-wifi -T "Wi-Fi Networks" nmtui-connect
EOF
fi

if [ ! -x /usr/local/bin/refraction-update ]; then
  cat << 'EOF' > /usr/local/bin/refraction-update
#!/bin/bash
exec foot --app-id=refraction-update -T "Refraction Update" bash -c 'refraction-ota status; echo ""; read -rp "Install update now? [y/N] " ans; [[ "$ans" =~ ^[Yy]$ ]] && sudo refraction-ota upgrade; read -rp "Press Enter to close..."'
EOF
fi

chmod 755 \
  /usr/local/bin/refraction-snap \
  /usr/local/bin/refraction-brave /usr/local/bin/refraction-edge \
  /usr/local/bin/refraction-gemini /usr/local/bin/refraction-files \
  /usr/local/bin/refraction-launcher /usr/local/bin/refraction-spotlight \
  /usr/local/bin/refraction-taskview /usr/local/bin/refraction-power \
  /usr/local/bin/refraction-sysmon /usr/local/bin/refraction-clipboard \
  /usr/local/bin/refraction-control-center /usr/local/bin/refraction-brightness \
  /usr/local/bin/refraction-volume /usr/local/bin/refraction-screenshot \
  /usr/local/bin/refraction-lock /usr/local/bin/refraction-start-nightlight \
  /usr/local/bin/refraction-power-action /usr/local/bin/refraction-shutdown-ui \
  /usr/local/bin/refraction-apply-theme /usr/local/bin/refraction-session-start \
  /usr/local/bin/refraction-bluetooth /usr/local/bin/refraction-apply-ota \
  /usr/local/bin/refraction-ota /usr/local/bin/refraction-wifi \
  /usr/local/bin/refraction-studio /usr/local/bin/refraction-update

# 11. 16px Crisp Bibata Cursor, GTK Defaults, .bash_profile & Wayfire Win11 Snap Config
cat << 'EOF' > /usr/share/icons/default/index.theme
[Icon Theme]
Inherits=Bibata-Modern-Classic
EOF

cat << 'EOF' > /usr/share/glib-2.0/schemas/99-refraction-macos.gschema.override
[org.gnome.desktop.wm.preferences]
button-layout=':minimize,maximize,close'
[org.gnome.desktop.interface]
cursor-theme='Bibata-Modern-Classic'
cursor-size=16
font-name='Inter 9'
text-scaling-factor=0.90
color-scheme='prefer-dark'
EOF
glib-compile-schemas /usr/share/glib-2.0/schemas/ || true

write_desktop_profile() {
  local TARGET_HOME="$1"
  local TARGET_CFG="$TARGET_HOME/.config"
  local PRESERVE_THEME="$2"
  mkdir -p "$TARGET_CFG/refraction" "$TARGET_CFG/gtk-3.0" "$TARGET_CFG/gtk-4.0"

  cat << 'EOF' > "$TARGET_HOME/.bash_profile"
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
  export XCURSOR_THEME=Bibata-Modern-Classic
  export XCURSOR_SIZE=16
  [ -f "$HOME/.config/refraction/display.env" ] && . "$HOME/.config/refraction/display.env"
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

  if [ "$PRESERVE_THEME" != "1" ] || [ ! -f "$TARGET_CFG/refraction/theme.json" ]; then
    cat << 'EOF' > "$TARGET_CFG/refraction/theme.json"
{
  "preset": "misty-forest",
  "mode": "dark",
  "wallpaper": "/usr/share/backgrounds/refraction/misty-forest.png",
  "wallpaper_blur": "/usr/share/backgrounds/refraction/misty-forest-blur.png",
  "opacity": 0.82,
  "radius": 16,
  "accent": "#73a9c6",
  "show_clock": true,
  "show_focus": true,
  "night_light": false,
  "night_temp": 4200,
  "display_scale": 1.0,
  "ui_density": "compact",
  "cursor_size": 16,
  "snap_assist": true
}
EOF
  else
    # Add new display/cursor/snap defaults to existing theme.json without overwriting wallpaper/mode
    tmp_t=$(mktemp)
    jq '.display_scale = (.display_scale // 1.0) | .ui_density = (.ui_density // "compact") | .cursor_size = (.cursor_size // 16) | .snap_assist = (if has("snap_assist") then .snap_assist else true end)' \
      "$TARGET_CFG/refraction/theme.json" > "$tmp_t" && mv -f "$tmp_t" "$TARGET_CFG/refraction/theme.json" || rm -f "$tmp_t"
  fi

  local THEME_MODE="dark" DISPLAY_SCALE="1.0" UI_DENSITY="compact" CURSOR_SIZE="16"
  THEME_MODE=$(jq -r '.mode // "dark"' "$TARGET_CFG/refraction/theme.json" 2>/dev/null || echo "dark")
  DISPLAY_SCALE=$(jq -r '.display_scale // 1.0' "$TARGET_CFG/refraction/theme.json" 2>/dev/null || echo "1.0")
  UI_DENSITY=$(jq -r '.ui_density // "compact"' "$TARGET_CFG/refraction/theme.json" 2>/dev/null || echo "compact")
  CURSOR_SIZE=$(jq -r '.cursor_size // 16' "$TARGET_CFG/refraction/theme.json" 2>/dev/null || echo "16")

  local FONT_NAME="Inter 9" BROWSER_SCALE="0.90"
  case "$UI_DENSITY" in
    standard)    FONT_NAME="Inter 10"; BROWSER_SCALE="1.0" ;;
    comfortable) FONT_NAME="Inter 11"; BROWSER_SCALE="1.12" ;;
  esac

  cat << ENVEOF > "$TARGET_CFG/refraction/display.env"
export XCURSOR_THEME=Bibata-Modern-Classic
export XCURSOR_SIZE=${CURSOR_SIZE}
export BROWSER_SCALE=${BROWSER_SCALE}
ENVEOF

  local GTK_THEME="Adwaita-dark" DARK_FLAG=1 TB_BG="#151b24" TB_INACT="#10151d" TB_FG="#e2e8f0" TB_BORDER="rgba(240, 244, 248, 0.10)"
  local WF_ACT="0.082 0.106 0.141 1.0" WF_INACT="0.063 0.082 0.114 1.0"
  if [ "$THEME_MODE" = "light" ]; then
    GTK_THEME="Adwaita"; DARK_FLAG=0; TB_BG="#ebe4da"; TB_INACT="#dfd8ce"; TB_FG="#1e293b"; TB_BORDER="rgba(30, 41, 59, 0.14)"
    WF_ACT="0.922 0.894 0.855 1.0"; WF_INACT="0.875 0.847 0.808 1.0"
  fi

  for gtkver in gtk-3.0 gtk-4.0; do
    cat << EOF > "$TARGET_CFG/$gtkver/settings.ini"
[Settings]
gtk-theme-name=${GTK_THEME}
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=${FONT_NAME}
gtk-application-prefer-dark-theme=${DARK_FLAG}
gtk-cursor-theme-name=Bibata-Modern-Classic
gtk-cursor-theme-size=${CURSOR_SIZE}
gtk-decoration-layout=:minimize,maximize,close
EOF
    cat << EOF > "$TARGET_CFG/$gtkver/gtk.css"
headerbar, .titlebar { background-color: ${TB_BG}; background-image: none; color: ${TB_FG}; border-bottom: 1px solid ${TB_BORDER}; box-shadow: none; }
headerbar:backdrop, .titlebar:backdrop { background-color: ${TB_INACT}; color: alpha(${TB_FG}, 0.65); }
headerbar button.titlebutton, .titlebar button.titlebutton { min-width: 14px; min-height: 14px; padding: 0; margin: 0 4px; border-radius: 9999px; border: none; box-shadow: none; background-image: none; color: transparent; }
headerbar button.titlebutton image, .titlebar button.titlebutton image { -gtk-icon-transform: scale(0.65); }
headerbar button.titlebutton.minimize, .titlebar button.titlebutton.minimize { background-color: #febc2e; }
headerbar button.titlebutton.maximize, .titlebar button.titlebutton.maximize { background-color: #28c840; }
headerbar button.titlebutton.close, .titlebar button.titlebutton.close { background-color: #ff5f57; }
headerbar:backdrop button.titlebutton, .titlebar:backdrop button.titlebutton { background-color: alpha(${TB_FG}, 0.25); color: transparent; }
headerbar button.titlebutton:hover, .titlebar button.titlebutton:hover { color: rgba(0, 0, 0, 0.78); background-image: none; box-shadow: none; opacity: 0.94; }
EOF
  done

  local WF_PLUGINS="foreign-toplevel alpha animate autostart blur command decoration grid ipc ipc-rules move place resize switcher vswitch window-rules wm-actions"
  [ "$HAS_WINSHADOWS" = "1" ] && WF_PLUGINS="${WF_PLUGINS} winshadows"

  cat << EOF > "$TARGET_CFG/wayfire.ini"
[core]
plugins = ${WF_PLUGINS}
preferred_decoration_mode = client
xwayland = true

[autostart]
autostart_wf_shell = false
session = /usr/local/bin/refraction-session-start

[input]
natural_scroll = true
tap_to_click = true
disable_while_typing = true
mouse_accel_profile = adaptive
cursor_theme = Bibata-Modern-Classic
cursor_size = ${CURSOR_SIZE}

[blur]
method = kawase
kawase_degrade = 3
kawase_iterations = 1
kawase_offset = 2.0

[animate]
open_animation = fade
close_animation = fade
minimize_animation = fade
duration = 115
startup_duration = 120
enabled_for = (type is "toplevel" | (type is "x-or" & focussable is true))

[place]
mode = center

[move]
activate = <super> BTN_LEFT
enable_snap = true
enable_snap_off = true
snap_threshold = 12
quarter_snap_threshold = 50
join_views = true

[grid]
duration = 160
type = simple
slot_l = none
slot_r = none
slot_c = none
slot_t = none
slot_b = none
slot_tl = none
slot_tr = none
slot_bl = none
slot_br = none
restore = none

[switcher]
next_view = <alt> KEY_TAB
prev_view = <alt> <shift> KEY_TAB
duration = 95
initial_animation = 80
view_thumbnail_scale = 1.0

[decoration]
active_color = ${WF_ACT}
inactive_color = ${WF_INACT}
border_size = 1
title_height = 20
font = Inter Medium 9
button_order = minimize maximize close
ignore_views = (app_id contains "brave") | (app_id contains "Brave") | (app_id contains "edge") | (app_id contains "Edge") | (app_id contains "msedge") | (app_id contains "gemini") | (app_id contains "chromium") | (app_id contains "foot") | (app_id contains "refraction-") | (app_id contains "sumatra") | (app_id contains "Sumatra")

[winshadows]
enabled_views = type is "toplevel" & floating is true
shadow_color = 0.0 0.0 0.0 0.52
shadow_radius = 28
vertical_offset = 6
horizontal_offset = 0
glow_intensity = 0.0

[wm-actions]
toggle_maximize = <alt> KEY_F10
minimize = <super> KEY_H

[command]
binding_launcher = <super>
command_launcher = /usr/local/bin/refraction-launcher
binding_spotlight = <alt> KEY_SPACE
command_spotlight = /usr/local/bin/refraction-spotlight
binding_taskview = <super> KEY_TAB
command_taskview = /usr/local/bin/refraction-taskview
binding_clipboard = <super> KEY_V
command_clipboard = /usr/local/bin/refraction-clipboard
binding_showdesk = <super> KEY_D
command_showdesk = /usr/bin/refraction-ctl show-desktop
binding_sysmon = <ctrl> <shift> KEY_ESC
command_sysmon = /usr/local/bin/refraction-sysmon
binding_cad = <ctrl> <alt> KEY_DELETE
command_cad = /usr/local/bin/refraction-sysmon
binding_terminal = <super> KEY_ENTER
command_terminal = foot
binding_lock = <super> KEY_L
command_lock = /usr/local/bin/refraction-lock

# Complete Windows 11 Snap Layouts (Win+Z) & Progressive Multitasking (Win+Arrows)
binding_snap_flyout = <super> KEY_Z
command_snap_flyout = /usr/local/bin/refraction-snap flyout
binding_snap_left = <super> KEY_LEFT
command_snap_left = /usr/local/bin/refraction-snap left
binding_snap_right = <super> KEY_RIGHT
command_snap_right = /usr/local/bin/refraction-snap right
binding_snap_up = <super> KEY_UP
command_snap_up = /usr/local/bin/refraction-snap up
binding_snap_down = <super> KEY_DOWN
command_snap_down = /usr/local/bin/refraction-snap down
binding_snap_top = <super> <alt> KEY_UP
command_snap_top = /usr/local/bin/refraction-snap top
binding_snap_bottom = <super> <alt> KEY_DOWN
command_snap_bottom = /usr/local/bin/refraction-snap bottom

binding_ss_area = KEY_SYSRQ
command_ss_area = /usr/local/bin/refraction-screenshot area
binding_ss_area_alt = KEY_PRINT
command_ss_area_alt = /usr/local/bin/refraction-screenshot area
binding_ss_win = <super> <shift> KEY_S
command_ss_win = /usr/local/bin/refraction-screenshot area
binding_ss_full = <shift> KEY_SYSRQ
command_ss_full = /usr/local/bin/refraction-screenshot full
binding_ss_full_alt = <shift> KEY_PRINT
command_ss_full_alt = /usr/local/bin/refraction-screenshot full
binding_vol_up = KEY_VOLUMEUP
command_vol_up = /usr/local/bin/refraction-volume up
binding_vol_down = KEY_VOLUMEDOWN
command_vol_down = /usr/local/bin/refraction-volume down
binding_vol_mute = KEY_MUTE
command_vol_mute = /usr/local/bin/refraction-volume mute
binding_brt_up = KEY_BRIGHTNESSUP
command_brt_up = /usr/local/bin/refraction-brightness up
binding_brt_down = KEY_BRIGHTNESSDOWN
command_brt_down = /usr/local/bin/refraction-brightness down
EOF

  # Write explicit output scale for connected panels (100% = 1.0 native sharp)
  if [ "$MODE_FLAG" = "ota" ]; then
    for st in /sys/class/drm/card*-*/status; do
      [ -f "$st" ] || continue
      if [ "$(cat "$st" 2>/dev/null || true)" = "connected" ]; then
        base=$(basename "$(dirname "$st")")
        oname="${base#card*-}"
        printf '\n[output:%s]\nscale = %s\n' "$oname" "$DISPLAY_SCALE" >> "$TARGET_CFG/wayfire.ini"
      fi
    done
  fi
}

write_desktop_profile "/etc/skel" "0"
for gtkver in gtk-3.0 gtk-4.0; do
  mkdir -p "/etc/$gtkver"
  cp "$SKEL_CFG/$gtkver/settings.ini" "/etc/$gtkver/settings.ini"
done

# Sync all real user accounts on OTA (preserving wallpaper/mode + applying cursor/scale live)
if [ "$MODE_FLAG" = "ota" ]; then
  while IFS=: read -r uname _ uid _ _ uhome _; do
    [ "$uid" -ge 1000 ] && [ "$uid" -lt 65000 ] && [ -d "$uhome" ] || continue
    rm -rf "$uhome/.config/waybar" "$uhome/.config/swaync" 2>/dev/null || true
    write_desktop_profile "$uhome" "1"
    usermod -aG video "$uname" 2>/dev/null || true

    for fp in \
      "$uhome"/.config/microsoft-edge/*/Preferences \
      "$uhome"/.config/BraveSoftware/Brave-Browser/*/Preferences; do
      [ -f "$fp" ] || continue
      tmp=$(mktemp "${fp}.XXXXXX") && jq '.browser = ((.browser // {}) + {"custom_chrome_frame": true})' "$fp" > "$tmp" && mv -f "$tmp" "$fp" || rm -f "${tmp:-}"
    done
    chown -R "$uname:$uname" "$uhome/.config" "$uhome/.bash_profile" 2>/dev/null || true

    # Apply live gsettings & refresh C++ shell immediately for logged-in user
    if [ -d "/run/user/$uid" ]; then
      su - "$uname" -c "XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus /usr/local/bin/refraction-apply-theme" >/dev/null 2>&1 || true
    fi
  done < /etc/passwd
fi

python3 -m py_compile \
  /usr/local/lib/refraction/refraction-snap.py \
  /usr/local/lib/refraction/refraction-studio.py

gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Dark 2>/dev/null || true
echo "==> [Layer 1/3] Complete."
