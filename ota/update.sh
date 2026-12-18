#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_UID=$(id -u "$USER_NAME")
USER_GID=$(id -g "$USER_NAME")
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v1.0.3] Windows-Grade Boot, Sign-In & Instant Shell ==="

mkdir -p "$USER_CFG/waybar" "$USER_CFG/refraction" "$USER_CFG/gtk-3.0" "$USER_CFG/gtk-4.0" \
         "$SKEL_CFG/waybar" "$SKEL_CFG/refraction" /usr/local/lib/refraction

# ------------------------------------------------------------------------------
# 1. Mode-Aware Plymouth Theme (Lenovo Logo ONLY on Boot, Clean Spinner on Shutdown)
# ------------------------------------------------------------------------------
THEME_DIR="/usr/share/plymouth/themes/refraction-clean"
mkdir -p "$THEME_DIR"

python3 - << 'PYEOF'
import glob
import math
import os
from PIL import Image, ImageDraw, ImageFont

THEME_DIR = "/usr/share/plymouth/themes/refraction-clean"

# Extract Lenovo UEFI BGRT logo & screen position if present
has_bgrt = False
bgrt_x = -1
bgrt_y = -1
bgrt_img_path = "/sys/firmware/acpi/bgrt/image"
if os.path.exists(bgrt_img_path):
    try:
        logo = Image.open(bgrt_img_path).convert("RGBA")
        logo.save(os.path.join(THEME_DIR, "bgrt-logo.png"))
        has_bgrt = True
        try:
            with open("/sys/firmware/acpi/bgrt/xoffset", "r", encoding="utf-8") as fx:
                bgrt_x = int(fx.read().strip())
            with open("/sys/firmware/acpi/bgrt/yoffset", "r", encoding="utf-8") as fy:
                bgrt_y = int(fy.read().strip())
        except Exception:
            bgrt_x, bgrt_y = -1, -1
    except Exception:
        has_bgrt = False

# Render 36 smooth supersampled Win11-style spinner frames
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
    draw.arc(bbox, start=start_deg, end=end_deg, fill=(235, 242, 248, 245), width=width)

    cx, cy = sz / 2.0, sz / 2.0
    r = (sz - 2 * pad - width) / 2.0
    cap_r = width / 2.0
    for deg in (start_deg, end_deg):
        rad = math.radians(deg)
        ex = cx + r * math.cos(rad)
        ey = cy + r * math.sin(rad)
        draw.ellipse((ex - cap_r, ey - cap_r, ex + cap_r, ey + cap_r), fill=(235, 242, 248, 245))

    img.resize((48, 48), Image.LANCZOS).save(os.path.join(THEME_DIR, f"spinner-{i:02d}.png"))

font_candidates = (
    glob.glob("/usr/share/fonts/**/Inter*Regular*.ttf", recursive=True)
    + glob.glob("/usr/share/fonts/**/Inter*.otf", recursive=True)
    + glob.glob("/usr/share/fonts/**/DejaVuSans.ttf", recursive=True)
)
font = ImageFont.truetype(font_candidates[0], 22) if font_candidates else ImageFont.load_default()

