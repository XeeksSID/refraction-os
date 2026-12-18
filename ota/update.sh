#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v1.1.0] Native 60 FPS Taskbar, Edge Popup Fix & OS-Wide Tactile Polish ==="

mkdir -p "$USER_CFG/waybar" "$USER_CFG/swaync" "$USER_CFG/refraction" "$USER_CFG/gtk-3.0" "$USER_CFG/gtk-4.0" \
         "$SKEL_CFG/waybar" "$SKEL_CFG/swaync" "$SKEL_CFG/refraction" \
         /usr/local/lib/refraction /usr/local/share/applications

# ------------------------------------------------------------------------------
# 1. Boot Safety Guard (Ensure console=tty3 & Bad TTY Clear Never Come Back)
# ------------------------------------------------------------------------------
if [ -f /etc/default/grub.d/99-refraction-boot.cfg ]; then
  if grep -q "console=tty3" /etc/default/grub.d/99-refraction-boot.cfg; then
    sed -i 's/ console=tty3//g' /etc/default/grub.d/99-refraction-boot.cfg
    update-grub || true
  fi
fi

cat << 'EOF' > /etc/skel/.bash_profile
[ -f ~/.profile ] && . ~/.profile
[ -f ~/.bashrc ] && . ~/.bashrc
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ]; then
  export XDG_CURRENT_DESKTOP=wayfire
  export XDG_SESSION_TYPE=wayland
  export GDK_BACKEND=wayland
  export MOZ_ENABLE_WAYLAND=1
  export NO_AT_BRIDGE=1
  export XCURSOR_SIZE=24
  clear
  exec wayfire >/dev/null 2>&1
fi
EOF
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"

# ------------------------------------------------------------------------------
# 2. Fix Microsoft Edge Sign-In / Profile / Extension Popups (XWayland Mode)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/bin/refraction-edge
#!/bin/bash
exec /usr/bin/microsoft-edge-stable \
  --ozone-platform=x11 \
  --enable-features=VaapiVideoDecodeLinuxGL \
  --ignore-gpu-blocklist \
  "$@"
EOF
chmod +x /usr/local/bin/refraction-edge

cat << 'EOF' > /usr/local/share/applications/microsoft-edge.desktop
[Desktop Entry]
Version=1.0
Name=Microsoft Edge
GenericName=Web Browser
Comment=Browse the web and earn Microsoft Rewards
Exec=/usr/local/bin/refraction-edge %U
Icon=microsoft-edge
Terminal=false
Type=Application
Categories=Network;WebBrowser;
MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
EOF

# ------------------------------------------------------------------------------
# 3. Native 60 FPS Windows 11 / macOS-Grade Taskbar & Dock (refraction-dock.py)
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

WIN_H = 104
PILL_H = 56
MARGIN_BOTTOM = 10
SLOT_W = 50
PAD_X = 12
SEP_W = 14
BASE_ICON = 34.0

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


def hex_to_rgb(h, default=(0.451, 0.663, 0.776)):
    try:
        s = h.strip().lstrip("#")
        if len(s) == 6:
            return (int(s[0:2], 16) / 255.0, int(s[2:4], 16) / 255.0, int(s[4:6], 16) / 255.0)
    except Exception:
        pass
    return default


