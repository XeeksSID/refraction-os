#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.6.0"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"

echo "=== [Refraction OS v${PKG_VER}] Stage 3 Native C++20 Top Island, Dock, Peek & Desktop Widgets ==="

echo "==> [1/4] Locating ${PKG_NAME} in GitHub Releases..."
DEB_URL=$(python3 - "$REPO" "$PKG_NAME" << 'PYEOF'
import json, sys, urllib.request
repo, target = sys.argv[1], sys.argv[2]
req = urllib.request.Request(
    f"https://api.github.com/repos/{repo}/releases?per_page=15",
    headers={"Accept": "application/vnd.github+json", "User-Agent": "RefractionOTA"},
)
with urllib.request.urlopen(req, timeout=20) as r:
    releases = json.loads(r.read().decode("utf-8"))
for rel in releases:
    for asset in rel.get("assets", []):
        if asset.get("name") == target:
            print(asset["browser_download_url"])
            sys.exit(0)
sys.exit(1)
PYEOF
)

if [ -z "$DEB_URL" ]; then
  echo "ERROR: Could not find ${PKG_NAME} in GitHub Releases. Run the C++ build workflow for ${PKG_VER} first."
  exit 1
fi

echo "==> [2/4] Downloading & installing ${PKG_NAME}..."
curl -fsSL "$DEB_URL" -o "$DEB_TMP"
dpkg-deb --info "$DEB_TMP" >/dev/null
apt-get update -qq
apt-get install -y --allow-downgrades "$DEB_TMP"
rm -f "$DEB_TMP"

echo "==> [3/4] Wiring systemd --user supervision & retiring Stage 1–3 Python daemons..."
rm -rf /etc/systemd/user/refraction-shell.service.d

python3 << 'PYEOF'
import os, re
p = "/etc/systemd/user/refraction-session.target"
if os.path.exists(p):
    with open(p, "r", encoding="utf-8") as f:
        txt = f.read()
    m = re.search(r"^Wants=(.*)$", txt, flags=re.M)
    if m:
        retired = {
            "refraction-osd.service",
            "refraction-battery.service",
            "refraction-topbar.service",
            "refraction-dock.service",
            "refraction-desktop-menu.service",
            "refraction-clock.service",
            "refraction-focus.service",
        }
        units = [u for u in m.group(1).split() if u not in retired]
        if "refraction-shell.service" not in units:
            units.insert(0, "refraction-shell.service")
        txt = re.sub(r"^Wants=.*$", "Wants=" + " ".join(units), txt, flags=re.M)
        with open(p, "w", encoding="utf-8") as f:
            f.write(txt)
PYEOF

rm -f \
  /etc/systemd/user/refraction-osd.service \
  /etc/systemd/user/refraction-battery.service \
  /etc/systemd/user/refraction-topbar.service \
  /etc/systemd/user/refraction-dock.service \
  /etc/systemd/user/refraction-desktop-menu.service \
  /etc/systemd/user/refraction-clock.service \
  /etc/systemd/user/refraction-focus.service

echo "==> [4/4] Installing zero-fork shims for retired Python shell services..."
cat << 'EOF' > /usr/local/lib/refraction/refraction-osd.py
#!/bin/bash
if [ "${1:-}" = "--show" ]; then
  exec /usr/bin/refraction-ctl osd "${2:-volume}" "${3:-50}" "${4:-0}"
fi
exit 0
EOF
chmod 755 /usr/local/lib/refraction/refraction-osd.py

cat << 'EOF' > /usr/local/lib/refraction/refraction-preloader.py
#!/bin/bash
if [ "${1:-}" = "--record" ]; then
  exit 0
fi
exec /usr/bin/refraction-warmer
EOF
chmod 755 /usr/local/lib/refraction/refraction-preloader.py

for legacy in refraction-topbar.py refraction-dock.py refraction-desktop-menu.py clock-widget.py focus-widget.py; do
  cat << 'EOF' > "/usr/local/lib/refraction/${legacy}"
#!/bin/bash
# Retired in v2.6.0: rendered natively inside /usr/bin/refraction-shell
exit 0
EOF
  chmod 755 "/usr/local/lib/refraction/${legacy}"
done

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now to boot into the native C++ Shell! ==="
