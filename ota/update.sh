#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.6.2"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"

echo "=== [Refraction OS v${PKG_VER}] TopIsland, FocusCard, Dock & Mesa GL Fix ==="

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
  echo "ERROR: Could not find ${PKG_NAME} in GitHub Releases."
  exit 1
fi

echo "==> [2/4] Downloading & installing ${PKG_NAME}..."
curl -fsSL "$DEB_URL" -o "$DEB_TMP"
dpkg-deb --info "$DEB_TMP" >/dev/null
apt-get update -qq
apt-get install -y --allow-downgrades "$DEB_TMP"
rm -f "$DEB_TMP"

echo "==> [3/4] Removing dual-core mesa_glthread=true override..."
for f in /etc/skel/.bash_profile "$USER_HOME/.bash_profile"; do
  [ -f "$f" ] && sed -i '/mesa_glthread=true/d' "$f" || true
done
chown "$USER_NAME:$USER_NAME" "$USER_HOME/.bash_profile" 2>/dev/null || true

echo "==> [4/4] Ensuring systemd --user supervision is clean..."
rm -rf /etc/systemd/user/refraction-shell.service.d

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now! ==="
