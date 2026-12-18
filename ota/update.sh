#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v1.0.1] Applying Boot, Dock, Instant Start & Shutdown Fixes ==="

# ------------------------------------------------------------------------------
# 1. Hide GRUB Menu, Silence Boot/Shutdown Code & Keep Lenovo Logo (Plymouth bgrt)
# ------------------------------------------------------------------------------
mkdir -p /etc/default/grub.d
cat << 'EOF' > /etc/default/grub.d/99-refraction-boot.cfg
GRUB_DEFAULT=0
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_DISABLE_OS_PROBER=true
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=0 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
EOF

# Suppress "Loading Linux..." and "Loading initial ramdisk..." GRUB lines
if [ -f /etc/grub.d/10_linux ]; then
  sed -i 's/quiet_boot="0"/quiet_boot="1"/g' /etc/grub.d/10_linux || true
fi

# Silence systemd shutdown broadcast & console spam
if [ -f /etc/systemd/logind.conf ]; then
  sed -i 's/^#*WallMessages=.*/WallMessages=no/' /etc/systemd/logind.conf
  grep -q '^WallMessages=no' /etc/systemd/logind.conf || echo 'WallMessages=no' >> /etc/systemd/logind.conf
fi
if [ -f /etc/systemd/system.conf ]; then
  sed -i 's/^#*LogLevel=.*/LogLevel=err/' /etc/systemd/system.conf
  grep -q '^LogLevel=err' /etc/systemd/system.conf || echo 'LogLevel=err' >> /etc/systemd/system.conf
fi

# Switch Plymouth from old progress-bar theme to Lenovo BGRT logo + clean spinner
if [ ! -d /usr/share/plymouth/themes/bgrt ]; then
  apt-get update
  apt-get install -y plymouth-themes
fi

# Remove Debian watermark underneath the Lenovo logo so boot/shutdown stays clean
if [ -f /usr/share/plymouth/themes/spinner/watermark.png ]; then
  python3 - << 'PYEOF'
from PIL import Image
Image.new("RGBA", (1, 1), (0, 0, 0, 0)).save("/usr/share/plymouth/themes/spinner/watermark.png")
PYEOF
fi

echo "==> Updating GRUB and initramfs (takes ~20 seconds)..."
update-grub
plymouth-set-default-theme -R bgrt

# ------------------------------------------------------------------------------
# 2. Silent Auto-Login Straight Into Wayfire (Eliminates CUI login: Prompt)
# ------------------------------------------------------------------------------
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat << EOF > /etc/systemd/system/getty@tty1.service.d/override.conf
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $USER_NAME --noclear --skip-login --nonewline --noissue %I \$TERM
Type=idle
EOF

touch "$USER_HOME/.hushlogin"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.hushlogin"

cat << 'EOF' > /etc/skel/.bash_profile
[ -f ~/.profile ] && . ~/.profile
[ -f ~/.bashrc ] && . ~/.bashrc
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ]; then
  export XDG_CURRENT_DESKTOP=wayfire
  export XDG_SESSION_TYPE=wayland
  export GDK_BACKEND=wayland
  export MOZ_ENABLE_WAYLAND=1
  export XCURSOR_SIZE=24
  clear
  exec wayfire >/dev/null 2>&1
fi
EOF
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"
systemctl daemon-reload

# ------------------------------------------------------------------------------
# 3. Windows 11-Style Dark Shutdown / Restart Screen
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-shutdown-ui.py
#!/usr/bin/env python3
import math
import subprocess
import sys
import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
gi.require_version("Pango", "1.0")
gi.require_version("PangoCairo", "1.0")
from gi.repository import Gtk, GLib, GtkLayerShell, Pango, PangoCairo