def load_theme():
    t = {"mode": "dark", "opacity": 0.78, "radius": 18, "accent": "#73a9c6"}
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

        # State
        self.items = []
        self.anim = {}  # key -> {scale, lift, hover_a, pill_w, launch_t}
        self.hover_idx = -1
        self.pressed_idx = -1
        self.pointer_inside = False
        self.dock_blocked = False
        self.manual_force_show = False
        self.peek_until = 0.0
        self.hide_progress = 0.0  # 0.0 = visible, 1.0 = slid down
        self.menu_open = False
        self.cur_win_w = 0
        self.last_input_hidden = None
        self.last_pill_geom = (0, 0, 0, 0)
        self.views_lock = threading.Lock()
        self.raw_views = []

        self.rebuild_items()
        self.show_all()
        GLib.idle_add(self.update_input_region)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        signal.signal(signal.SIGHUP, lambda s, f: GLib.idle_add(self.reload_theme))

        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.poll_loop, daemon=True).start()
        GLib.timeout_add(16, self.on_frame)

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
        menuitem {
            border-radius: 8px;
            padding: 7px 14px;
            color: #e2e8f0;
        }
        menuitem:hover {
            background-color: rgba(115, 169, 198, 0.24);
            color: #ffffff;
        }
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
        return False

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
            time.sleep(0.6)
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

        # Clear launch bounce once a newly launched app maps
        for it in new_items:
            st = self.anim.setdefault(it["key"], {"scale": 1.0, "lift": 0.0, "hover_a": 0.0, "pill_w": 0.0, "launch_t": 0.0})
            if it["open"] and st["launch_t"] > 0.0:
                st["launch_t"] = 0.0

        self.items = new_items
        self.ensure_window_size()
        self.area.queue_draw()
        return False

    def compute_layout(self):
        n_pinned = sum(1 for it in self.items if it["pinned"])
        n_dyn = len(self.items) - n_pinned
        has_sep = n_dyn > 0
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if has_sep else 0)
        win_w = max(self.cur_win_w or 480, int(pill_w) + 64)
        pill_x = (win_w - pill_w) / 2.0
        base_y = WIN_H - MARGIN_BOTTOM - PILL_H
        slide_offset = (PILL_H + MARGIN_BOTTOM + 6) * (self.hide_progress ** 1.6)
        pill_y = base_y + slide_offset

        rects = []
        x = pill_x + PAD_X
        sep_x = None
        for idx, it in enumerate(self.items):
            if has_sep and idx == n_pinned:
                sep_x = x + SEP_W / 2.0
                x += SEP_W
            rects.append((x, pill_y, SLOT_W, PILL_H))
            x += SLOT_W
        return pill_x, pill_y, pill_w, PILL_H, sep_x, rects

    def ensure_window_size(self):
        n_dyn = sum(1 for it in self.items if not it["pinned"])
        pill_w = PAD_X * 2 + len(self.items) * SLOT_W + (SEP_W if n_dyn > 0 else 0)
        want_w = max(480, int(pill_w) + 64)
        if want_w != self.cur_win_w:
            self.cur_win_w = want_w
            self.set_size_request(want_w, WIN_H)
            self.resize(want_w, WIN_H)
            GLib.idle_add(self.update_input_region)

    def update_input_region(self):
        gdk_win = self.get_window()
        if gdk_win is None:
            return False
        pill_x, pill_y, pill_w, pill_h, _, _ = self.compute_layout()
        is_hidden = self.hide_progress >= 0.88
        geom = (int(pill_x), int(pill_y), int(pill_w), int(pill_h))
        if is_hidden == self.last_input_hidden and geom == self.last_pill_geom:
            return False
        self.last_input_hidden = is_hidden
        self.last_pill_geom = geom

        if is_hidden:
            rect = cairo.RectangleInt(int(pill_x), WIN_H - 4, max(1, int(pill_w)), 4)
        else:
            rect = cairo.RectangleInt(
                max(0, int(pill_x) - 4),
                max(0, int(pill_y) - 6),
                max(1, int(pill_w) + 8),
                max(1, WIN_H - max(0, int(pill_y) - 6)),
            )
        gdk_win.input_shape_combine_region(cairo.Region(rect), 0, 0)
        return False

    def hit_test(self, px, py):
        pill_x, pill_y, pill_w, pill_h, _, rects = self.compute_layout()
        if py < pill_y - 6 or py > pill_y + pill_h + 10:
            return -1
        for idx, (rx, ry, rw, rh) in enumerate(rects):
            if rx <= px <= rx + rw:
                return idx
        return -1

    def on_enter(self, widget, event):
        self.pointer_inside = True
        self.peek_until = time.monotonic() + 3.0
        self.hover_idx = self.hit_test(event.x, event.y)
        self.area.queue_draw()
        return False

    def on_motion(self, widget, event):
        self.pointer_inside = True
        if self.dock_blocked:
            self.peek_until = time.monotonic() + 3.0
        idx = self.hit_test(event.x, event.y)
        if idx != self.hover_idx:
            self.hover_idx = idx
            self.area.queue_draw()
        return False

    def on_leave(self, widget, event):
        if event.detail == Gdk.NotifyType.INFERIOR:
            return False
        self.pointer_inside = False
        self.hover_idx = -1
        self.pressed_idx = -1
        self.area.queue_draw()
        return False

    def on_press(self, widget, event):
        idx = self.hit_test(event.x, event.y)
        if idx < 0 or idx >= len(self.items):
            return False
        if event.button == 1:
            self.pressed_idx = idx
            self.area.queue_draw()
        elif event.button == 2:
            self.launch_new_window(self.items[idx])
        elif event.button == 3:
            self.show_context_menu(self.items[idx], event)
        return True

    def on_release(self, widget, event):
        if event.button != 1:
            return False
        p_idx = self.pressed_idx
        self.pressed_idx = -1
        idx = self.hit_test(event.x, event.y)
        if p_idx >= 0 and p_idx == idx and idx < len(self.items):
            self.activate_item(self.items[idx])
        self.area.queue_draw()
        return True

    def launch_new_window(self, item):
        cmd = item.get("cmd")
        if not cmd:
            return
        st = self.anim.setdefault(item["key"], {"scale": 1.0, "lift": 0.0, "hover_a": 0.0, "pill_w": 0.0, "launch_t": 0.0})
        if not item.get("is_start"):
            st["launch_t"] = time.monotonic()
            subprocess.Popen(
                ["/usr/local/lib/refraction/refraction-preloader.py", "--record", item["key"].replace("dyn:", "")],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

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
                    # Cycle to next window of this app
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
        menu.connect("deactivate", lambda m: setattr(self, "menu_open", False))
        menu.show_all()
        menu.popup_at_pointer(event)

    def on_frame(self):
        now = time.monotonic()
        want_show = (not self.dock_blocked) or self.manual_force_show or self.pointer_inside or self.menu_open or (now < self.peek_until)
        target_hide = 0.0 if want_show else 1.0

        changed = False
        if abs(self.hide_progress - target_hide) > 0.004:
            self.hide_progress += (target_hide - self.hide_progress) * 0.24
            if abs(self.hide_progress - target_hide) <= 0.004:
                self.hide_progress = target_hide
            changed = True
            self.update_input_region()

        for idx, it in enumerate(self.items):
            st = self.anim.setdefault(it["key"], {"scale": 1.0, "lift": 0.0, "hover_a": 0.0, "pill_w": 0.0, "launch_t": 0.0})
            is_hover = (idx == self.hover_idx)
            is_press = (idx == self.pressed_idx)

            # Launch bounce animation (up to 6s while cold app loads off HDD)
            bounce_lift = 0.0
            launching = st["launch_t"] > 0.0 and (now - st["launch_t"]) < 6.0
            if launching:
                phase = (now - st["launch_t"]) * 5.2
                bounce_lift = -abs(math.sin(phase)) * 6.5
                changed = True
            elif st["launch_t"] > 0.0:
                st["launch_t"] = 0.0

            t_scale = 0.84 if is_press else (1.13 if is_hover else 1.0)
            t_lift = 2.0 if is_press else ((-4.5 if is_hover else 0.0) + bounce_lift)
            t_hover = 1.0 if (is_hover or is_press) else 0.0
            t_pill = 18.0 if it["active"] else (7.0 if (it["open"] or launching) else 0.0)

            for field, target, speed in (
                ("scale", t_scale, 0.34),
                ("lift", t_lift, 0.30),
                ("hover_a", t_hover, 0.28),
                ("pill_w", t_pill, 0.26),
            ):
                if abs(st[field] - target) > 0.005:
                    st[field] += (target - st[field]) * speed
                    if abs(st[field] - target) <= 0.005:
                        st[field] = target
                    changed = True

        if changed:
            self.area.queue_draw()
        return True

    def on_draw(self, widget, cr):
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0, 0, 0, 0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        if self.hide_progress >= 0.995:
            return False

        pill_x, pill_y, pill_w, pill_h, sep_x, rects = self.compute_layout()
        vis_alpha = max(0.0, 1.0 - self.hide_progress)
        is_light = self.theme.get("mode") == "light"
        op = max(0.55, min(0.95, float(self.theme.get("opacity", 0.78))))
        rad = max(12.0, min(22.0, float(self.theme.get("radius", 18))))
        ar, ag, ab = self.accent_rgb
        now = time.monotonic()

        # Soft ambient drop shadow
        rounded_rect(cr, pill_x, pill_y + 3, pill_w, pill_h, rad)
        cr.set_source_rgba(0.0, 0.0, 0.0, 0.36 * vis_alpha)
        cr.fill()

        # Frosted glass pill surface
        rounded_rect(cr, pill_x, pill_y, pill_w, pill_h, rad)
        if is_light:
            cr.set_source_rgba(0.96, 0.94, 0.91, op * vis_alpha)
        else:
            cr.set_source_rgba(0.068, 0.092, 0.128, op * vis_alpha)
        cr.fill_preserve()

        # Whisper-soft 1px specular rim
        cr.set_line_width(1.0)
        if is_light:
            cr.set_source_rgba(0.12, 0.16, 0.20, 0.14 * vis_alpha)
        else:
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.13 * vis_alpha)
        cr.stroke()

        # Subtle hairline divider only when unpinned running apps exist
        if sep_x is not None:
            cr.set_line_width(1.0)
            cr.set_source_rgba(0.94, 0.96, 0.98, 0.16 * vis_alpha)
            cr.move_to(sep_x, pill_y + 14)
            cr.line_to(sep_x, pill_y + pill_h - 14)
            cr.stroke()

        # Draw each app slot
        for idx, it in enumerate(self.items):
            rx, ry, rw, rh = rects[idx]
            st = self.anim.get(it["key"], {"scale": 1.0, "lift": 0.0, "hover_a": 0.0, "pill_w": 0.0, "launch_t": 0.0})
            cx = rx + rw / 2.0
            cy = ry + rh / 2.0 - 2.0

            # Active / Hover glass tile behind icon
            tile_a = max(st["hover_a"] * 0.16, 0.10 if it["active"] else 0.0)
            if tile_a > 0.005:
                rounded_rect(cr, rx + 4, ry + 6, rw - 8, rh - 12, 11.0)
                if it["active"]:
                    cr.set_source_rgba(ar, ag, ab, (tile_a + 0.06) * vis_alpha)
                elif is_light:
                    cr.set_source_rgba(0.12, 0.16, 0.20, tile_a * vis_alpha)
                else:
                    cr.set_source_rgba(0.94, 0.96, 0.98, tile_a * vis_alpha)
                cr.fill()

            # Supersampled icon with spring scale & lift
            pb = self.get_pixbuf(it.get("icon", ""), it.get("app_key", it["key"]))
            if pb is not None:
                cr.save()
                cr.translate(cx, cy + st["lift"])
                cr.scale(st["scale"], st["scale"])
                iw, ih = pb.get_width(), pb.get_height()
                s = BASE_ICON / float(max(iw, ih, 1))
                cr.scale(s, s)
                Gdk.cairo_set_source_pixbuf(cr, pb, -iw / 2.0, -ih / 2.0)
                cr.get_source().set_filter(cairo.FILTER_BEST)
                icon_alpha = (0.72 if it["minimized"] else 1.0) * vis_alpha
                cr.paint_with_alpha(icon_alpha)
                cr.restore()

            # Windows 11 animated indicator pill (dot -> glowing capsule)
            pw = st["pill_w"]
            if pw > 1.2:
                launching = st["launch_t"] > 0.0 and (now - st["launch_t"]) < 6.0
                pulse = (0.55 + 0.45 * math.sin((now - st["launch_t"]) * 9.0)) if launching else 1.0
                ph = 3.0
                px = cx - pw / 2.0
                py = ry + rh - 6.5
                rounded_rect(cr, px, py, pw, ph, 1.5)
                if it["active"] or launching:
                    cr.set_source_rgba(ar, ag, ab, 0.96 * pulse * vis_alpha)
                elif is_light:
                    cr.set_source_rgba(0.20, 0.26, 0.32, 0.48 * vis_alpha)
                else:
                    cr.set_source_rgba(0.86, 0.90, 0.95, 0.52 * vis_alpha)
                cr.fill()

        # Floating frosted glass tooltip above hovered icon
        if 0 <= self.hover_idx < len(self.items) and self.hide_progress < 0.2:
            it = self.items[self.hover_idx]
            rx, ry, rw, _ = rects[self.hover_idx]
            cx = rx + rw / 2.0
            layout = PangoCairo.create_layout(cr)
            layout.set_font_description(Pango.FontDescription("Inter 9.5"))
            layout.set_text(it["tip"], -1)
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
# 4. Top Island Precision Intellihide (Manages ONLY Top Bar — Zero Dock Conflict)
# ------------------------------------------------------------------------------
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
            # Precision overlap: only hide top island if window intersects the top-center zone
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
        # Stop any legacy waybar instances cleanly
        subprocess.run(["pkill", "-x", "waybar"], stderr=subprocess.DEVNULL)
        time.sleep(0.1)
        self.top_proc = self.spawn_top()
        self.spawn_at = time.monotonic()

        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.visible = True
        self.peek_until = 0.0
        self.manual_force_show = False
        self.blocked = False

        self.top_sensor = EdgeSensor(260, self.peek_top)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.fallback_poll_loop, daemon=True).start()
        GLib.timeout_add(200, self.apply_visibility)

    def spawn_top(self):
        return subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, "top-config.jsonc"), "-s", os.path.join(CFG, "top-style.css")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

    def refresh_state_now(self):
        b = query_top_blocked(self.sw, self.sh)
        if b != self.blocked:
            self.blocked = b
            GLib.idle_add(self.apply_visibility)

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
            time.sleep(0.45)
            self.refresh_state_now()

    def set_visible(self, show):
        now = time.monotonic()
        if self.top_proc.poll() is not None:
            self.top_proc = self.spawn_top()
            self.spawn_at = now
            self.visible = True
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

