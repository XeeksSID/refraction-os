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

# ------------------------------------------------------------------------------
# 1. Mode-Aware Plymouth (Lenovo Logo ONLY on Boot, Clean Spinner on Shutdown)
# ------------------------------------------------------------------------------
THEME_DIR="/usr/share/plymouth/themes/refraction-clean"
mkdir -p "$THEME_DIR"

python3 - << 'PYEOF'
import glob
import math
import os
from PIL import Image, ImageDraw, ImageFont

THEME_DIR = "/usr/share/plymouth/themes/refraction-clean"

# Capture exact UEFI OEM (Lenovo) logo & screen coordinates for seamless boot
has_oem = False
oem_x, oem_y = -1, -1
if os.path.exists("/sys/firmware/acpi/bgrt/image"):
    try:
        Image.open("/sys/firmware/acpi/bgrt/image").convert("RGBA").save(f"{THEME_DIR}/oem-logo.png")
        with open("/sys/firmware/acpi/bgrt/xoffset", "r") as fx:
            oem_x = int(fx.read().strip())
        with open("/sys/firmware/acpi/bgrt/yoffset", "r") as fy:
            oem_y = int(fy.read().strip())
        has_oem = True
    except Exception:
        has_oem = False

# Render 36 supersampled Win11-style smooth spinner frames
FRAMES = 36
for i in range(FRAMES):
    sz = 256
    img = Image.new("RGBA", (sz, sz), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    pad, width = 26, 16
    bbox = (pad, pad, sz - pad, sz - pad)
    draw.arc(bbox, start=0, end=360, fill=(255, 255, 255, 34), width=width)
    start_deg = (i * (360.0 / FRAMES)) - 90.0
    end_deg = start_deg + 100.0
    draw.arc(bbox, start=start_deg, end=end_deg, fill=(235, 242, 248, 245), width=width)
    cx = cy = sz / 2.0
    r = (sz - 2 * pad - width) / 2.0
    cap_r = width / 2.0
    for deg in (start_deg, end_deg):
        rad = math.radians(deg)
        ex, ey = cx + r * math.cos(rad), cy + r * math.sin(rad)
        draw.ellipse((ex - cap_r, ey - cap_r, ex + cap_r, ey + cap_r), fill=(235, 242, 248, 245))
    img.resize((46, 46), Image.LANCZOS).save(f"{THEME_DIR}/spinner-{i:02d}.png")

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
    timg.save(f"{THEME_DIR}/{fname}")

with open(f"{THEME_DIR}/refraction-clean.script", "w", encoding="utf-8") as sf:
    sf.write(f"""mode = Plymouth.GetMode();
if (mode == "boot" || mode == "resume") {{
    Window.SetBackgroundTopColor(0.0, 0.0, 0.0);
    Window.SetBackgroundBottomColor(0.0, 0.0, 0.0);
}} else {{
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

if (mode == "boot" || mode == "resume") {{
    has_oem = {1 if has_oem else 0};
    if (has_oem == 1) {{
        oem_img = Image("oem-logo.png");
        oem_sprite = Sprite(oem_img);
        oem_sprite.SetX({oem_x});
        oem_sprite.SetY({oem_y});
    }}
    spinner_sprite.SetY(Window.GetHeight() * 0.78);
}} else {{
    spinner_sprite.SetY(Window.GetHeight() / 2 - spinner_imgs[0].GetHeight() / 2 - 18);
    if (mode == "reboot")
        lbl_img = Image("text-reboot.png");
    else
        lbl_img = Image("text-shutdown.png");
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
""")
PYEOF

cat << 'EOF' > "$THEME_DIR/refraction-clean.plymouth"
[Plymouth Theme]
Name=Refraction Clean
Description=Seamless OEM boot logo and minimal dark shutdown spinner
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/refraction-clean
ScriptFile=/usr/share/plymouth/themes/refraction-clean/refraction-clean.script
EOF

# Shrink initramfs to this laptop's exact hardware so GRUB loads Linux fast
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
# 2. Windows-11-Style Sign-In & Lock Screen (Zero Desktop Flash on Boot!)
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/lib/refraction/refraction-signin.py
#!/usr/bin/env python3
import fcntl
import json
import os
import pwd
import subprocess
import threading
import time
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib, GtkLayerShell

THEME_FILE = os.path.expanduser("~/.config/refraction/theme.json")
LOCK_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "refraction-signin.lock")


