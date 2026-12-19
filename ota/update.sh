#!/bin/bash
set -euo pipefail
REPO="XeeksSID/refraction-os"
TMP_SCRIPT="/tmp/refraction-apply-unified.sh"
trap 'rm -f "$TMP_SCRIPT"' EXIT

curl -fsSL \
  -H "Accept: application/vnd.github.raw+json" \
  -H "User-Agent: RefractionOTA" \
  "https://api.github.com/repos/${REPO}/contents/system/apply-refraction.sh" \
  -o "$TMP_SCRIPT"

chmod 755 "$TMP_SCRIPT"
exec bash "$TMP_SCRIPT" --mode=ota