class ShutdownScreen(Gtk.Window):
    def __init__(self, mode):
        super().__init__()
        self.mode = mode
        self.label_text = "Restarting" if mode == "reboot" else "Shutting down"
        self.angle = 0.0
        self.alpha = 0.0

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
        GLib.timeout_add(550, self.trigger_power)

    def on_tick(self):
        self.angle = (self.angle + 0.11) % (2 * math.pi)
        if self.alpha < 1.0:
            self.alpha = min(1.0, self.alpha + 0.09)
        self.queue_draw()
        return True

    def trigger_power(self):
        cmd = ["systemctl", "reboot", "-i"] if self.mode == "reboot" else ["systemctl", "poweroff", "-i"]
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        return False

    def on_draw(self, widget, cr):
        w = widget.get_allocated_width()
        h = widget.get_allocated_height()

        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0.04, 0.05, 0.07, self.alpha)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        cx, cy = w / 2.0, h / 2.0 - 18.0
        radius = 18.0

        # Subtle spinner track
        cr.set_line_width(3.0)
        cr.set_source_rgba(1, 1, 1, 0.14 * self.alpha)
        cr.arc(cx, cy, radius, 0, 2 * math.pi)
        cr.stroke()

        # Smooth rotating Win11-style arc
        cr.set_line_cap(cairo.LINE_CAP_ROUND)
        cr.set_source_rgba(0.92, 0.95, 0.98, 0.95 * self.alpha)
        cr.arc(cx, cy, radius, self.angle, self.angle + 1.55)
        cr.stroke()

        # Centered status text
        layout = PangoCairo.create_layout(cr)
        layout.set_font_description(Pango.FontDescription("Inter 15"))
        layout.set_text(self.label_text, -1)
        tw, th = layout.get_pixel_size()
        cr.move_to(cx - tw / 2.0, cy + 36.0)
        cr.set_source_rgba(0.92, 0.95, 0.98, 0.92 * self.alpha)
        PangoCairo.show_layout(cr, layout)
        return False


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "poweroff"
    win = ShutdownScreen(mode)
    win.show_all()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-shutdown-ui.py

cat << 'EOF' > /usr/local/bin/refraction-shutdown-ui
#!/bin/bash
exec /usr/local/lib/refraction/refraction-shutdown-ui.py "${1:-poweroff}"
EOF
chmod +x /usr/local/bin/refraction-shutdown-ui

# Wire Power Overlay to the new Windows 11-style shutdown/restart screen
sed -i 's|\["systemctl", "poweroff", "-i"\]|["/usr/local/bin/refraction-shutdown-ui", "poweroff"]|g' /usr/local/lib/refraction/refraction-power.py
sed -i 's|\["systemctl", "reboot", "-i"\]|["/usr/local/bin/refraction-shutdown-ui", "reboot"]|g' /usr/local/lib/refraction/refraction-power.py

# ------------------------------------------------------------------------------
# 4. Instant-Open Start Menu Daemon (Preloads Icons in RAM — Zero HDD Lag)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-launcher.py
#!/usr/bin/env python3
import os
import signal
import subprocess
import sys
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
        Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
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
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, signal.SIGUSR1, self.on_toggle_signal)
        if show_immediately:
            GLib.idle_add(self.open_window)

    def close_window(self):
        if self.win is not None:
            self.win.destroy()
            self.win = None

    def open_window(self):
        if self.win is None:
            self.win = LauncherWindow(self.pixbuf_cache, self.close_window)
            self.win.show_all()
            self.win.search.grab_focus()
        return False

    def on_toggle_signal(self):
        if self.win is not None:
            self.close_window()
        else:
            self.open_window()
        return True


if __name__ == "__main__":
    show_now = "--show" in sys.argv
    daemon = LauncherDaemon(show_immediately=show_now)
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-launcher.py

cat << 'EOF' > /usr/local/bin/refraction-launcher
#!/bin/bash
if pgrep -f "refraction-launcher.py --daemon" >/dev/null; then
  pkill -SIGUSR1 -f "refraction-launcher.py --daemon"
  exit 0
fi
nohup /usr/local/lib/refraction/refraction-launcher.py --daemon --show >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-launcher

# ------------------------------------------------------------------------------
# 5. Smart Dock App Focus/Restore + Enable Wayfire foreign-toplevel Taskbar
# ------------------------------------------------------------------------------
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
    if len(sys.argv) < 3:
        sys.exit(1)
    key = sys.argv[1].lower()
    cmd = sys.argv[2:]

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
                        sys.exit(0)

    subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


if __name__ == "__main__":
    main()
EOF
chmod +x /usr/local/bin/refraction-dock-app

