#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
USER_NAME="${REFRACTION_USER:-$(ls -1 /home | head -n 1)}"
USER_HOME="${REFRACTION_HOME:-/home/$USER_NAME}"
USER_CFG="$USER_HOME/.config"
SKEL_CFG="/etc/skel/.config"

echo "=== [Refraction OS v2.2.1] Removing Redundant Titlebar Ribbons & Tuning Seamless AMD Boot ==="

# ------------------------------------------------------------------------------
# 1. Remove Oversized Wayfire Ribbon from Browsers/Terminal & Slim Remaining Apps
# ------------------------------------------------------------------------------
echo "==> [1/3] Fixing Microsoft Edge / Brave native frames & Wayfire decorations..."

# Gracefully close Edge/Brave briefly so Preferences JSON changes are not overwritten on exit
pkill -u "$USER_NAME" -f "/opt/microsoft/msedge/msedge" 2>/dev/null || true
pkill -u "$USER_NAME" -f "/opt/brave.com/brave/brave" 2>/dev/null || true
sleep 1

# Force native built-in tab-row titlebars (disables system title bar & borders) across all profiles
python3 - "$USER_HOME" << 'PYEOF'
import glob
import json
import os
import sys

home = sys.argv[1]
patterns = [
    os.path.join(home, ".config/microsoft-edge/*/Preferences"),
    os.path.join(home, ".config/microsoft-edge/Default/Preferences"),
    os.path.join(home, ".config/BraveSoftware/Brave-Browser/*/Preferences"),
    os.path.join(home, ".config/BraveSoftware/Brave-Browser/Default/Preferences"),
]

seen = set()
updated = 0
for pat in patterns:
    for fp in glob.glob(pat):
        rp = os.path.realpath(fp)
        if rp in seen:
            continue
        seen.add(rp)
        try:
            with open(rp, "r", encoding="utf-8") as f:
                data = json.load(f)
            data.setdefault("browser", {})["custom_chrome_frame"] = True
            with open(rp, "w", encoding="utf-8") as f:
                json.dump(data, f, separators=(",", ":"))
            updated += 1
        except Exception:
            pass
print(f"==> Updated custom_chrome_frame=true on {updated} browser profile(s).")
PYEOF

# Configure Wayfire: ignore browsers/terminal completely & slim remaining SSD apps to a clean 22px dark bar
python3 - "$SKEL_CFG/wayfire.ini" "$USER_CFG/wayfire.ini" << 'PYEOF'
import os
import re
import sys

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

    txt = upsert_section(txt, "core", {
        "preferred_decoration_mode": "client",
    })

    txt = upsert_section(txt, "decoration", {
        "title_height": "22",
        "border_size": "1",
        "font": "Inter 8.5",
        "button_order": "minimize maximize close",
        "active_color": "#111720ff",
        "inactive_color": "#0d1219ff",
        "ignore_views": '(app_id contains "edge") | (app_id contains "Edge") | (app_id contains "brave") | (app_id contains "Brave") | (app_id contains "chromium") | (app_id contains "foot")',
    })

    with open(path, "w", encoding="utf-8") as f:
        f.write(txt)
PYEOF

chown -R "$USER_NAME:$USER_NAME" "$USER_CFG"

# ------------------------------------------------------------------------------
# 2. Early AMD Radeon R5 KMS + amdgpu.seamless=1 (Minimizes Black Boot Flicker)
# ------------------------------------------------------------------------------
echo "==> [2/3] Enabling early amdgpu KMS & seamless framebuffer handover..."

if [ -f /etc/initramfs-tools/modules ]; then
  grep -qx "amdgpu" /etc/initramfs-tools/modules || echo "amdgpu" >> /etc/initramfs-tools/modules
fi

# Add amdgpu.seamless=1 to both GRUB and UEFI Direct Boot (EFISTUB)
cat << 'EOF' > /etc/default/grub.d/99-refraction-boot.cfg
GRUB_DEFAULT=0
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=0
GRUB_DISABLE_OS_PROBER=true
GRUB_TERMINAL_OUTPUT=console
GRUB_GFXPAYLOAD_LINUX=keep
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash amdgpu.seamless=1 loglevel=0 rd.systemd.show_status=false systemd.show_status=false rd.udev.log_level=3 vt.global_cursor_default=0"
EOF

# Update EFISTUB helper to include amdgpu.seamless=1 and report exact EFI space/boot order
if [ -f /usr/local/sbin/refraction-sync-efistub ]; then
  sed -i 's/quiet splash loglevel=0/quiet splash amdgpu.seamless=1 loglevel=0/g' /usr/local/sbin/refraction-sync-efistub
  sed -i 's/amdgpu.seamless=1 amdgpu.seamless=1/amdgpu.seamless=1/g' /usr/local/sbin/refraction-sync-efistub
fi

echo "==> [3/3] Rebuilding initramfs, updating GRUB & checking UEFI Direct Boot status..."
update-grub
update-initramfs -u
/usr/local/sbin/refraction-sync-efistub || true

echo "--- EFI Partition Space ---"
df -h /boot/efi || true
echo "--- Current UEFI Boot Order ---"
efibootmgr 2>/dev/null | head -n 10 || true

echo "=== [Refraction OS v2.2.1] Complete — click Restart Now to apply! ==="