# ------------------------------------------------------------------------------
# 5. Smooth Animated Start Menu (135ms Slide-Up + Fade + Tactile Feedback)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-launcher.py
#!/usr/bin/env python3
import configparser
import glob
import json
import os
import re
import shlex
import socket
import subprocess
import sys
import threading

SOCK_PATH = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-launcher.sock")
THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")

if "--toggle" in sys.argv:
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.3)
        s.connect(SOCK_PATH)
        s.sendall(b"toggle")
        s.close()
        sys.exit(0)
    except Exception:
        with open("/tmp/refraction-launcher.log", "a", encoding="utf-8") as logf:
            subprocess.Popen(
                [sys.executable, os.path.abspath(__file__), "--daemon", "--show"],
                stdout=subprocess.DEVNULL,
                stderr=logf,
                start_new_session=True,
            )
        sys.exit(0)

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell

ICON_DIR = "/usr/share/refraction/icons"

PINNED_APPS = [
    ("Brave", ["/usr/local/bin/refraction-dock-app", "brave", "/usr/local/bin/refraction-brave"], f"{ICON_DIR}/brave.png"),
    ("Microsoft Edge", ["/usr/local/bin/refraction-dock-app", "edge", "/usr/local/bin/refraction-edge"], f"{ICON_DIR}/edge.png"),
    ("Gemini", ["/usr/local/bin/refraction-dock-app", "gemini", "/usr/local/bin/refraction-gemini"], f"{ICON_DIR}/gemini.svg"),
    ("PDF Reader", ["/usr/local/bin/refraction-dock-app", "evince", "evince"], f"{ICON_DIR}/pdf.svg"),
    ("VLC Media Player", ["/usr/local/bin/refraction-dock-app", "vlc", "vlc"], f"{ICON_DIR}/video.svg"),
    ("Files", ["/usr/local/bin/refraction-dock-app", "thunar", "thunar"], f"{ICON_DIR}/files.svg"),
    ("Refraction Studio", ["/usr/local/bin/refraction-dock-app", "refraction-studio", "/usr/local/bin/refraction-studio"], f"{ICON_DIR}/studio.svg"),
    ("Wi-Fi", ["/usr/local/bin/refraction-wifi"], "network-wireless-symbolic"),
    ("Bluetooth", ["/usr/local/bin/refraction-bluetooth"], "bluetooth-active-symbolic"),
    ("Volume", ["pavucontrol"], "audio-volume-high-symbolic"),
    ("Snip Screen", ["bash", "-c", "sleep 0.25 && /usr/local/bin/refraction-screenshot area"], "applets-screenshooter"),
    ("Updates", ["/usr/local/bin/refraction-update"], "system-software-update"),
    ("Terminal", ["foot"], "utilities-terminal-symbolic"),
]

