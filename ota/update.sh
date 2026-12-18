#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v1.0.4] Intellihide, Seamless Shutdown & RAM Preloader ==="

mkdir -p "$USER_CFG/waybar" "$SKEL_CFG/waybar" /usr/local/lib/refraction /etc/systemd/system.conf.d

# ------------------------------------------------------------------------------
# 1. Seamless Shutdown & Boot (Identical Assets on Wayland + Plymouth, Zero Code Flash)
# ------------------------------------------------------------------------------
THEME_DIR="/usr/share/plymouth/themes/refraction-clean"
mkdir -p "$THEME_DIR"

python3 - << 'PYEOF'
import glob
import math
import os
from PIL import Image, ImageDraw, ImageFont

THEME_DIR = "/usr/share/plymouth/themes/refraction-clean"

# Preserve or extract Lenovo UEFI BGRT logo for boot ONLY
has_bgrt = os.path.exists(os.path.join(THEME_DIR, "bgrt-logo.png"))
bgrt_x = -1
bgrt_y = -1
if os.path.exists("/sys/firmware/acpi/bgrt/image"):
    try:
        Image.open("/sys/firmware/acpi/bgrt/image").convert("RGBA").save(
            os.path.join(THEME_DIR, "bgrt-logo.png")
        )
        has_bgrt = True
    except Exception:
        pass
if has_bgrt:
    try:
        with open("/sys/firmware/acpi/bgrt/xoffset", "r", encoding="utf-8") as fx:
            bgrt_x = int(fx.read().strip())
        with open("/sys/firmware/acpi/bgrt/yoffset", "r", encoding="utf-8") as fy:
            bgrt_y = int(fy.read().strip())
    except Exception:
        bgrt_x, bgrt_y = -1, -1

# Render 36 supersampled 48x48 spinner frames shared by Wayland & Plymouth
FRAMES = 36
for i in range(FRAMES):
    sz = 256
    img = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    pad = 26
    bbox = (pad, pad, sz - pad, sz - pad)
    width = 16

    draw.arc(bbox, start=0, end=360, fill=(255, 255, 255, 34), width=width)
    start_deg = (i * (360.0 / FRAMES)) - 90.0
    end_deg = start_deg + 100.0
    draw.arc(bbox, start=start_deg, end=end_deg, fill=(238, 244, 250, 248), width=width)

    cx, cy = sz / 2.0, sz / 2.0
    r = (sz - 2 * pad - width) / 2.0
    cap_r = width / 2.0
    for deg in (start_deg, end_deg):
        rad = math.radians(deg)
        ex = cx + r * math.cos(rad)
        ey = cy + r * math.sin(rad)
        draw.ellipse((ex - cap_r, ey - cap_r, ex + cap_r, ey + cap_r), fill=(238, 244, 250, 248))

    img.resize((48, 48), Image.LANCZOS).save(os.path.join(THEME_DIR, f"spinner-{i:02d}.png"))

# Render exact label PNGs shared by BOTH Wayland shutdown overlay and Plymouth
font_candidates = (
    glob.glob("/usr/share/fonts/**/Inter*Regular*.ttf", recursive=True)
    + glob.glob("/usr/share/fonts/**/Inter*.otf", recursive=True)
    + glob.glob("/usr/share/fonts/**/DejaVuSans.ttf", recursive=True)
)
font = ImageFont.truetype(font_candidates[0], 20) if font_candidates else ImageFont.load_default()