for fname, text in (("text-shutdown.png", "Shutting down"), ("text-reboot.png", "Restarting")):
    timg = Image.new("RGBA", (320, 44), (0, 0, 0, 0))
    td = ImageDraw.Draw(timg)
    bb = td.textbbox((0, 0), text, font=font)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    td.text(((320 - tw) // 2, (44 - th) // 2 - 2), text, fill=(235, 242, 248, 232), font=font)
    timg.save(os.path.join(THEME_DIR, fname))

script = f"""Window.SetBackgroundTopColor(0.0, 0.0, 0.0);
Window.SetBackgroundBottomColor(0.0, 0.0, 0.0);

mode = Plymouth.GetMode();
is_power = (mode == "shutdown" || mode == "reboot");

if (is_power) {{
    Window.SetBackgroundTopColor(0.039, 0.051, 0.071);
    Window.SetBackgroundBottomColor(0.039, 0.051, 0.071);
}}

for (i = 0; i < 36; i++) {{
    if (i < 10)
        fname = "spinner-0" + i + ".png";
    else
        fname = "spinner-" + i + ".png";
    spinner_imgs[i] = Image(fname);
}}

spinner_sprite = Sprite();
spinner_sprite.SetImage(spinner_imgs[0]);
spinner_sprite.SetX(Window.GetWidth() / 2 - spinner_imgs[0].GetWidth() / 2);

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
    spinner_sprite.SetY(Window.GetHeight() / 2 - spinner_imgs[0].GetHeight() / 2 - 18);
    if (mode == "shutdown") {{
        lbl_img = Image("text-shutdown.png");
    }} else {{
        lbl_img = Image("text-reboot.png");
    }}
    lbl_sprite = Sprite(lbl_img);
    lbl_sprite.SetX(Window.GetWidth() / 2 - lbl_img.GetWidth() / 2);
    lbl_sprite.SetY(Window.GetHeight() / 2 + 24);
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

cat << 'EOF' > "$THEME_DIR/refraction-clean.plymouth"
[Plymouth Theme]
Name=Refraction Clean
Description=Lenovo boot logo + spinner on boot, dark spinner only on shutdown/restart
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/refraction-clean
ScriptFile=/usr/share/plymouth/themes/refraction-clean/refraction-clean.script
EOF

mkdir -p /etc/initramfs-tools/conf.d /etc/default/grub.d
cat << 'EOF' > /etc/initramfs-tools/conf.d/refraction-fastboot.conf
MODULES=dep
COMPRESS=zstd
EOF

cat << 'EOF' > /etc/default/grub.d/99-refraction-boot.cfg
GRUB_DEFAULT=0
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_DISABLE_OS_PROBER=true
GRUB_GFXPAYLOAD_LINUX=keep
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=0 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
EOF

echo "==> Rebuilding compact initramfs & Plymouth theme..."
update-grub
if ! plymouth-set-default-theme -R refraction-clean; then
  rm -f /etc/initramfs-tools/conf.d/refraction-fastboot.conf
  plymouth-set-default-theme -R refraction-clean
fi

# ------------------------------------------------------------------------------
# 2. Windows-11-Style Sign-In & Lock Screen (Zero Desktop Flash on Boot)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-signin.py
#!/usr/bin/env python3
import fcntl
import json
import os
import pwd
import shutil
import subprocess
import sys
import threading
import time
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell

THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")
LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-signin.lock")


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


def get_blurred_wallpaper():
    candidates = []
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                t = json.load(f)
            for k in ("wallpaper_blur", "blurred_wallpaper", "wallpaper"):
                v = t.get(k)
                if v:
                    candidates.append(os.path.expanduser(v))
        except Exception:
            pass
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


class SignInWindow(Gtk.Window):
    def __init__(self):
        super().__init__()
        pw = pwd.getpwuid(os.getuid())
        self.username = pw.pw_name
        gecos = (pw.pw_gecos or "").split(",")[0].strip()
        self.display_name = gecos if gecos else self.username.capitalize()
        self.checking = False
        self.unlocking = False
        self.fade_alpha = 1.0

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

        # Background wallpaper image
        bg_box = Gtk.Box()
        bg_box.get_style_context().add_class("signin-bg")
        wp = get_blurred_wallpaper()
        if wp:
            try:
                display = Gdk.Display.get_default()
                mon = display.get_primary_monitor() or display.get_monitor(0)
                geo = mon.get_geometry()
                pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(wp, geo.width, geo.height, False)
                img = Gtk.Image.new_from_pixbuf(pb)
                bg_box.pack_start(img, True, True, 0)
            except Exception:
                pass
        overlay.add(bg_box)

        # Dark frosted scrim + foreground UI
        scrim = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        scrim.get_style_context().add_class("signin-scrim")
        overlay.add_overlay(scrim)

        # Top clock & date
        clock_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        clock_box.set_halign(Gtk.Align.CENTER)
        clock_box.set_margin_top(64)
        self.time_lbl = Gtk.Label()
        self.time_lbl.get_style_context().add_class("signin-time")
        self.date_lbl = Gtk.Label()
        self.date_lbl.get_style_context().add_class("signin-date")
        clock_box.pack_start(self.time_lbl, False, False, 0)
        clock_box.pack_start(self.date_lbl, False, False, 0)
        scrim.pack_start(clock_box, False, False, 0)

        # Center user card
        center = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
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

        entry_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        entry_row.set_halign(Gtk.Align.CENTER)
        self.pw_entry = Gtk.Entry()
        self.pw_entry.set_visibility(False)
        self.pw_entry.set_width_chars(24)
        self.pw_entry.set_placeholder_text("Password")
        self.pw_entry.get_style_context().add_class("signin-entry")
        self.pw_entry.connect("activate", self.on_submit)
        entry_row.pack_start(self.pw_entry, False, False, 0)

        go_btn = Gtk.Button(label="→")
        go_btn.get_style_context().add_class("signin-go")
        go_btn.connect("clicked", self.on_submit)
        entry_row.pack_start(go_btn, False, False, 0)
        center.pack_start(entry_row, False, False, 4)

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

        self.update_clock()
        GLib.timeout_add_seconds(5, self.update_clock)
        self.show_all()
        GLib.idle_add(self.pw_entry.grab_focus)

    def apply_css(self):
        provider = Gtk.CssProvider()
        css = """
        window { background-color: #0a0d12; }
        .signin-bg { background-color: #0a0d12; }
        .signin-scrim { background-color: rgba(10, 14, 20, 0.56); }
        .signin-time { font-family: "Inter", sans-serif; font-size: 62px; font-weight: 300; color: #f1f5f9; }
        .signin-date { font-family: "Inter", sans-serif; font-size: 15px; color: rgba(226, 232, 240, 0.78); }
        .signin-avatar {
            background: rgba(115, 169, 198, 0.24);
            border: 1px solid rgba(240, 244, 248, 0.22);
            border-radius: 43px;
            font-family: "Inter", sans-serif;
            font-size: 34px;
            font-weight: 500;
            color: #f1f5f9;
        }
        .signin-name { font-family: "Inter", sans-serif; font-size: 22px; font-weight: 500; color: #f8fafc; margin-bottom: 4px; }
        .signin-entry {
            background: rgba(17, 23, 32, 0.78);
            color: #f8fafc;
            border: 1px solid rgba(240, 244, 248, 0.22);
            border-radius: 10px;
            padding: 9px 14px;
            font-family: "Inter", sans-serif;
            font-size: 14px;
        }
        .signin-entry:focus { border-color: #73a9c6; }
        .signin-go {
            background: #73a9c6;
            color: #0b1017;
            border: none;
            border-radius: 10px;
            padding: 8px 15px;
            font-size: 15px;
            font-weight: 700;
            box-shadow: none;
        }
        .signin-go:hover { background: #8ec2dc; }
        .signin-err { font-family: "Inter", sans-serif; font-size: 12.5px; color: #fca5a5; min-height: 18px; }
        .signin-power {
            background: rgba(17, 23, 32, 0.62);
            color: rgba(241, 245, 249, 0.88);
            border: 1px solid rgba(240, 244, 248, 0.14);
            border-radius: 10px;
            padding: 6px 14px;
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
            box-shadow: none;
        }
        .signin-power:hover { background: rgba(115, 169, 198, 0.28); border-color: rgba(115, 169, 198, 0.50); }
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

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
        self.fade_alpha -= 0.08
        if self.fade_alpha <= 0.0:
            Gtk.main_quit()
            return False
        self.set_opacity(max(0.0, self.fade_alpha))
        return True


if __name__ == "__main__":
    # Single-instance lock so pressing Lock twice never stacks overlays
    lf = open(LOCK_FILE, "w", encoding="utf-8")
    try:
        fcntl.flock(lf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except IOError:
        sys.exit(0)
    win = SignInWindow()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-signin.py

cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
exec /usr/local/lib/refraction/refraction-signin.py "$@"
EOF
chmod +x /usr/local/bin/refraction-lock

# Ordered Boot Orchestrator: Sign-In screen opens FIRST; desktop preloads behind it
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
/usr/local/bin/refraction-start-swaync >/dev/null 2>&1 &
/usr/local/lib/refraction/clock-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/focus-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/refraction-launcher.py --daemon >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

# ------------------------------------------------------------------------------
# 3. Real-Time Wayfire IPC Autohide (<5ms Dock/Island Return) + Waybar Watchdog
# ------------------------------------------------------------------------------
python3 - "$SKEL_CFG/waybar/top-config.jsonc" "$USER_CFG/waybar/top-config.jsonc" \
          "$SKEL_CFG/waybar/dock-config.jsonc" "$USER_CFG/waybar/dock-config.jsonc" << 'PYEOF'
import os
import sys

for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    with open(path, "r", encoding="utf-8") as f:
        txt = f.read()
    if '"on-sigusr1"' not in txt:
        txt = txt.replace(
            '"exclusive": false,',
            '"exclusive": false,\n  "on-sigusr1": "hide",\n  "on-sigusr2": "show",',
            1,
        )
    # Remove dangling dock separator when no apps are open
    txt = txt.replace('    "custom/dock-sep",\n', '')
    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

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


def recv_exact(s, n):
    chunks, got = [], 0
    while got < n:
        c = s.recv(n - got)
        if not c:
            return None
        chunks.append(c)
        got += len(c)
    return b"".join(chunks)


def query_wayfire_maximized(sw, sh):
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
        self.top_proc = self.spawn_bar("top-config.jsonc", "top-style.css")
        self.dock_proc = self.spawn_bar("dock-config.jsonc", "dock-style.css")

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

        self.top_sensor = EdgeSensor(GtkLayerShell.Edge.TOP, 340, self.peek_top)
        self.bot_sensor = EdgeSensor(GtkLayerShell.Edge.BOTTOM, 540, self.peek_dock)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        threading.Thread(target=self.fallback_poll_loop, daemon=True).start()
        GLib.timeout_add(250, self.apply_visibility)

    def spawn_bar(self, cfg, css):
        return subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, cfg), "-s", os.path.join(CFG, css)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

    def refresh_state_now(self):
        new_max = query_wayfire_maximized(self.sw, self.sh)
        if new_max != self.is_max:
            self.is_max = new_max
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
            time.sleep(1.0)
            self.refresh_state_now()

    def set_bar(self, which, show):
        proc = self.top_proc if which == "top" else self.dock_proc
        if proc.poll() is not None:
            if which == "top":
                self.top_proc = self.spawn_bar("top-config.jsonc", "top-style.css")
                self.top_visible = True
            else:
                self.dock_proc = self.spawn_bar("dock-config.jsonc", "dock-style.css")
                self.dock_visible = True
            return

        cur = self.top_visible if which == "top" else self.dock_visible
        if cur == show:
            return
        try:
            # SIGUSR2 = explicit show, SIGUSR1 = explicit hide (never gets inverted)
            os.kill(proc.pid, signal.SIGUSR2 if show else signal.SIGUSR1)
            if which == "top":
                self.top_visible = show
            else:
                self.dock_visible = show
        except Exception:
            pass

    def peek_top(self):
        self.top_peek_until = time.monotonic() + 3.0
        self.set_bar("top", True)

    def peek_dock(self):
        self.dock_peek_until = time.monotonic() + 3.5
        self.set_bar("dock", True)

    def on_manual_toggle(self):
        self.manual_force_show = not self.manual_force_show
        self.apply_visibility()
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

# ------------------------------------------------------------------------------
# 4. Smart Dock Click-to-Minimize Toggle (True Windows 11 Behavior)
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
                        elif v.get("activated"):
                            wf_call(sock, "wm-actions/set-minimized", {"view_id": vid, "state": True})
                        else:
                            wf_call(sock, "window-rules/focus-view", {"id": vid})
                        sys.exit(0)

    subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)


if __name__ == "__main__":
    main()
EOF
chmod +x /usr/local/bin/refraction-dock-app

# ------------------------------------------------------------------------------
# 5. Uncached Instant OTA Update Center (GitHub API Primary + Raw Fallback)
# ------------------------------------------------------------------------------
python3 - << 'PYEOF'
import os

p = "/usr/local/lib/refraction/refraction-update.py"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()

    helper = '''
def fetch_github_file(rel_path, timeout=15):
    api_url = f"https://api.github.com/repos/{OTA_REPO}/contents/{rel_path}"
    raw_url = f"https://raw.githubusercontent.com/{OTA_REPO}/main/{rel_path}?t={int(time.time())}"
    last_err = None
    for url, headers in (
        (api_url, {"Accept": "application/vnd.github.raw+json", "User-Agent": "RefractionOS-Updater", "Cache-Control": "no-cache"}),
        (raw_url, {"User-Agent": "RefractionOS-Updater", "Cache-Control": "no-cache"}),
    ):
        try:
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except Exception as e:
            last_err = e
    raise last_err
'''

    if "def fetch_github_file" not in src:
        src = src.replace('VER_PATH = "/etc/refraction/version"', 'VER_PATH = "/etc/refraction/version"\n' + helper, 1)

    src = src.replace(
'''            url = f"https://raw.githubusercontent.com/{OTA_REPO}/main/ota/manifest.json?t={int(time.time())}"
            try:
                req = urllib.request.Request(url, headers={"Cache-Control": "no-cache"})
                with urllib.request.urlopen(req, timeout=15) as resp:
                    data = json.loads(resp.read().decode("utf-8"))''',
'''            try:
                data = json.loads(fetch_github_file("ota/manifest.json", timeout=15).decode("utf-8"))'''
    )

    src = src.replace(
'''            try:
                req = urllib.request.Request(script_url, headers={"Cache-Control": "no-cache"})
                with urllib.request.urlopen(req, timeout=20) as resp:
                    script_data = resp.read()''',
'''            try:
                if self.manifest.get("script_url"):
                    req = urllib.request.Request(script_url, headers={"Cache-Control": "no-cache"})
                    with urllib.request.urlopen(req, timeout=20) as resp:
                        script_data = resp.read()
                else:
                    script_data = fetch_github_file("ota/update.sh", timeout=20)'''
    )

    with open(p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 6. Preserve Window Buttons in Studio Apply + Brightness 5% Floor + D: Auto-Mount
# ------------------------------------------------------------------------------
python3 - << 'PYEOF'
import os

p = "/usr/local/bin/refraction-apply-theme"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "gtk-decoration-layout" not in src:
        src = src.replace(
            "gtk-font-name=Inter 10\n",
            "gtk-font-name=Inter 10\ngtk-decoration-layout=:minimize,maximize,close\n",
        )
        with open(p, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# Safe brightness script clamped to a 5% floor so screen never goes pitch black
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
EOF
chmod +x /usr/local/bin/refraction-brightness

# Wire Wayfire to ordered session boot + brightness floor + clean autostart
python3 - "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini" << 'PYEOF'
import os
import re
import sys

for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    with open(path, "r", encoding="utf-8") as f:
        txt = f.read()

    # Replace fragmented parallel autostart block with single ordered orchestrator
    new_autostart = (
        "[autostart]\n"
        "autostart_wf_shell = false\n"
        "session = /usr/local/bin/refraction-session-start\n"
    )
    txt = re.sub(r"\[autostart\][\s\S]*?(?=\n\[|\Z)", new_autostart, txt, count=1)

    # Clamp brightness-down shortcut to 5% floor
    txt = txt.replace("brightnessctl set 5%-", "/usr/local/bin/refraction-brightness down")
    txt = txt.replace("brightnessctl set +5%", "/usr/local/bin/refraction-brightness up")

    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

# Auto-mount D: drive (sda5) safely at /media/Data + ~/Data shortcut
if [ -b /dev/sda5 ]; then
  SDA5_UUID=$(blkid -s UUID -o value /dev/sda5 2>/dev/null || true)
  if [ -n "$SDA5_UUID" ]; then
    mkdir -p /media/Data
    if ! grep -q "$SDA5_UUID" /etc/fstab; then
      echo "UUID=$SDA5_UUID /media/Data ntfs-3g defaults,nofail,x-systemd.automount,uid=$USER_UID,gid=$USER_GID,dmask=022,fmask=133 0 0" >> /etc/fstab
    fi
    ln -sfn /media/Data "$USER_HOME/Data"
    chown -h "$USER_NAME:$USER_NAME" "$USER_HOME/Data"
    grep -q "file:///media/Data" "$USER_CFG/gtk-3.0/bookmarks" 2>/dev/null || \
      echo "file:///media/Data Data (D:)" >> "$USER_CFG/gtk-3.0/bookmarks"
  fi
fi

# Clean up leftover live-only Calamares installer from the installed OS
if [ ! -d /run/live/medium ]; then
  apt-get purge -y calamares calamares-settings-debian 2>/dev/null || true
  apt-get autoremove -y 2>/dev/null || true
  rm -f /usr/local/bin/refraction-install
fi

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Syntax-check every updated Python file before finishing
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-signin.py \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/lib/refraction/refraction-update.py \
  /usr/local/bin/refraction-dock-app

echo "=== [Refraction OS v1.0.3] Complete — restart to apply Boot, Sign-In & Instant Dock ==="