SKIP_NAMES = {
    "foot server", "foot client", "blueman", "bluetooth adapters", "bluetooth manager",
    "advanced network configuration", "bulk rename", "thunar settings",
    "file manager", "document viewer", "brave web browser", "microsoft edge",
    "vlc media player", "calamares", "install debian",
}


def scan_desktop_apps():
    found = []
    seen = {a[0].lower() for a in PINNED_APPS}
    for d in (
        os.path.expanduser("~/.local/share/applications"),
        "/usr/local/share/applications",
        "/usr/share/applications",
    ):
        for fp in sorted(glob.glob(os.path.join(d, "*.desktop"))):
            cp = configparser.ConfigParser(interpolation=None)
            try:
                cp.read(fp, encoding="utf-8")
            except Exception:
                continue
            if not cp.has_section("Desktop Entry"):
                continue
            sec = cp["Desktop Entry"]
            if sec.get("Type") != "Application":
                continue
            if sec.get("NoDisplay", "").lower() == "true" or sec.get("Hidden", "").lower() == "true":
                continue
            if sec.get("Terminal", "").lower() == "true":
                continue
            name = sec.get("Name", "").strip()
            exec_raw = sec.get("Exec", "").strip()
            icon = sec.get("Icon", "application-x-executable").strip()
            if not name or not exec_raw:
                continue
            low = name.lower()
            if low in seen or low in SKIP_NAMES:
                continue
            cleaned = re.sub(r"%[fFuUdDnNickvm]", "", exec_raw).strip()
            try:
                cmd = shlex.split(cleaned)
            except Exception:
                continue
            if not cmd:
                continue
            seen.add(low)
            found.append((name, cmd, icon))
    found.sort(key=lambda x: x[0].lower())
    return found