for fname, text in (("text-shutdown.png", "Shutting down"), ("text-reboot.png", "Restarting")):
    timg = Image.new("RGBA", (360, 48), (0, 0, 0, 0))
    td = ImageDraw.Draw(timg)
    bb = td.textbbox((0, 0), text, font=font)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    td.text(((360 - tw) // 2, (48 - th) // 2 - 2), text, fill=(238, 244, 250, 238), font=font)
    timg.save(os.path.join(THEME_DIR, fname))

# Pure #000000 black background on both boot & shutdown so any VT handoff is invisible
script = f"""Window.SetBackgroundTopColor(0.0, 0.0, 0.0);
Window.SetBackgroundBottomColor(0.0, 0.0, 0.0);

mode = Plymouth.GetMode();
is_power = (mode == "shutdown" || mode == "reboot");

for (i = 0; i < 36; i++) {{
    if (i < 10)
        fname = "spinner-0" + i + ".png";
    else
        fname = "spinner-" + i + ".png";
    spinner_imgs[i] = Image(fname);
}}

spinner_sprite = Sprite();
spinner_sprite.SetImage(spinner_imgs[0]);
spinner_sprite.SetX(Window.GetWidth() / 2 - 24);

if (!is_power) {{
    if ({1 if has_bgrt else 0}) {{
        bgrt_img = Image("bgrt-logo.png");
        bgrt_sprite = Sprite(bgrt_img);
        bx = {bgrt_x};
        by = {bgrt_y};
        if (bx < 0) bx = Window.GetWidth() / 2 - bgrt_img.GetWidth() / 2;
        if (by < 0) by = Window.GetHeight() / 2 - bgrt_img.GetHeight() / 2 - 40;
        bgrt_sprite.SetX(bx);
        bgrt_sprite.SetY(by);
    }}
    spinner_sprite.SetY(Window.GetHeight() * 0.76);
}} else {{
    spinner_sprite.SetY(Window.GetHeight() / 2 - 42);
    if (mode == "shutdown") {{
        lbl_img = Image("text-shutdown.png");
    }} else {{
        lbl_img = Image("text-reboot.png");
    }}
    lbl_sprite = Sprite(lbl_img);
    lbl_sprite.SetX(Window.GetWidth() / 2 - 180);
    lbl_sprite.SetY(Window.GetHeight() / 2 + 22);
}}

tick = 0;
fun refresh_callback() {{
    frame = Math.Int(tick / 1.4) % 36;
    spinner_sprite.SetImage(spinner_imgs[frame]);
    tick++;
}}
Plymouth.SetRefreshFunction(refresh_callback);
"""

with open(os.path.join(THEME_DIR, "refraction-clean.script"), "w", encoding="utf-8") as f:
    f.write(script)
PYEOF

# Redirect kernel console to tty3 + silence systemd/printk so tty1 NEVER flashes code
mkdir -p /etc/default/grub.d /etc/sysctl.d
cat << 'EOF' > /etc/default/grub.d/99-refraction-boot.cfg
GRUB_DEFAULT=0
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_DISABLE_OS_PROBER=true
GRUB_GFXPAYLOAD_LINUX=keep
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=0 console=tty3 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
EOF

cat << 'EOF' > /etc/sysctl.d/99-refraction-quiet.conf
kernel.printk = 0 0 0 0
EOF
sysctl -q -p /etc/sysctl.d/99-refraction-quiet.conf || true

cat << 'EOF' > /etc/systemd/system.conf.d/99-refraction-quiet.conf
[Manager]
ShowStatus=no
LogLevel=emerg
DefaultTimeoutStopSec=5s
EOF

# Keep tty1 visually dark & cursor-free across login/exit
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
  printf '\033[?25l\033[30;40m\033[2J\033[H'
  exec wayfire >/dev/null 2>&1
fi
EOF
cp /etc/skel/.bash_profile "$USER_HOME/.bash_profile"
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile"

# Root power-off helper: silences printk & blanks tty1 before handing off to Plymouth
cat << 'EOF' > /usr/local/bin/refraction-power-action
#!/bin/bash
set -euo pipefail
MODE="${1:-poweroff}"
dmesg -n 1 2>/dev/null || true
printf '\033[?25l\033[30;40m\033[2J\033[H' > /dev/tty1 2>/dev/null || true
if [ "$MODE" = "reboot" ]; then
  exec systemctl reboot -i
else
  exec systemctl poweroff -i
fi
EOF
chmod 755 /usr/local/bin/refraction-power-action

cat << 'EOF' > /etc/sudoers.d/refraction-power
ALL ALL=(root) NOPASSWD: /usr/local/bin/refraction-power-action
EOF
chmod 440 /etc/sudoers.d/refraction-power

# Rewrite Wayland shutdown UI to use the EXACT SAME PNGs, coordinates & #000000 black as Plymouth
cat << 'EOF' > /usr/local/lib/refraction/refraction-shutdown-ui.py
#!/usr/bin/env python3
import os
import subprocess
import sys
import cairo
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell

THEME_DIR = "/usr/share/plymouth/themes/refraction-clean"


class ShutdownScreen(Gtk.Window):
    def __init__(self, mode):
        super().__init__()
        self.mode = "reboot" if mode == "reboot" else "poweroff"
        self.frames = []
        for i in range(36):
            p = os.path.join(THEME_DIR, f"spinner-{i:02d}.png")
            if os.path.exists(p):
                self.frames.append(GdkPixbuf.Pixbuf.new_from_file(p))
        lbl_name = "text-reboot.png" if self.mode == "reboot" else "text-shutdown.png"
        lbl_path = os.path.join(THEME_DIR, lbl_name)
        self.label_pb = GdkPixbuf.Pixbuf.new_from_file(lbl_path) if os.path.exists(lbl_path) else None
        self.tick = 0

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
        GLib.timeout_add(20, self.on_tick)
        GLib.timeout_add(300, self.trigger_power)

    def on_tick(self):
        self.tick += 1
        self.queue_draw()
        return True

    def trigger_power(self):
        subprocess.Popen(
            ["sudo", "/usr/local/bin/refraction-power-action", self.mode],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return False

    def on_draw(self, widget, cr):
        w = widget.get_allocated_width()
        h = widget.get_allocated_height()

        # Match Plymouth's exact #000000 background and pixel offsets
        cr.set_operator(cairo.OPERATOR_SOURCE)
        cr.set_source_rgba(0.0, 0.0, 0.0, 1.0)
        cr.paint()
        cr.set_operator(cairo.OPERATOR_OVER)

        if self.frames:
            pb = self.frames[int(self.tick / 1.4) % len(self.frames)]
            Gdk.cairo_set_source_pixbuf(cr, pb, (w / 2.0) - 24.0, (h / 2.0) - 42.0)
            cr.paint()

        if self.label_pb is not None:
            Gdk.cairo_set_source_pixbuf(cr, self.label_pb, (w / 2.0) - 180.0, (h / 2.0) + 22.0)
            cr.paint()

        return False


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "poweroff"
    win = ShutdownScreen(mode)
    win.show_all()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-shutdown-ui.py

# Ensure Update Center's "Restart Now" button also uses the seamless shutdown screen
python3 - << 'PYEOF'
import os
p = "/usr/local/lib/refraction/refraction-update.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    src = src.replace('["systemctl", "reboot", "-i"]', '["/usr/local/bin/refraction-shutdown-ui", "reboot"]')
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

echo "==> Updating GRUB and Plymouth shutdown theme..."
update-grub
plymouth-set-default-theme -R refraction-clean
systemctl daemon-reload

# ------------------------------------------------------------------------------
# 2. Fix Top Island Blocking Floating Window Buttons (Compact Width + Intellihide)
# ------------------------------------------------------------------------------
python3 - "$SKEL_CFG/waybar/top-config.jsonc" "$USER_CFG/waybar/top-config.jsonc" << 'PYEOF'
import os
import sys

for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    with open(path, "r", encoding="utf-8") as f:
        txt = f.read()
    # Restrict Waybar's top input surface to a centered 500px strip (leaves left/right clear)
    if '"width":' not in txt:
        txt = txt.replace('"position": "top",', '"position": "top",\n  "width": 500,', 1)
    # Keep media pill compact so it fits cleanly inside 500px
    txt = txt.replace('"max-length": 28,', '"max-length": 18,')
    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

# Upgrade refraction-autohide.py to TRUE Intellihide (hides whenever ANY floating or maximized window overlaps the top ribbon or dock)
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
TOP_GUARD_PX = 58
DOCK_GUARD_PX = 68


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


def recv_exact(s, n):
    chunks, got = [], 0
    while got < n:
        c = s.recv(n - got)
        if not c:
            return None
        chunks.append(c)
        got += len(c)
    return b"".join(chunks)


def query_bar_overlaps(sw, sh):
    sock_path = find_wayfire_socket()
    if not sock_path:
        return (False, False)
    s = None
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.3)
        s.connect(sock_path)
        payload = json.dumps({"method": "window-rules/list-views"}).encode("utf-8")
        s.sendall(struct.pack("<I", len(payload)) + payload)
        hdr = recv_exact(s, 4)
        if not hdr:
            return (False, False)
        length = struct.unpack("<I", hdr)[0]
        raw = recv_exact(s, length)
        if not raw:
            return (False, False)
        views = json.loads(raw.decode("utf-8"))
        if not isinstance(views, list):
            return (False, False)

        top_blocked = False
        dock_blocked = False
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
                return (True, True)

            vg = v.get("geometry") or v.get("bbox") or {}
            vy = vg.get("y", 0)
            vw = vg.get("width", 0)
            vh = vg.get("height", 0)
            if vw <= 0 or vh <= 0:
                continue

            if vw >= int(sw * 0.90) and vh >= int(sh * 0.85):
                return (True, True)

            # Floating window overlaps top ribbon -> hide top island immediately
            if vy < TOP_GUARD_PX and (vy + vh) > 0:
                top_blocked = True

            # Floating window overlaps bottom dock -> hide dock immediately
            if (vy + vh) > (sh - DOCK_GUARD_PX) and vy < sh:
                dock_blocked = True

        return (top_blocked, dock_blocked)
    except Exception:
        return (False, False)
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
        self.top_proc = self.spawn_bar("top-config.jsonc", "top-style.css")
        self.dock_proc = self.spawn_bar("dock-config.jsonc", "dock-style.css")
        self.top_spawn_at = time.monotonic()
        self.dock_spawn_at = time.monotonic()

        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height

        self.top_visible = True
        self.dock_visible = True
        self.top_peek_until = 0.0
        self.dock_peek_until = 0.0
        self.manual_force_show = False
        self.top_blocked = False
        self.dock_blocked = False

        # Narrow centered sensors so window corner buttons are never touched
        self.top_sensor = EdgeSensor(GtkLayerShell.Edge.TOP, 280, self.peek_top)
        self.bot_sensor = EdgeSensor(GtkLayerShell.Edge.BOTTOM, 500, self.peek_dock)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.fallback_poll_loop, daemon=True).start()
        GLib.timeout_add(200, self.apply_visibility)

    def spawn_bar(self, cfg, css):
        return subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, cfg), "-s", os.path.join(CFG, css)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

    def refresh_state_now(self):
        tb, db = query_bar_overlaps(self.sw, self.sh)
        if tb != self.top_blocked or db != self.dock_blocked:
            self.top_blocked = tb
            self.dock_blocked = db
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
            time.sleep(0.35)
            self.refresh_state_now()

    def set_bar(self, which, show):
        now = time.monotonic()
        proc = self.top_proc if which == "top" else self.dock_proc
        spawn_at = self.top_spawn_at if which == "top" else self.dock_spawn_at

        if proc.poll() is not None:
            if which == "top":
                self.top_proc = self.spawn_bar("top-config.jsonc", "top-style.css")
                self.top_spawn_at = now
                self.top_visible = True
            else:
                self.dock_proc = self.spawn_bar("dock-config.jsonc", "dock-style.css")
                self.dock_spawn_at = now
                self.dock_visible = True
            return

        # Wait 1.2s after Waybar spawn so its SIGUSR1/SIGUSR2 handlers are registered
        if (now - spawn_at) < 1.2:
            return

        cur = self.top_visible if which == "top" else self.dock_visible
        if cur == show:
            return
        try:
            os.kill(proc.pid, signal.SIGUSR2 if show else signal.SIGUSR1)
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
        self.apply_visibility()
        return False

    def apply_visibility(self):
        now = time.monotonic()
        show_top = (not self.top_blocked) or self.manual_force_show or (now < self.top_peek_until)
        show_dock = (not self.dock_blocked) or self.manual_force_show or (now < self.dock_peek_until)
        self.set_bar("top", show_top)
        self.set_bar("dock", show_dock)
        return True


