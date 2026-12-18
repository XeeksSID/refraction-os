#!/bin/bash
set -euo pipefail

USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"

echo "=== [Refraction OS v1.0.2] Fixing Start Menu Daemon & GTK/Autohide Lag ==="

# ------------------------------------------------------------------------------
# 1. Fixed Instant Start Menu (Unix Socket Daemon — Replaces Broken Signal Handler)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-launcher.py
#!/usr/bin/env python3
import os
import socket
import subprocess
import sys
import threading

SOCK_PATH = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-launcher.sock")

# Fast toggle path BEFORE importing GTK (~10ms)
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

APPS = [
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

if os.path.exists("/run/live/medium"):
    APPS.insert(0, ("Install OS", ["/usr/local/bin/refraction-install"], "system-software-install"))


def apply_launcher_css():
    screen = Gdk.Screen.get_default()
    if screen is None:
        return
    provider = Gtk.CssProvider()
    css = """
    window.refraction-launcher-win { background-color: rgba(8, 12, 18, 0.28); }
    .launcher-card {
        background-color: rgba(17, 23, 32, 0.96);
        border: 1px solid rgba(240, 244, 248, 0.12);
        border-radius: 18px;
        padding: 18px;
        box-shadow: 0 22px 54px rgba(0, 0, 0, 0.65);
    }
    .launcher-search {
        background-color: rgba(240, 244, 248, 0.07);
        color: #e2e8f0;
        border: 1px solid rgba(240, 244, 248, 0.10);
        border-radius: 11px;
        padding: 8px 12px;
        font-family: "Inter", sans-serif;
        font-size: 13px;
    }
    .launcher-search:focus { border-color: #73a9c6; }
    .app-tile {
        background: transparent;
        border: 1px solid transparent;
        border-radius: 12px;
        padding: 10px 6px;
        box-shadow: none;
        color: #e2e8f0;
    }
    .app-tile:hover, .app-tile:focus {
        background: rgba(115, 169, 198, 0.18);
        border-color: rgba(115, 169, 198, 0.35);
    }
    .app-name { font-family: "Inter", sans-serif; font-size: 11.5px; color: #e2e8f0; }
    .launcher-sep { background: rgba(240, 244, 248, 0.08); min-height: 1px; }
    .launcher-user { font-family: "Inter", sans-serif; font-size: 12px; color: rgba(220, 227, 238, 0.55); }
    .power-btn {
        background: rgba(240, 244, 248, 0.07);
        color: #e2e8f0;
        border: 1px solid rgba(240, 244, 248, 0.08);
        border-radius: 9px;
        padding: 6px 11px;
        font-family: "Inter", sans-serif;
        font-size: 12px;
        box-shadow: none;
    }
    .power-btn:hover { background: rgba(115, 169, 198, 0.24); border-color: rgba(115, 169, 198, 0.45); }
    .power-danger:hover { background: rgba(220, 38, 38, 0.28); border-color: rgba(239, 68, 68, 0.55); }
    """
    provider.load_from_data(css.encode("utf-8"))
    Gtk.StyleContext.add_provider_for_screen(
        screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )


class LauncherWindow(Gtk.Window):
    def __init__(self, pixbuf_cache, on_close_cb):
        super().__init__()
        self.pixbuf_cache = pixbuf_cache
        self.on_close_cb = on_close_cb

        self.set_title("refraction-launcher")
        self.get_style_context().add_class("refraction-launcher-win")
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
        GtkLayerShell.set_namespace(self, "refraction-launcher")
        try:
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.EXCLUSIVE)
        except Exception:
            GtkLayerShell.set_keyboard_interactivity(self, True)

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        outer.set_halign(Gtk.Align.CENTER)
        outer.set_valign(Gtk.Align.END)
        outer.set_margin_bottom(76)
        self.add(outer)

        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        self.card.set_size_request(500, 415)
        self.card.get_style_context().add_class("launcher-card")
        outer.pack_start(self.card, False, False, 0)

        self.search = Gtk.SearchEntry()
        self.search.set_placeholder_text("Search apps...")
        self.search.get_style_context().add_class("launcher-search")
        self.search.connect("search-changed", self.on_filter)
        self.search.connect("activate", self.on_launch_first)
        self.card.pack_start(self.search, False, False, 0)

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

    def make_icon(self, icon_ref):
        pb = self.pixbuf_cache.get(icon_ref)
        if pb is not None:
            return Gtk.Image.new_from_pixbuf(pb)
        return Gtk.Image.new_from_icon_name(icon_ref, Gtk.IconSize.DND)

    def populate(self, query):
        for child in self.flow.get_children():
            self.flow.remove(child)
        q = query.strip().lower()
        self.visible_apps = [a for a in APPS if not q or q in a[0].lower()]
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
        self.on_close_cb()

    def on_window_click(self, widget, event):
        coords = self.card.translate_coordinates(self, 0, 0)
        if coords is not None:
            cx, cy = coords
            alloc = self.card.get_allocation()
            inside = (cx <= event.x <= cx + alloc.width) and (cy <= event.y <= cy + alloc.height)
            if not inside:
                self.on_close_cb()
                return True
        return False

    def on_key(self, widget, event):
        if event.keyval == Gdk.KEY_Escape:
            self.on_close_cb()
            return True
        return False


