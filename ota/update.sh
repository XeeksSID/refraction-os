#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.7.0"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Stage 4 Native C++20 Start Menu, Spotlight, TaskView & Power ==="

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

echo "==> [3/4] Retiring Python launcher daemon & wiring instant refraction-ctl shims..."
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
            "refraction-launcher.service",
        }
        units = [u for u in m.group(1).split() if u not in retired]
        if "refraction-shell.service" not in units:
            units.insert(0, "refraction-shell.service")
        txt = re.sub(r"^Wants=.*$", "Wants=" + " ".join(units), txt, flags=re.M)
        with open(p, "w", encoding="utf-8") as f:
            f.write(txt)
PYEOF

rm -f /etc/systemd/user/refraction-launcher.service

# Sub-1.5ms pure-POSIX IPC shims for Start, Spotlight, TaskView & Power
cat << 'EOF' > /usr/local/bin/refraction-launcher
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-start
EOF
chmod 755 /usr/local/bin/refraction-launcher

cat << 'EOF' > /usr/local/bin/refraction-spotlight
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-spotlight
EOF
chmod 755 /usr/local/bin/refraction-spotlight

cat << 'EOF' > /usr/local/bin/refraction-taskview
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-taskview
EOF
chmod 755 /usr/local/bin/refraction-taskview

cat << 'EOF' > /usr/local/bin/refraction-power
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-power
EOF
chmod 755 /usr/local/bin/refraction-power

for legacy in refraction-launcher.py refraction-spotlight.py refraction-taskview.py refraction-power.py; do
  cat << 'EOF' > "/usr/local/lib/refraction/${legacy}"
#!/bin/bash
# Retired in v2.7.0: rendered natively inside /usr/bin/refraction-shell
exit 0
EOF
  chmod 755 "/usr/local/lib/refraction/${legacy}"
done

echo "==> [4/4] Ensuring Alt+Space Spotlight & Win+Tab TaskView shortcuts in wayfire.ini..."
python3 - "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini" << 'PYEOF'
import os, re, sys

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
    txt = upsert_section(txt, "command", {
        "binding_launcher": "<super>",
        "command_launcher": "/usr/local/bin/refraction-launcher",
        "binding_spotlight": "<alt> KEY_SPACE",
        "command_spotlight": "/usr/local/bin/refraction-spotlight",
        "binding_taskview": "<super> KEY_TAB",
        "command_taskview": "/usr/local/bin/refraction-taskview",
    })
    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now to boot into Stage 4! ==="