if __name__ == "__main__":
    ctl = BarController()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-autohide.py

# ------------------------------------------------------------------------------
# 3. Smart RAM Preloader (Adaptive Usage Tracker + Kernel Page-Cache Warmer + preload)
# ------------------------------------------------------------------------------
echo "==> Installing & tuning adaptive HDD-to-RAM preloader..."
if ! dpkg -s preload >/dev/null 2>&1; then
  apt-get update -qq || true
  apt-get install -y preload || true
fi

if [ -f /etc/preload.conf ]; then
  sed -i 's/^memtotal =.*/memtotal = -10/' /etc/preload.conf || true
  sed -i 's/^memfree =.*/memfree = 50/' /etc/preload.conf || true
  sed -i 's/^memcached =.*/memcached = 35/' /etc/preload.conf || true
  sed -i 's/^minsize =.*/minsize = 500000/' /etc/preload.conf || true
  systemctl enable preload.service 2>/dev/null || true
  systemctl restart preload.service 2>/dev/null || true
fi

# Custom Smart Preloader: warms top 4 most-used apps into RAM page cache at idle I/O priority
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
MAX_CACHE_BYTES = 700 * 1024 * 1024  # Cap at 700 MB so RAM stays plentiful
MIN_AVAIL_MB = 2048                  # Only warm when at least 2 GB RAM is available