class LauncherDaemon:
    def __init__(self, show_immediately=False):
        apply_launcher_css()
        self.pixbuf_cache = {}
        for _, _, icon_ref in APPS:
            if os.path.exists(icon_ref):
                try:
                    self.pixbuf_cache[icon_ref] = GdkPixbuf.Pixbuf.new_from_file_at_scale(icon_ref, 36, 36, True)
                except Exception:
                    pass
        self.win = None
        self.start_socket_server()
        if show_immediately:
            GLib.idle_add(self.open_window)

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
            self.win = LauncherWindow(self.pixbuf_cache, self.close_window)
            self.win.connect("destroy", self.on_win_destroyed)
            self.win.show_all()
            self.win.search.grab_focus()
        return False

    def toggle(self):
        if self.win is not None:
            self.close_window()
        else:
            self.open_window()
        return False


if __name__ == "__main__":
    show_now = "--show" in sys.argv
    daemon = LauncherDaemon(show_immediately=show_now)
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-launcher.py

cat << 'EOF' > /usr/local/bin/refraction-launcher
#!/bin/bash
exec python3 /usr/local/lib/refraction/refraction-launcher.py --toggle
EOF
chmod +x /usr/local/bin/refraction-launcher

# Clear any crashed/old launcher processes and stale sockets
pkill -f "refraction-launcher.py" 2>/dev/null || true
rm -f /run/user/*/refraction-launcher.sock /tmp/refraction-launcher.sock

# ------------------------------------------------------------------------------
# 2. Eliminate Phase 5 GTK / D-Bus Delay & Fix Autohide Threading
# ------------------------------------------------------------------------------
grep -q '^NO_AT_BRIDGE=1' /etc/environment 2>/dev/null || echo 'NO_AT_BRIDGE=1' >> /etc/environment
grep -q 'NO_AT_BRIDGE=1' /etc/skel/.bash_profile 2>/dev/null || \
  sed -i '/^  export XDG_SESSION_TYPE=wayland$/a \  export NO_AT_BRIDGE=1' /etc/skel/.bash_profile
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"

cat << 'EOF' > /usr/local/bin/refraction-init-session
#!/bin/bash
dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP >/dev/null 2>&1 || true
sleep 0.4
gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close' >/dev/null 2>&1 || true
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' >/dev/null 2>&1 || true
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark' >/dev/null 2>&1 || true
EOF
chmod +x /usr/local/bin/refraction-init-session

mkdir -p /usr/share/xdg-desktop-portal
cat << 'EOF' > /usr/share/xdg-desktop-portal/wayfire-portals.conf
[preferred]
default=gtk;wlr
org.freedesktop.impl.portal.Screencast=wlr
org.freedesktop.impl.portal.Screenshot=wlr
EOF

gtk-update-icon-cache -f -t /usr/share/icons/Papirus-Dark 2>/dev/null || true
gtk-update-icon-cache -f -t /usr/share/icons/hicolor 2>/dev/null || true

cat << 'EOF' > /usr/local/lib/refraction/refraction-autohide.py
#!/usr/bin/env python3
import glob
import json
import os
import signal
import socket
import struct
import subprocess
import threading
import time
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GLib, GtkLayerShell

CFG = os.path.expanduser("~/.config/waybar")


def find_wayfire_socket():
    sock = os.environ.get("WAYFIRE_SOCKET", "")
    if sock and os.path.exists(sock):
        return sock
    uid = os.getuid()
    for pat in (f"/run/user/{uid}/wayfire-wayland-*.socket", "/tmp/wayfire-wayland-*.socket"):
        matches = sorted(glob.glob(pat))
        if matches:
            return matches[-1]
    return ""


def query_wayfire_maximized(sw, sh):
    sock_path = find_wayfire_socket()
    if not sock_path:
        return False
    s = None
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.25)
        s.connect(sock_path)
        payload = json.dumps({"method": "window-rules/list-views"}).encode("utf-8")
        s.sendall(struct.pack("<I", len(payload)) + payload)
        hdr = s.recv(4)
        if len(hdr) < 4:
            return False
        length = struct.unpack("<I", hdr)[0]
        chunks, got = [], 0
        while got < length:
            c = s.recv(min(65536, length - got))
            if not c:
                break
            chunks.append(c)
            got += len(c)
        views = json.loads(b"".join(chunks).decode("utf-8"))
        if not isinstance(views, list):
            return False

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
            if vg.get("width", 0) >= int(sw * 0.90) and vg.get("height", 0) >= int(sh * 0.85):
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
    def __init__(self, edge, width_px, callback):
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
        GtkLayerShell.set_anchor(self, edge, True)
        GtkLayerShell.set_namespace(self, "refraction-edge")

        provider = Gtk.CssProvider()
        provider.load_from_data(b"window { background-color: rgba(0, 0, 0, 0.01); }")
        self.get_style_context().add_provider(provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        self.connect("enter-notify-event", lambda w, e: (callback(), False)[1])
        self.show_all()


class BarController:
    def __init__(self):
        subprocess.run(["pkill", "-x", "waybar"], stderr=subprocess.DEVNULL)
        time.sleep(0.1)
        self.top_proc = subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, "top-config.jsonc"), "-s", os.path.join(CFG, "top-style.css")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
        self.dock_proc = subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, "dock-config.jsonc"), "-s", os.path.join(CFG, "dock-style.css")],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.top_visible = True
        self.dock_visible = True
        self.top_peek_until = 0.0
        self.dock_peek_until = 0.0
        self.manual_force_show = False
        self.is_max = False

        self.top_sensor = EdgeSensor(GtkLayerShell.Edge.TOP, 320, self.peek_top)
        self.bot_sensor = EdgeSensor(GtkLayerShell.Edge.BOTTOM, 520, self.peek_dock)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        threading.Thread(target=self.ipc_loop, daemon=True).start()
        GLib.timeout_add(350, self.apply_visibility)

    def ipc_loop(self):
        while True:
            self.is_max = query_wayfire_maximized(self.sw, self.sh)
            time.sleep(0.5)

    def set_bar(self, which, show):
        proc = self.top_proc if which == "top" else self.dock_proc
        cur = self.top_visible if which == "top" else self.dock_visible
        if proc.poll() is not None or cur == show:
            return
        try:
            os.kill(proc.pid, signal.SIGUSR1)
            if which == "top":
                self.top_visible = show
            else:
                self.dock_visible = show
        except Exception:
            pass

    def peek_top(self):
        self.top_peek_until = time.monotonic() + 2.5
        self.set_bar("top", True)

    def peek_dock(self):
        self.dock_peek_until = time.monotonic() + 3.0
        self.set_bar("dock", True)

    def on_manual_toggle(self):
        self.manual_force_show = not self.manual_force_show
        if self.manual_force_show:
            self.set_bar("top", True)
            self.set_bar("dock", True)
        return False

    def apply_visibility(self):
        now = time.monotonic()
        if not self.is_max or self.manual_force_show:
            self.set_bar("top", True)
            self.set_bar("dock", True)
        else:
            self.set_bar("top", now < self.top_peek_until)
            self.set_bar("dock", now < self.dock_peek_until)
        return True


if __name__ == "__main__":
    ctl = BarController()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-autohide.py

python3 -m py_compile \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-autohide.py

echo "=== [Refraction OS v1.0.2] Start Menu fixed — test Start now or click Restart Now! ==="