def verify_linux_password(username, password):
    chkpwd = "/usr/sbin/unix_chkpwd" if os.path.exists("/usr/sbin/unix_chkpwd") else "/sbin/unix_chkpwd"
    try:
        res = subprocess.run(
            [chkpwd, username, "nullok"],
            input=password.encode("utf-8") + b"\x00",
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        return res.returncode == 0
    except Exception:
        return False


def find_blur_wallpaper():
    wp = ""
    if os.path.exists(THEME_FILE):
        try:
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                wp = json.load(f).get("wallpaper", "")
        except Exception:
            pass
    candidates = []
    if wp:
        base, ext = os.path.splitext(wp)
        candidates += [f"{base}-blur{ext}", f"{base}-blur.png", wp]
    candidates += [
        "/usr/share/refraction/wallpapers/misty-forest-blur.png",
        "/usr/share/refraction/wallpapers/misty-forest.png",
    ]
    for c in candidates:
        if c and os.path.exists(c):
            return c
    return ""


class SignInWindow(Gtk.Window):
    def __init__(self):
        super().__init__()
        pw = pwd.getpwuid(os.getuid())
        self.username = pw.pw_name
        self.display_name = (pw.pw_gecos.split(",")[0].strip() or self.username).title()
        self.initial = self.display_name[0].upper() if self.display_name else "U"
        self.unlocking = False
        self.alpha = 1.0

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

        # Scaled blurred wallpaper background
        bg_img = Gtk.Image()
        wp_path = find_blur_wallpaper()
        display = Gdk.Display.get_default()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        geo = mon.get_geometry()
        if wp_path:
            try:
                pb = GdkPixbuf.Pixbuf.new_from_file_at_scale(wp_path, geo.width, geo.height, False)
                bg_img.set_from_pixbuf(pb)
            except Exception:
                pass
        overlay.add(bg_img)

        # Dark frosted scrim + main layout
        scrim = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        scrim.get_style_context().add_class("signin-scrim")
        overlay.add_overlay(scrim)

        # Top clock & date (Windows 11 style)
        top_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        top_box.set_halign(Gtk.Align.CENTER)
        top_box.set_margin_top(68)
        self.time_lbl = Gtk.Label()
        self.time_lbl.get_style_context().add_class("signin-time")
        self.date_lbl = Gtk.Label()
        self.date_lbl.get_style_context().add_class("signin-date")
        top_box.pack_start(self.time_lbl, False, False, 0)
        top_box.pack_start(self.date_lbl, False, False, 0)
        scrim.pack_start(top_box, False, False, 0)

        # Center user avatar + name + password box
        center_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        center_box.set_halign(Gtk.Align.CENTER)
        center_box.set_valign(Gtk.Align.CENTER)

        avatar = Gtk.Label(label=self.initial)
        avatar.set_size_request(92, 92)
        avatar.set_halign(Gtk.Align.CENTER)
        avatar.get_style_context().add_class("signin-avatar")
        center_box.pack_start(avatar, False, False, 0)

        name_lbl = Gtk.Label(label=self.display_name)
        name_lbl.get_style_context().add_class("signin-name")
        center_box.pack_start(name_lbl, False, False, 0)

        pw_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        pw_row.set_halign(Gtk.Align.CENTER)
        self.pw_entry = Gtk.Entry()
        self.pw_entry.set_visibility(False)
        self.pw_entry.set_invisible_char("•")
        self.pw_entry.set_placeholder_text("Password")
        self.pw_entry.set_size_request(250, 40)
        self.pw_entry.get_style_context().add_class("signin-entry")
        self.pw_entry.connect("activate", self.on_submit)
        pw_row.pack_start(self.pw_entry, False, False, 0)

        self.go_btn = Gtk.Button(label="→")
        self.go_btn.set_size_request(42, 40)
        self.go_btn.get_style_context().add_class("signin-go")
        self.go_btn.connect("clicked", self.on_submit)
        pw_row.pack_start(self.go_btn, False, False, 0)
        center_box.pack_start(pw_row, False, False, 0)

        self.err_lbl = Gtk.Label(label="")
        self.err_lbl.get_style_context().add_class("signin-err")
        center_box.pack_start(self.err_lbl, False, False, 0)

        scrim.pack_start(center_box, True, True, 0)

        # Bottom-right power controls
        bottom_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        bottom_row.set_halign(Gtk.Align.END)
        bottom_row.set_margin_bottom(24)
        bottom_row.set_margin_end(28)
        for label, cmd in (
            ("Sleep", ["systemctl", "suspend"]),
            ("Restart", ["/usr/local/bin/refraction-shutdown-ui", "reboot"]),
            ("Shut Down", ["/usr/local/bin/refraction-shutdown-ui", "poweroff"]),
        ):
            btn = Gtk.Button(label=label)
            btn.get_style_context().add_class("signin-pwr")
            btn.connect("clicked", lambda b, c=cmd: subprocess.Popen(c, start_new_session=True))
            bottom_row.pack_start(btn, False, False, 0)
        scrim.pack_end(bottom_row, False, False, 0)

        self.update_clock()
        GLib.timeout_add_seconds(5, self.update_clock)
        self.show_all()
        GLib.idle_add(self.pw_entry.grab_focus)
        GLib.timeout_add(350, self.refocus_once)

    def refocus_once(self):
        if not self.unlocking:
            self.pw_entry.grab_focus()
        return False

    def apply_css(self):
        provider = Gtk.CssProvider()
        css = """
        window { background-color: #0b1018; }
        .signin-scrim { background-color: rgba(9, 13, 20, 0.56); }
        .signin-time { font-family: "Inter", sans-serif; font-size: 64px; font-weight: 300; color: rgba(244, 248, 252, 0.96); }
        .signin-date { font-family: "Inter", sans-serif; font-size: 16px; font-weight: 400; color: rgba(226, 234, 244, 0.78); }
        .signin-avatar {
            background: rgba(115, 169, 198, 0.28);
            border: 1px solid rgba(240, 244, 248, 0.22);
            border-radius: 46px;
            font-family: "Inter", sans-serif;
            font-size: 36px;
            font-weight: 500;
            color: #f1f5f9;
        }
        .signin-name { font-family: "Inter", sans-serif; font-size: 22px; font-weight: 500; color: #f8fafc; }
        .signin-entry {
            background: rgba(18, 25, 36, 0.82);
            color: #f8fafc;
            border: 1px solid rgba(240, 244, 248, 0.20);
            border-radius: 10px;
            padding: 0 14px;
            font-family: "Inter", sans-serif;
            font-size: 14px;
        }
        .signin-entry:focus { border-color: #73a9c6; }
        .signin-go {
            background: #73a9c6;
            color: #0b1018;
            font-size: 16px;
            font-weight: 700;
            border: none;
            border-radius: 10px;
            box-shadow: none;
        }
        .signin-go:hover { background: #8ec1db; }
        .signin-err { font-family: "Inter", sans-serif; font-size: 13px; color: #fca5a5; min-height: 20px; }
        .signin-pwr {
            background: rgba(18, 25, 36, 0.65);
            color: rgba(235, 242, 248, 0.88);
            border: 1px solid rgba(240, 244, 248, 0.14);
            border-radius: 9px;
            padding: 6px 14px;
            font-family: "Inter", sans-serif;
            font-size: 12.5px;
            box-shadow: none;
        }
        .signin-pwr:hover { background: rgba(115, 169, 198, 0.28); border-color: rgba(115, 169, 198, 0.55); }
        """
        provider.load_from_data(css.encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

    def update_clock(self):
        self.time_lbl.set_text(time.strftime("%H:%M"))
        self.date_lbl.set_text(time.strftime("%A, %d %B"))
        return True

    def on_submit(self, widget):
        if self.unlocking:
            return
        pw = self.pw_entry.get_text()
        self.pw_entry.set_sensitive(False)
        self.go_btn.set_sensitive(False)
        self.err_lbl.set_text("Signing in...")

        def check():
            ok = verify_linux_password(self.username, pw)
            GLib.idle_add(self.on_auth_result, ok)

        threading.Thread(target=check, daemon=True).start()

    def on_auth_result(self, ok):
        if ok:
            self.unlocking = True
            self.err_lbl.set_text("")
            GLib.timeout_add(16, self.fade_out)
        else:
            self.pw_entry.set_text("")
            self.pw_entry.set_sensitive(True)
            self.go_btn.set_sensitive(True)
            self.err_lbl.set_text("Incorrect password. Please try again.")
            self.pw_entry.grab_focus()
        return False

    def fade_out(self):
        self.alpha = max(0.0, self.alpha - 0.10)
        self.set_opacity(self.alpha)
        if self.alpha <= 0.01:
            Gtk.main_quit()
            return False
        return True


if __name__ == "__main__":
    lock_fd = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        raise SystemExit(0)
    win = SignInWindow()
    Gtk.main()
EOF
chmod +x /usr/local/lib/refraction/refraction-signin.py

# Wire Lock button / Win+L to the same Windows 11 Sign-In Screen
cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
exec /usr/local/lib/refraction/refraction-signin.py
EOF
chmod +x /usr/local/bin/refraction-lock

# Ordered session orchestrator: Sign-In Screen covers display FIRST, desktop preloads silently behind it
cat << 'EOF' > /usr/local/bin/refraction-session-start
#!/bin/bash
# 1. Cover display immediately with Sign-In Screen (prevents any desktop flash)
/usr/local/lib/refraction/refraction-signin.py &
sleep 0.25

# 2. Preload the full desktop silently behind the Sign-In Screen
/usr/local/bin/refraction-init-session &

WP=$(python3 -c 'import json,os; p=os.path.expanduser("~/.config/refraction/theme.json"); print(json.load(open(p)).get("wallpaper","")) if os.path.exists(p) else ""' 2>/dev/null || true)
[ -f "$WP" ] || WP="/usr/share/refraction/wallpapers/misty-forest.png"
swaybg -i "$WP" -m fill >/dev/null 2>&1 &

/usr/local/lib/refraction/refraction-autohide.py >/dev/null 2>&1 &
/usr/local/lib/refraction/refraction-launcher.py --daemon >/dev/null 2>&1 &
/usr/local/bin/refraction-start-swaync >/dev/null 2>&1 &
/usr/local/lib/refraction/clock-widget.py >/dev/null 2>&1 &
/usr/local/lib/refraction/focus-widget.py >/dev/null 2>&1 &
EOF
chmod +x /usr/local/bin/refraction-session-start

# ------------------------------------------------------------------------------
# 3. Event-Driven Zero-Lag Autohide + Explicit Waybar Hide/Show Signals
# ------------------------------------------------------------------------------
python3 - "$SKEL_CFG/waybar" "$USER_CFG/waybar" << 'PYEOF'
import os, sys

for base in sys.argv[1:]:
    for fname in ("top-config.jsonc", "dock-config.jsonc"):
        p = os.path.join(base, fname)
        if not os.path.exists(p):
            continue
        with open(p, "r", encoding="utf-8") as f:
            txt = f.read()
        if '"on-sigusr1"' not in txt:
            txt = txt.replace(
                '"exclusive": false,',
                '"exclusive": false,\n  "on-sigusr1": "hide",\n  "on-sigusr2": "show",',
                1,
            )
        with open(p, "w", encoding="utf-8") as f:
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


def read_ipc_msg(s):
    hdr = b""
    while len(hdr) < 4:
        chunk = s.recv(4 - len(hdr))
        if not chunk:
            return None
        hdr += chunk
    length = struct.unpack("<I", hdr)[0]
    chunks, got = [], 0
    while got < length:
        c = s.recv(min(65536, length - got))
        if not c:
            return None
        chunks.append(c)
        got += len(c)
    return json.loads(b"".join(chunks).decode("utf-8"))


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
        views = read_ipc_msg(s)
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

        self.top_sensor = EdgeSensor(GtkLayerShell.Edge.TOP, 320, self.peek_top)
        self.bot_sensor = EdgeSensor(GtkLayerShell.Edge.BOTTOM, 540, self.peek_dock)

        signal.signal(signal.SIGUSR1, lambda s, f: GLib.idle_add(self.on_manual_toggle))
        threading.Thread(target=self.event_watch_loop, daemon=True).start()
        GLib.timeout_add(450, self.timer_tick)

    def spawn_bar(self, cfg_name, css_name):
        return subprocess.Popen(
            ["waybar", "-c", os.path.join(CFG, cfg_name), "-s", os.path.join(CFG, css_name)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

    def event_watch_loop(self):
        # Subscribe directly to Wayfire IPC events for <5ms response when closing/minimizing apps
        while True:
            sock_path = find_wayfire_socket()
            if not sock_path:
                time.sleep(0.5)
                continue
            s = None
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(sock_path)
                payload = json.dumps({"method": "window-rules/events/watch"}).encode("utf-8")
                s.sendall(struct.pack("<I", len(payload)) + payload)
                while True:
                    ev = read_ipc_msg(s)
                    if ev is None:
                        break
                    ev_name = ev.get("event", "")
                    if ev_name in (
                        "view-unmapped", "view-mapped", "view-minimized",
                        "view-tiled", "view-fullscreen", "view-geometry-changed",
                        "view-focused",
                    ):
                        self.is_max = query_wayfire_maximized(self.sw, self.sh)
                        GLib.idle_add(self.apply_visibility)
            except Exception:
                time.sleep(0.6)
            finally:
                if s is not None:
                    try:
                        s.close()
                    except Exception:
                        pass

    def set_bar(self, which, show):
        proc = self.top_proc if which == "top" else self.dock_proc
        cur = self.top_visible if which == "top" else self.dock_visible
        if proc.poll() is not None:
            if which == "top":
                self.top_proc = self.spawn_bar("top-config.jsonc", "top-style.css")
                self.top_visible = True
            else:
                self.dock_proc = self.spawn_bar("dock-config.jsonc", "dock-style.css")
                self.dock_visible = True
            return
        if cur == show:
            return
        try:
            # Explicit SIGUSR2 = show, SIGUSR1 = hide (never drifts out of sync)
            os.kill(proc.pid, signal.SIGUSR2 if show else signal.SIGUSR1)
            if which == "top":
                self.top_visible = show
            else:
                self.dock_visible = show
        except Exception:
            pass

    def peek_top(self):
        self.top_peek_until = time.monotonic() + 2.8
        self.set_bar("top", True)

    def peek_dock(self):
        self.dock_peek_until = time.monotonic() + 3.2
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
        return False

    def timer_tick(self):
        self.apply_visibility()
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
# 5. Uncached Update Center (0-Second Detection) + Studio Button Preservation
# ------------------------------------------------------------------------------
python3 - << 'PYEOF'
p = "/usr/local/lib/refraction/refraction-update.py"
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

# Prevent Refraction Studio's Apply Live from overwriting gtk-decoration-layout
python3 - << 'PYEOF'
p = "/usr/local/bin/refraction-apply-theme"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        src = f.read()
    if "gtk-decoration-layout" not in src:
        src = src.replace(
            "gtk-application-prefer-dark-theme={pref_dark}",
            "gtk-application-prefer-dark-theme={pref_dark}\ngtk-decoration-layout=:minimize,maximize,close",
        )
        with open(p, "w", encoding="utf-8") as f:
            f.write(src)
PYEOF

# ------------------------------------------------------------------------------
# 6. Brightness 5% Safety Floor, Clean Wayfire Autostart, Safe D: Mount & Cleanup
# ------------------------------------------------------------------------------
cat << 'EOF' > /usr/local/bin/refraction-brightness
#!/bin/bash
if [ "${1:-up}" = "up" ]; then
  brightnessctl set +5% >/dev/null 2>&1 || true
else
  brightnessctl -n 5% set 5%- >/dev/null 2>&1 || true
fi
EOF
chmod +x /usr/local/bin/refraction-brightness

# Cleanly replace [autostart] in wayfire.ini with the single ordered boot orchestrator
python3 - "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini" << 'PYEOF'
import re, sys

for p in sys.argv[1:]:
    try:
        with open(p, "r", encoding="utf-8") as f:
            txt = f.read()
    except FileNotFoundError:
        continue
    # Replace only the [autostart] section cleanly
    txt = re.sub(
        r"\[autostart\][\s\S]*?(?=\n\[|\Z)",
        "[autostart]\nautostart_wf_shell = false\nsession = /usr/local/bin/refraction-session-start\n",
        txt,
        count=1,
    )
    txt = txt.replace("brightnessctl set 5%-", "/usr/local/bin/refraction-brightness down")
    txt = txt.replace("brightnessctl set +5%", "/usr/local/bin/refraction-brightness up")
    with open(p, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

# Safe D: drive (/dev/sda5) auto-mount at /media/Data + ~/Data shortcut
DATA_UUID=$(blkid -s UUID -o value /dev/sda5 2>/dev/null || true)
DATA_TYPE=$(blkid -s TYPE -o value /dev/sda5 2>/dev/null || true)
if [ -n "$DATA_UUID" ] && [ "$DATA_TYPE" = "ntfs" ]; then
  mkdir -p /media/Data
  if ! grep -q "$DATA_UUID" /etc/fstab; then
    echo "UUID=$DATA_UUID /media/Data ntfs-3g defaults,nofail,x-systemd.automount,x-systemd.device-timeout=5s,uid=$USER_UID,gid=$USER_GID,umask=0022 0 0" >> /etc/fstab
  fi
  ln -sfn /media/Data "$USER_HOME/Data"
  chown -h "$USER_NAME:$USER_NAME" "$USER_HOME/Data"
  mkdir -p "$USER_CFG/gtk-3.0"
  grep -q "file:///media/Data" "$USER_CFG/gtk-3.0/bookmarks" 2>/dev/null || echo "file:///media/Data Data (D:)" >> "$USER_CFG/gtk-3.0/bookmarks"
fi

# Remove leftover Live installer from installed OS
if [ ! -d /run/live/medium ]; then
  apt-get purge -y calamares calamares-settings-debian 2>/dev/null || true
  apt-get autoremove -y 2>/dev/null || true
  rm -f /usr/local/bin/refraction-install
fi

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

python3 -m py_compile \
  /usr/local/lib/refraction/refraction-signin.py \
  /usr/local/lib/refraction/refraction-autohide.py \
  /usr/local/lib/refraction/refraction-update.py \
  /usr/local/bin/refraction-dock-app

echo "=== [Refraction OS v1.0.3] Installed — click Restart Now to test the new boot, sign-in & instant dock! ==="
