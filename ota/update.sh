#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_UID=$(id -u "$USER_NAME")
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"
TMP_DEB="/tmp/sumatrapdf-trixie.deb"

cleanup() {
  rm -f "$TMP_DEB"
}
trap cleanup EXIT

echo "=== [Refraction OS v2.2.3] Switching PDF Viewer to Native SumatraPDF ==="

# ------------------------------------------------------------------------------
# 1. Fetch & Install Official Native Linux SumatraPDF (Skip Download If Present)
# ------------------------------------------------------------------------------
SUMATRA_BIN=$(command -v sumatrapdf || dpkg -L sumatrapdf 2>/dev/null | grep -E '^/usr/bin/' | head -n 1 || true)

if [ -n "$SUMATRA_BIN" ] && [ -x "$SUMATRA_BIN" ]; then
  echo "==> [1/4] SumatraPDF already installed at: $SUMATRA_BIN"
else
  echo "==> [1/4] Resolving & downloading SumatraPDF (Debian 13 Trixie .deb)..."
  DEB_URL=$(python3 - << 'PYEOF'
import re
import sys
import urllib.parse
import urllib.request
from html.parser import HTMLParser

PAGE_URL = "https://www.sumatrapdfreader.org/linux/download-free-pdf-viewer"

class LinkCollector(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []
        self._href = None
        self._buf = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() == "a":
            self._href = dict(attrs).get("href")
            self._buf = []

    def handle_data(self, data):
        if self._href is not None:
            self._buf.append(data)

    def handle_endtag(self, tag):
        if tag.lower() == "a" and self._href is not None:
            text = " ".join("".join(self._buf).split())
            self.links.append((urllib.parse.urljoin(PAGE_URL, self._href), text))
            self._href = None
            self._buf = []

req = urllib.request.Request(PAGE_URL, headers={"User-Agent": "RefractionOS-Updater/2.2"})
with urllib.request.urlopen(req, timeout=25) as resp:
    html = resp.read().decode("utf-8", errors="ignore")

parser = LinkCollector()
parser.feed(html)

debs = [(u, t) for (u, t) in parser.links if u.lower().endswith(".deb")]

def pick():
    for u, t in debs:
        ul, tl = u.lower(), t.lower()
        if "trixie" in ul or "debian-13" in ul or "debian13" in ul or "deb13" in ul:
            return u
        if ("debian" in tl and "13" in tl) or "trixie" in tl:
            return u
    for u, t in debs:
        if "debian" in u.lower() and "13" in u.lower():
            return u
    for m in re.finditer(r'href=["\']([^"\']+\.deb)["\']', html, flags=re.I):
        u = urllib.parse.urljoin(PAGE_URL, m.group(1))
        if any(k in u.lower() for k in ("trixie", "debian-13", "debian13", "deb13")):
            return u
    return ""

url = pick()
if not url:
    sys.stderr.write("Error: Could not find Debian 13 (trixie) .deb link on sumatrapdfreader.org\n")
    sys.exit(1)
print(url)
PYEOF
  )

  echo "==> Downloading: $DEB_URL"
  curl -fL --retry 3 --connect-timeout 20 -o "$TMP_DEB" "$DEB_URL"
  dpkg-deb -I "$TMP_DEB" >/dev/null

  echo "==> Installing SumatraPDF package..."
  apt-get update -qq || true
  apt-get install -y "$TMP_DEB"

  SUMATRA_BIN=$(command -v sumatrapdf || dpkg -L sumatrapdf 2>/dev/null | grep -E '^/usr/bin/' | head -n 1 || true)
  if [ -z "$SUMATRA_BIN" ] || [ ! -x "$SUMATRA_BIN" ]; then
    echo "Error: SumatraPDF binary not found after install; aborting before removing Evince."
    exit 1
  fi
  echo "==> Verified SumatraPDF binary at: $SUMATRA_BIN"
fi

# ------------------------------------------------------------------------------
# 2. Completely Remove Evince (Old PDF Viewer)
# ------------------------------------------------------------------------------
echo "==> [2/4] Ensuring Evince is completely removed..."

pkill -u "$USER_NAME" -x evince 2>/dev/null || true
if dpkg -s evince >/dev/null 2>&1; then
  apt-get purge -y evince evince-common gir1.2-evince-3.0 libevdocument3-4t64 libevview3-3t64 2>/dev/null || \
    apt-get purge -y evince evince-common 2>/dev/null || true
  apt-get autoremove -y 2>/dev/null || true
fi
rm -f /usr/local/share/applications/org.gnome.Evince.desktop \
      /usr/local/share/applications/evince.desktop \
      "$USER_HOME/.local/share/applications/org.gnome.Evince.desktop" \
      "$USER_HOME/.local/share/applications/evince.desktop"

# ------------------------------------------------------------------------------
# 3. XWayland Wrapper, Clean Desktop Entry & Default MIME Associations
# ------------------------------------------------------------------------------
echo "==> [3/4] Wiring XWayland wrapper & default PDF file associations..."

cat << EOF > /usr/local/bin/refraction-pdf
#!/bin/bash
if [ -z "\${DISPLAY:-}" ]; then
  XDISP=\$(ls -1 /tmp/.X11-unix/X* 2>/dev/null | head -n 1 | sed 's|.*/X|:|')
  export DISPLAY="\${XDISP:-:0}"
fi
exec "$SUMATRA_BIN" "\$@"
EOF
chmod +x /usr/local/bin/refraction-pdf

INSTALLED_DESKTOP=$(dpkg -L sumatrapdf 2>/dev/null | grep -E '\.desktop$' | head -n 1 || true)
DESKTOP_ID="sumatrapdf.desktop"
[ -n "$INSTALLED_DESKTOP" ] && DESKTOP_ID=$(basename "$INSTALLED_DESKTOP")

mkdir -p /usr/local/share/applications
cat << EOF > "/usr/local/share/applications/$DESKTOP_ID"
[Desktop Entry]
Version=1.0
Name=SumatraPDF
GenericName=PDF & eBook Viewer
Comment=Fast, lightweight PDF, EPUB, DjVu and XPS reader
Exec=/usr/local/bin/refraction-pdf %U
Icon=/usr/share/refraction/icons/pdf.svg
Terminal=false
Type=Application
StartupWMClass=SumatraPDF
Categories=Office;Viewer;
MimeType=application/pdf;application/x-pdf;application/epub+zip;image/vnd.djvu;image/vnd.djvu+multipage;application/oxps;application/vnd.ms-xpsdocument;application/x-cbz;application/x-cbr;
EOF
update-desktop-database /usr/local/share/applications 2>/dev/null || true

python3 - "$DESKTOP_ID" "$USER_CFG/mimeapps.list" "$SKEL_CFG/mimeapps.list" << 'PYEOF'
import configparser
import os
import sys

desktop_id = sys.argv[1]
mimes = [
    "application/pdf",
    "application/x-pdf",
    "application/epub+zip",
    "image/vnd.djvu",
    "image/vnd.djvu+multipage",
    "application/oxps",
    "application/vnd.ms-xpsdocument",
    "application/x-cbz",
    "application/x-cbr",
]

for path in sys.argv[2:]:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    if os.path.exists(path):
        try:
            cp.read(path, encoding="utf-8")
        except Exception:
            pass
    if not cp.has_section("Default Applications"):
        cp.add_section("Default Applications")
    for sec in cp.sections():
        for k, v in list(cp.items(sec)):
            if "evince" in v.lower():
                cp.set(sec, k, desktop_id)
    for m in mimes:
        cp.set("Default Applications", m, desktop_id)
    with open(path, "w", encoding="utf-8") as f:
        cp.write(f, space_around_delimiters=False)
PYEOF

# ------------------------------------------------------------------------------
# 4. Line-Safe Update of Dock, Start Menu, Dock Switcher & Preloader
# ------------------------------------------------------------------------------
echo "==> [4/4] Repairing & updating Dock, Start Menu, window matcher & RAM preloader..."

python3 - "$SUMATRA_BIN" << 'PYEOF'
import os
import re
import sys

sumatra_bin = sys.argv[1]

# 1. refraction-dock.py: line-safe replacement (fixes any broken line 60 from earlier regex)
dock_p = "/usr/local/lib/refraction/refraction-dock.py"
if os.path.exists(dock_p):
    with open(dock_p, "r", encoding="utf-8") as f:
        lines = f.readlines()
    new_lines = []
    for line in lines:
        if '"key": "evince"' in line or '"key": "sumatrapdf"' in line:
            indent = line[:len(line) - len(line.lstrip())]
            new_lines.append(
                indent + '{"key": "sumatrapdf", "name": "SumatraPDF", "cmd": ["/usr/local/bin/refraction-pdf"], "icon": f"{ICON_DIR}/pdf.svg"},\n'
            )
        else:
            new_lines.append(line)
    src = "".join(new_lines)
    src = src.replace(
        'if "evince" in a or "document viewer" in t:\n        return "evince"',
        'if "sumatra" in a or "sumatra" in t:\n        return "sumatrapdf"',
    )
    with open(dock_p, "w", encoding="utf-8") as f:
        f.write(src)

# 2. refraction-launcher.py: line-safe Start Menu tile replacement
launch_p = "/usr/local/lib/refraction/refraction-launcher.py"
if os.path.exists(launch_p):
    with open(launch_p, "r", encoding="utf-8") as f:
        lines = f.readlines()
    new_lines = []
    for line in lines:
        if '("PDF Reader",' in line or '("SumatraPDF",' in line:
            indent = line[:len(line) - len(line.lstrip())]
            new_lines.append(
                indent + '("SumatraPDF", ["/usr/local/bin/refraction-dock-app", "--focus-only", "sumatrapdf", "/usr/local/bin/refraction-pdf"], f"{ICON_DIR}/pdf.svg"),\n'
            )
        else:
            new_lines.append(line)
    src = "".join(new_lines)
    if '"sumatrapdf"' not in src:
        src = src.replace('"document viewer",', '"document viewer", "sumatrapdf", "sumatra pdf",')
    with open(launch_p, "w", encoding="utf-8") as f:
        f.write(src)

# 3. refraction-dock-app: explicit SumatraPDF matcher
dockapp_p = "/usr/local/bin/refraction-dock-app"
if os.path.exists(dockapp_p):
    with open(dockapp_p, "r", encoding="utf-8") as f:
        src = f.read()
    if 'if key in ("sumatrapdf", "sumatra"):' not in src:
        src = src.replace(
            '    return key in a or key in t',
            '    if key in ("sumatrapdf", "sumatra"):\n        return "sumatra" in a or "sumatra" in t\n    return key in a or key in t',
            1,
        )
        with open(dockapp_p, "w", encoding="utf-8") as f:
            f.write(src)

# 4. refraction-preloader.py: swap evince -> sumatrapdf binary
pre_p = "/usr/local/lib/refraction/refraction-preloader.py"
if os.path.exists(pre_p):
    with open(pre_p, "r", encoding="utf-8") as f:
        src = f.read()
    src = src.replace('"evince": 6', '"sumatrapdf": 6')
    src = re.sub(
        r'"evince":\s*\[[^\]]+\]',
        f'"sumatrapdf": [\n        "{sumatra_bin}",\n    ]',
        src,
    )
    with open(pre_p, "w", encoding="utf-8") as f:
        f.write(src)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# Syntax-check every modified Python file
python3 -m py_compile \
  /usr/local/lib/refraction/refraction-dock.py \
  /usr/local/lib/refraction/refraction-launcher.py \
  /usr/local/lib/refraction/refraction-preloader.py \
  /usr/local/bin/refraction-dock-app

# Live-reload Dock & Start Menu immediately
su - "$USER_NAME" -c "XDG_RUNTIME_DIR=/run/user/$USER_UID DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$USER_UID/bus systemctl --user restart refraction-dock.service refraction-launcher.service" 2>/dev/null || true

echo "=== [Refraction OS v2.2.3] SumatraPDF installed & Evince removed cleanly! ==="