# Update Dock config: smart click restores/focuses existing app, middle-click opens new window, live taskbar shows all open/minimized apps
cat << 'EOF' > "$SKEL_CFG/waybar/dock-config.jsonc"
{
  "layer": "top",
  "exclusive": false,
  "position": "bottom",
  "margin-bottom": 10,
  "spacing": 6,
  "modules-left": [],
  "modules-center": [
    "image#start",
    "image#brave",
    "image#edge",
    "image#gemini",
    "image#pdf",
    "image#video",
    "image#files",
    "image#studio",
    "custom/dock-sep",
    "wlr/taskbar"
  ],
  "modules-right": [],

  "image#start": { "path": "/usr/share/refraction/icons/start.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-launcher" },
  "image#brave": { "path": "/usr/share/refraction/icons/brave.png", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app brave /usr/local/bin/refraction-brave", "on-click-middle": "/usr/local/bin/refraction-brave" },
  "image#edge": { "path": "/usr/share/refraction/icons/edge.png", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app edge /usr/local/bin/refraction-edge", "on-click-middle": "/usr/local/bin/refraction-edge" },
  "image#gemini": { "path": "/usr/share/refraction/icons/gemini.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app gemini /usr/local/bin/refraction-gemini", "on-click-middle": "/usr/local/bin/refraction-gemini" },
  "image#pdf": { "path": "/usr/share/refraction/icons/pdf.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app evince evince", "on-click-middle": "evince" },
  "image#video": { "path": "/usr/share/refraction/icons/video.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app vlc vlc", "on-click-middle": "vlc" },
  "image#files": { "path": "/usr/share/refraction/icons/files.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app thunar thunar", "on-click-middle": "thunar" },
  "image#studio": { "path": "/usr/share/refraction/icons/studio.svg", "size": 34, "tooltip": false, "on-click": "/usr/local/bin/refraction-dock-app refraction-studio /usr/local/bin/refraction-studio" },

  "custom/dock-sep": {
    "format": "│",
    "tooltip": false
  },

  "wlr/taskbar": {
    "format": "{icon}",
    "icon-size": 30,
    "tooltip-format": "{title}",
    "on-click": "minimize-raise",
    "on-click-middle": "close",
    "on-click-right": "minimize"
  }
}
EOF
cp "$SKEL_CFG/waybar/dock-config.jsonc" "$USER_CFG/waybar/dock-config.jsonc"

# Add crisp active/open/minimized taskbar indicator styling to dock-style.css
for css_path in "$SKEL_CFG/waybar/dock-style.css" "$USER_CFG/waybar/dock-style.css"; do
  if [ -f "$css_path" ] && ! grep -q "custom-dock-sep" "$css_path"; then
cat << 'EOF' >> "$css_path"

#custom-dock-sep {
  color: rgba(240, 244, 248, 0.18);
  padding: 0 3px;
  font-size: 18px;
}

#taskbar button {
  padding: 4px 7px;
  margin: 0 2px;
  border-radius: 11px;
  background: rgba(240, 244, 248, 0.06);
  border-bottom: 2px solid rgba(240, 244, 248, 0.35);
}

#taskbar button.active {
  background: rgba(115, 169, 198, 0.24);
  border-bottom: 2px solid #73a9c6;
}

#taskbar button.minimized {
  opacity: 0.68;
  border-bottom: 2px solid rgba(115, 169, 198, 0.45);
}

#taskbar button:hover {
  background: rgba(115, 169, 198, 0.30);
}
EOF
  fi
done

# Enable Wayfire's foreign-toplevel plugin (required for wlr/taskbar!) & autostart launcher daemon
python3 - << PYEOF
for p in ("$SKEL_CFG/wayfire.ini", "$USER_CFG/wayfire.ini"):
    try:
        with open(p, "r", encoding="utf-8") as f:
            txt = f.read()
    except FileNotFoundError:
        continue
    if "foreign-toplevel" not in txt:
        txt = txt.replace("plugins = ", "plugins = foreign-toplevel ", 1)
    if "launcher_daemon =" not in txt:
        txt = txt.replace(
            "[autostart]\n",
            "[autostart]\nlauncher_daemon = /usr/local/lib/refraction/refraction-launcher.py --daemon\n",
            1,
        )
    with open(p, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Verify Python syntax of every updated script
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-shutdown-ui.py \
  /usr/local/bin/refraction-dock-app

echo "=== [Refraction OS v1.0.1] All fixes installed — click Restart Now to apply boot & taskbar changes! ==="