def apply_launcher_css():
    screen = Gdk.Screen.get_default()
    if screen is None:
        return
    t = {"mode": "dark", "accent": "#73a9c6", "radius": 18}
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                t.update(json.load(f))
        except Exception:
            pass
    acc = t.get("accent", "#73a9c6")
    rad = int(t.get("radius", 18))
    if t.get("mode") == "light":
        bg = "rgba(247, 243, 236, 0.96)"
        bd = "rgba(28, 36, 44, 0.14)"
        fg = "#1e293b"
        sub = "rgba(30, 41, 59, 0.62)"
        tile_hover = "rgba(115, 169, 198, 0.22)"
        tile_active = "rgba(115, 169, 198, 0.34)"
        input_bg = "rgba(30, 41, 59, 0.06)"
    else:
        bg = "rgba(17, 23, 32, 0.96)"
        bd = "rgba(240, 244, 248, 0.12)"
        fg = "#e2e8f0"
        sub = "rgba(220, 227, 238, 0.56)"
        tile_hover = "rgba(115, 169, 198, 0.18)"
        tile_active = "rgba(115, 169, 198, 0.32)"
        input_bg = "rgba(240, 244, 248, 0.07)"

    provider = Gtk.CssProvider()
    css = f"""
    window.refraction-launcher-win {{ background-color: rgba(8, 12, 18, 0.24); }}
    .launcher-card {{
        background-color: {bg};
        border: 1px solid {bd};
        border-radius: {rad}px;
        padding: 18px;
        box-shadow: 0 24px 58px rgba(0, 0, 0, 0.62);
    }}
    .launcher-search {{
        background-color: {input_bg};
        color: {fg};
        border: 1px solid {bd};
        border-radius: 11px;
        padding: 8px 12px;
        font-family: "Inter", sans-serif;
        font-size: 13px;
        transition: border-color 140ms ease, background-color 140ms ease;
    }}
    .launcher-search:focus {{ border-color: {acc}; }}
    .mode-btn {{
        background: {input_bg};
        color: {fg};
        border: 1px solid {bd};
        border-radius: 10px;
        padding: 6px 12px;
        font-family: "Inter", sans-serif;
        font-size: 12px;
        box-shadow: none;
        transition: all 120ms ease;
    }}
    .mode-btn:hover {{ background: {tile_hover}; border-color: {acc}; }}
    .mode-btn:active {{ background: {tile_active}; padding-top: 7px; padding-bottom: 5px; }}
    .app-tile {{
        background: transparent;
        border: 1px solid transparent;
        border-radius: 12px;
        padding: 10px 6px;
        box-shadow: none;
        color: {fg};
        transition: all 110ms ease;
    }}
    .app-tile:hover, .app-tile:focus {{
        background: {tile_hover};
        border-color: rgba(115, 169, 198, 0.36);
    }}
    .app-tile:active {{
        background: {tile_active};
        border-color: {acc};
        padding-top: 12px;
        padding-bottom: 8px;
    }}
    .app-name {{ font-family: "Inter", sans-serif; font-size: 11.5px; color: {fg}; }}
    .launcher-sep {{ background: {bd}; min-height: 1px; }}
    .launcher-user {{ font-family: "Inter", sans-serif; font-size: 12px; color: {sub}; }}
    .power-btn {{
        background: {input_bg};
        color: {fg};
        border: 1px solid {bd};
        border-radius: 9px;
        padding: 6px 11px;
        font-family: "Inter", sans-serif;
        font-size: 12px;
        box-shadow: none;
        transition: all 110ms ease;
    }}
    .power-btn:hover {{ background: {tile_hover}; border-color: {acc}; }}
    .power-btn:active {{ background: {tile_active}; padding-top: 7px; padding-bottom: 5px; }}
    .power-danger:hover {{ background: rgba(220, 38, 38, 0.28); border-color: rgba(239, 68, 68, 0.60); color: #ffffff; }}
    .power-danger:active {{ background: rgba(220, 38, 38, 0.45); }}
    """
    provider.load_from_data(css.encode("utf-8"))
    Gtk.StyleContext.add_provider_for_screen(
        screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )


class LauncherWindow(Gtk.Window):
    def __init__(self, pixbuf_cache, extra_apps, on_close_cb):
        super().__init__()
        self.pixbuf_cache = pixbuf_cache
        self.extra_apps = extra_apps
        self.show_all_mode = False
        self.on_close_cb = on_close_cb
        self.anim_p = 0.0
        self.closing = False

        self.set_title("refraction-launcher")
        self.get_style_context().add_class("refraction-launcher-win")
        self.set_app_paintable(True)
        self.set_decorated(False)
        self.set_opacity(0.0)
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
        GtkLayerShell.set_namespace(self, "refraction-launcher")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        self.outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.outer.set_halign(Gtk.Align.CENTER)
        self.outer.set_valign(Gtk.Align.END)
        self.outer.set_margin_bottom(54)
        self.add(self.outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.card.set_size_request(520, 430)
        self.card.get_style_context().add_class("launcher-card")
        self.outer.pack_start(self.card, False, False, 0)

        top_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.search = Gtk.SearchEntry()
        self.search.set_placeholder_text("Search installed apps...")
        self.search.get_style_context().add_class("launcher-search")
        self.search.connect("search-changed", self.on_filter)
        self.search.connect("activate", self.on_launch_first)
        top_row.pack_start(self.search, True, True, 0)

        self.mode_btn = Gtk.Button(label="All Apps")
        self.mode_btn.get_style_context().add_class("mode-btn")
        self.mode_btn.connect("clicked", self.on_toggle_mode)
        top_row.pack_end(self.mode_btn, False, False, 0)
        self.card.pack_start(top_row, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_vexpand(True)
        self.card.pack_start(scroll, True, True, 0)

        self.flow = Gtk.FlowBox()
        self.flow.set_valign(Gtk.Align.START)
        self.flow.set_max_children_per_line(4)
        self.flow.set_min_children_per_line(4)
        self.flow.set_selection_mode(Gtk.SelectionMode.NONE)
        self.flow.set_row_spacing(8)
        self.flow.set_column_spacing(8)
        scroll.add(self.flow)

        self.visible_apps = []
        self.populate("")

        sep = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        sep.get_style_context().add_class("launcher-sep")
        self.card.pack_start(sep, False, False, 0)

        power_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        user_lbl = Gtk.Label(label="Refraction OS")
        user_lbl.get_style_context().add_class("launcher-user")
        power_row.pack_start(user_lbl, False, False, 4)

        for label, cmd, danger in (
            ("Shut Down", ["/usr/local/bin/refraction-shutdown-ui", "poweroff"], True),
            ("Restart", ["/usr/local/bin/refraction-shutdown-ui", "reboot"], False),
            ("Sleep", ["systemctl", "suspend"], False),
            ("Lock", ["/usr/local/bin/refraction-lock"], False),
        ):
            btn = Gtk.Button(label=label)
            btn.get_style_context().add_class("power-btn")
            if danger:
                btn.get_style_context().add_class("power-danger")
            btn.connect("clicked", self.on_run_cmd, cmd)
            power_row.pack_end(btn, False, False, 0)
        self.card.pack_end(power_row, False, False, 0)

        self.connect("button-press-event", self.on_window_click)
        self.connect("key-press-event", self.on_key)
        GLib.timeout_add(16, self.animate_in)

    def animate_in(self):
        if self.closing:
            return False
        self.anim_p = min(1.0, self.anim_p + 0.14)
        eased = 1.0 - (1.0 - self.anim_p) ** 3
        self.set_opacity(eased)
        self.outer.set_margin_bottom(int(54 + 24 * eased))
        return self.anim_p < 1.0

    def start_close(self):
        if self.closing:
            return
        self.closing = True
        GLib.timeout_add(16, self.animate_out)

    def animate_out(self):
        self.anim_p = max(0.0, self.anim_p - 0.22)
        self.set_opacity(self.anim_p)
        self.outer.set_margin_bottom(int(58 + 20 * self.anim_p))
        if self.anim_p <= 0.0:
            self.on_close_cb()
            return False
        return True

    def make_icon(self, icon_ref):
        pb = self.pixbuf_cache.get(icon_ref)
        if pb is not None:
            return Gtk.Image.new_from_pixbuf(pb)
        if os.path.isabs(icon_ref) and os.path.exists(icon_ref):
            try:
                pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(icon_ref, 36, 36, True)
                self.pixbuf_cache[icon_ref] = pb
                return Gtk.Image.new_from_pixbuf(pb)
            except Exception:
                pass
        return Gtk.Image.new_from_icon_name(icon_ref, Gtk.IconSize.DND)

    def on_toggle_mode(self, btn):
        self.show_all_mode = not self.show_all_mode
        self.mode_btn.set_label("Pinned" if self.show_all_mode else "All Apps")
        self.populate(self.search.get_text())

    def populate(self, query):
        for child in self.flow.get_children():
            self.flow.remove(child)
        q = query.strip().lower()
        pool = (PINNED_APPS + self.extra_apps) if (q or self.show_all_mode) else PINNED_APPS
        self.visible_apps = [a for a in pool if not q or q in a[0].lower()]
        for name, cmd, icon in self.visible_apps:
            btn = Gtk.Button()
            btn.get_style_context().add_class("app-tile")
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
            box.pack_start(self.make_icon(icon), False, False, 0)
            lbl = Gtk.Label(label=name)
            lbl.set_max_width_chars(12)
            lbl.set_ellipsize(3)
            lbl.get_style_context().add_class("app-name")
            box.pack_start(lbl, False, False, 0)
            btn.add(box)
            btn.connect("clicked", self.on_run_cmd, cmd)
            self.flow.add(btn)
        self.flow.show_all()

    def on_filter(self, entry):
        self.populate(entry.get_text())

    def on_launch_first(self, entry):
        if self.visible_apps:
            self.on_run_cmd(None, self.visible_apps[0][1])

    def on_run_cmd(self, btn, cmd):
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        self.start_close()

    def on_window_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            alloc = self.card.get_allocation()
            inside = (cx <= event.x <= cx + alloc.width) and (cy <= event.y <= cy + alloc.height)
            if not inside:
                self.start_close()
                return True
        return False

    def on_key(self, widget, event):
        if event.keyval == Gdk.KEY_Escape:
            self.start_close()
            return True
        return False


class LauncherDaemon:
    def __init__(self, show_immediately=False):
        apply_launcher_css()
        self.pixbuf_cache = {}
        for _, _, icon_ref in PINNED_APPS:
            if os.path.exists(icon_ref):
                try:
                    self.pixbuf_cache[icon_ref] = GdkPixbuf.Pixbuf.new_from_file_at_scale(icon_ref, 36, 36, True)
                except Exception:
                    pass
        self.extra_apps = []
        threading.Thread(target=self.refresh_apps, daemon=True).start()
        self.win = None
        self.start_socket_server()
        if show_immediately:
            GLib.idle_add(self.open_window)

    def refresh_apps(self):
        self.extra_apps = scan_desktop_apps()

    def start_socket_server(self):
        try:
            if os.path.exists(SOCK_PATH):
                os.unlink(SOCK_PATH)
        except Exception:
            pass
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(SOCK_PATH)
        srv.listen(5)

        def serve():
            while True:
                try:
                    conn, _ = srv.accept()
                    try:
                        conn.recv(32)
                    finally:
                        conn.close()
                    GLib.idle_add(self.toggle)
                except Exception:
                    pass

        threading.Thread(target=serve, daemon=True).start()

    def on_win_destroyed(self, widget):
        if self.win is widget:
            self.win = None

    def close_window(self):
        if self.win is not None:
            w = self.win
            self.win = None
            w.destroy()

    def open_window(self):
        if self.win is None:
            apply_launcher_css()
            threading.Thread(target=self.refresh_apps, daemon=True).start()
            self.win = LauncherWindow(self.pixbuf_cache, self.extra_apps, self.close_window)
            self.win.connect("destroy", self.on_win_destroyed)
            self.win.show_all()
            self.win.search.grab_focus()
        return False

    def toggle(self):
        if self.win is not None:
            self.win.start_close()
        else:
            self.open_window()
        return False


if __name__ == "__main__":
    show_now = "--show" in sys.argv
    daemon = LauncherDaemon(show_immediately=show_now)
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-launcher.py
pkill -f "refraction-launcher.py" 2>/dev/null || true
rm -f /run/user/*/refraction-launcher.sock /tmp/refraction-launcher.sock

# ------------------------------------------------------------------------------
# 6. OS-Wide Tactile CSS Feedback (Top Island, Control Center & Native GTK Apps)
# ------------------------------------------------------------------------------
for top_css in "$SKEL_CFG/waybar/top-style.css" "$USER_CFG/waybar/top-style.css"; do
  if [ -f "$top_css" ] && ! grep -q "refraction-tactile-v11" "$top_css"; then
cat << 'EOF' >> "$top_css"

/* refraction-tactile-v11 */
#network, #pulseaudio, #battery, #clock, #custom-control-center, #mpris {
  border-radius: 10px;
  transition: background-color 120ms ease, color 120ms ease;
}
#network:hover, #pulseaudio:hover, #custom-control-center:hover, #mpris:hover {
  background-color: rgba(115, 169, 198, 0.22);
  color: #ffffff;
}
#network:active, #pulseaudio:active, #custom-control-center:active, #mpris:active {
  background-color: rgba(115, 169, 198, 0.36);
}
EOF
  fi