DEFAULT_COUNTS = {
    "brave": 10,
    "edge": 8,
    "thunar": 7,
    "evince": 6,
    "vlc": 5,
}

APP_FILES = {
    "brave": [
        "/opt/brave.com/brave/brave",
        "/opt/brave.com/brave/resources.pak",
        "/opt/brave.com/brave/chrome_100_percent.pak",
        "/opt/brave.com/brave/icudtl.dat",
        "/opt/brave.com/brave/v8_context_snapshot.bin",
    ],
    "edge": [
        "/opt/microsoft/msedge/msedge",
        "/opt/microsoft/msedge/resources.pak",
        "/opt/microsoft/msedge/msedge_100_percent.pak",
        "/opt/microsoft/msedge/icudtl.dat",
        "/opt/microsoft/msedge/v8_context_snapshot.bin",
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
        "/usr/lib/x86_64-linux-gnu/libgtk-3.so*",
    ],
    "refraction-studio": [
        "/usr/bin/python3",
        "/usr/lib/x86_64-linux-gnu/libgtk-3.so*",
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
                time.sleep(0.004)  # Gentle pacing so 5400 RPM HDD never stutters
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
    top_apps = [k for k, _ in ranked if k in APP_FILES][:4]

    targets = []
    seen = set()
    for app in top_apps:
        for pattern in APP_FILES.get(app, []):
            for path in glob.glob(pattern):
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

    # Wait 10s after login so desktop & sign-in have zero HDD contention
    time.sleep(10)
    while True:
        run_warm_pass()
        time.sleep(1800)  # Gently refresh every 30 minutes
EOF
chmod +x /usr/local/lib/refraction/refraction-preloader.py

# Record app usage whenever an app is opened via the Dock (refraction-dock-app)
python3 - << 'PYEOF'
import os
p = "/usr/local/bin/refraction-dock-app"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "refraction-preloader.py" not in src:
        src = src.replace(
            '    key = sys.argv[1].lower()\n    cmd = sys.argv[2:]',
            '    key = sys.argv[1].lower()\n    cmd = sys.argv[2:]\n    subprocess.Popen(["/usr/local/lib/refraction/refraction-preloader.py", "--record", key], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)',
            1,
        )
        with open(p, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# Launch Thunar daemon + idle-priority RAM preloader inside refraction-session-start
python3 - << 'PYEOF'
import os
p = "/usr/local/bin/refraction-session-start"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "thunar --daemon" not in src:
        src += "\nthunar --daemon >/dev/null 2>&1 &\n"
    if "refraction-preloader.py" not in src:
        src += "ionice -c 3 nice -n 19 /usr/local/lib/refraction/refraction-preloader.py >/dev/null 2>&1 &\n"
    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Verify Python syntax of every updated script
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-shutdown-ui.py \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/lib/refraction/refraction-preloader.py \
  /usr/local/lib/refraction/refraction-update.py \
  /usr/local/bin/refraction-dock-app

echo "=== [Refraction OS v1.0.4] Complete — click Restart Now to apply all fixes! ==="
