#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

PKG_VER="2.8.0"
PKG_NAME="refraction-shell_${PKG_VER}_amd64.deb"
REPO="XeeksSID/refraction-os"
DEB_TMP="/tmp/${PKG_NAME}"
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v${PKG_VER}] Stage 5A: Icons Fix, C++ Task Manager, Clipboard & Native Lock ==="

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

echo "==> [2/4] Downloading & installing ${PKG_NAME} + swaylock/wl-clipboard..."
curl -fsSL "$DEB_URL" -o "$DEB_TMP"
dpkg-deb --info "$DEB_TMP" >/dev/null
apt-get update -qq
apt-get install -y --allow-downgrades "$DEB_TMP" swaylock wl-clipboard
rm -f "$DEB_TMP"

echo "==> [3/4] Installing instant CLI shims & compositor-enforced ext-session-lock-v1 Lock Screen..."
cat << 'EOF' > /usr/local/bin/refraction-sysmon
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-sysmon
EOF
chmod 755 /usr/local/bin/refraction-sysmon

cat << 'EOF' > /usr/local/bin/refraction-clipboard
#!/bin/bash
exec /usr/bin/refraction-ctl toggle-clipboard
EOF
chmod 755 /usr/local/bin/refraction-clipboard

# Native C ext-session-lock-v1 lock screen (blocks all hotkeys, <20ms lock before sleep, zero lid-wake flash)
cat << 'EOF' > /usr/local/bin/refraction-lock
#!/bin/bash
if pgrep -x swaylock >/dev/null 2>&1; then
  exit 0
fi

eval "$(python3 - << 'PYEOF'
import json, os
p = os.path.expanduser("~/.config/refraction/theme.json")
t = {}
if os.path.exists(p):
    try:
        t = json.load(open(p, encoding="utf-8"))
    except Exception:
        pass
is_light = str(t.get("mode", "dark")).lower() == "light"
acc = str(t.get("accent", "#73a9c6")).lstrip("#")
if len(acc) != 6:
    acc = "73a9c6"
cands = [os.path.expanduser(t[k]) for k in ("wallpaper_blur", "blurred_wallpaper", "wallpaper") if t.get(k)]
cands += [
    os.path.expanduser("~/.config/refraction/wallpaper-blur.png"),
    os.path.expanduser("~/.config/refraction/wallpaper-blur.jpg"),
    "/usr/share/refraction/wallpapers/misty-forest-blur.png",
    "/usr/share/refraction/wallpapers/misty-forest.png",
]
wp = next((c for c in cands if os.path.exists(c)), "")
print(f'WP="{wp}"')
print(f'ACC="{acc}"')
print(f'BG="{"f4efe8" if is_light else "0d131a"}"')
print(f'INSIDE="{"f6f1e9cc" if is_light else "111720cc"}"')
print(f'RING="{"1e293b44" if is_light else "f0f4f833"}"')
print(f'TEXT="{"1e293bff" if is_light else "e2e8f0ff"}"')
PYEOF
)"

ARGS=(
  -f
  -c "$BG"
  --font Inter
  --indicator-radius 92
  --indicator-thickness 7
  --inside-color "$INSIDE"
  --ring-color "$RING"
  --key-hl-color "${ACC}ff"
  --bs-hl-color "f87171ff"
  --text-color "$TEXT"
  --line-color "00000000"
  --separator-color "00000000"
  --inside-ver-color "$INSIDE"
  --ring-ver-color "${ACC}ff"
  --text-ver-color "$TEXT"
  --inside-wrong-color "$INSIDE"
  --ring-wrong-color "f87171ff"
  --text-wrong-color "f87171ff"
  --ring-caps-lock-color "fbbf24ff"
  --text-caps-lock-color "fbbf24ff"
  --show-failed-attempts
  --ignore-empty-password
)

if [ -n "$WP" ]; then
  ARGS+=(-i "$WP" -s fill)
fi

exec /usr/bin/swaylock "${ARGS[@]}"
EOF
chmod 755 /usr/local/bin/refraction-lock

echo "==> [4/4] Wiring Win+V Clipboard & Ctrl+Shift+Esc / Ctrl+Alt+Del Task Manager in wayfire.ini..."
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
        "binding_clipboard": "<super> KEY_V",
        "command_clipboard": "/usr/local/bin/refraction-clipboard",
        "binding_sysmon": "<ctrl> <shift> KEY_ESC",
        "command_sysmon": "/usr/local/bin/refraction-sysmon",
        "binding_cad": "<ctrl> <alt> KEY_DELETE",
        "command_cad": "/usr/local/bin/refraction-sysmon",
    })
    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

echo "=== [Refraction OS v${PKG_VER}] Installed cleanly — click Restart Now! ==="