done

for snc_css in "$SKEL_CFG/swaync/style.css" "$USER_CFG/swaync/style.css"; do
  if [ -f "$snc_css" ] && ! grep -q "refraction-tactile-v11" "$snc_css"; then
cat << 'EOF' >> "$snc_css"

/* refraction-tactile-v11 */
button {
  transition: background-color 120ms ease, border-color 120ms ease;
}
button:hover {
  background-color: rgba(115, 169, 198, 0.22);
  border-color: rgba(115, 169, 198, 0.44);
}
button:active {
  background-color: rgba(115, 169, 198, 0.36);
}
EOF
  fi
done

# Add tactile button press transitions to Wi-Fi, Bluetooth, Updates & Studio
python3 - << 'PYEOF'
import os

for path in (
    "/usr/local/lib/refraction/refraction-wifi.py",
    "/usr/local/lib/refraction/refraction-bluetooth.py",
    "/usr/local/lib/refraction/refraction-update.py",
    "/usr/local/lib/refraction/refraction-studio.py",
):
    if not os.path.exists(path):
        continue
    with open(path, "r", encoding="utf-8") as f:
        src = f.read()
    if "refraction-tactile-v11" in src:
        continue
    tactile = """
        /* refraction-tactile-v11 */
        button { transition: background-color 110ms ease, border-color 110ms ease, color 110ms ease; }
        button:active { opacity: 0.84; }
    """
    if '        """' in src:
        src = src.replace('        """', tactile + '\n        """', 1)
        with open(path, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 7. Snappier Wayfire Config (175ms Animations, Alt+Drag Dialog Rescue, Win+D)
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

    # Crisp 175ms Windows 11 animation timing
    txt = upsert_section(txt, "animate", {
        "open_animation": "zoom",
        "close_animation": "fade",
        "duration": "175",
        "startup_duration": "220",
    })

    # Cascade placement prevents tall popups/dialogs from clipping awkwardly
    txt = upsert_section(txt, "place", {
        "mode": "cascade",
    })

    # Alt+Left-Drag moves ANY window/dialog from anywhere; Alt+Right-Drag resizes it
    txt = upsert_section(txt, "move", {
        "activate": "<alt> BTN_LEFT",
        "enable_snap": "true",
        "enable_snap_off": "true",
        "snap_threshold": "12",
        "quarter_snap_threshold": "48",
    })
    txt = upsert_section(txt, "resize", {
        "activate": "<alt> BTN_RIGHT",
    })

    # Win+D Show Desktop + Win+H Minimize + Alt+F10 Maximize
    txt = upsert_section(txt, "wm-actions", {
        "toggle_maximize": "<alt> KEY_F10",
        "minimize": "<super> KEY_H",
        "toggle_showdesktop": "<super> KEY_D",
    })

    # Win+B toggles both top island and new native dock
    txt = txt.replace(
        "command_bars = pkill -SIGUSR1 -f refraction-autohide.py",
        "command_bars = bash -c 'pkill -SIGUSR1 -f refraction-autohide.py; pkill -SIGUSR1 -f refraction-dock.py'"
    )

    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

# ------------------------------------------------------------------------------
# 8. Wire Native Dock Into Session Startup & Refraction Studio Live Apply
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
# 1. Open fullscreen Sign-In screen immediately on Frame 0
/usr/local/lib/refraction/refraction-signin.py &
sleep 0.25

# 2. Silently preload the entire desktop behind the Sign-In screen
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
/usr/local/lib/refraction/refraction-dock.py >/dev/null 2>&1 &
/usr/local/bin/refraction-start-swaync >/dev/null 2>&1 &
/usr/local/lib/refraction/clock-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/focus-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/refraction-launcher.py --daemon >/dev/null 2>&1 &
thunar --daemon >/dev/null 2>&1 &
ionice -c 3 nice -n 19 /usr/local/lib/refraction/refraction-preloader.py >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

# Make Refraction Studio live-theme reload signal our new native 60 FPS dock too
python3 - << 'PYEOF'
import os
p = "/usr/local/bin/refraction-apply-theme"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "refraction-dock.py" not in src:
        target = '    subprocess.Popen(\n        ["/usr/local/lib/refraction/refraction-autohide.py"],'
        inject = (
            '    subprocess.run(["pkill", "-SIGHUP", "-f", "refraction-dock.py"], stderr=subprocess.DEVNULL)\n'
            '    subprocess.Popen(\n        ["/usr/local/lib/refraction/refraction-autohide.py"],'
        )
        if target in src:
            src = src.replace(target, inject, 1)
            with open(p, "w", encoding="utf-8") as f:
                f.write(src)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Verify syntax of every Python module before finishing
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-wifi.py \
  /usr/local/lib/refraction/refraction-bluetooth.py \
  /usr/local/lib/refraction/refraction-update.py \
  /usr/local/lib/refraction/refraction-studio.py

echo "=== [Refraction OS v1.1.0] Complete — click Restart Now to activate the new 60 FPS Taskbar & Edge fix! ==="
