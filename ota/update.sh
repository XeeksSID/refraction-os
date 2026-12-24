#!/bin/bash
set -euo pipefail

REPO="XeeksSID/refraction-os"
WORK_DIR=$(mktemp -d /tmp/refraction-unified-XXXXXX)
trap 'rm -rf "$WORK_DIR"' EXIT

for f in apply-refraction.sh 01-core-os.sh 02-hardware-adapt.sh 03-boot-policy.sh window-buttons.conf cursor.conf; do
  curl -fsSL \
    -H "Accept: application/vnd.github.raw+json" \
    -H "User-Agent: RefractionOTA" \
    "https://api.github.com/repos/${REPO}/contents/system/${f}" \
    -o "${WORK_DIR}/${f}"
  chmod 755 "${WORK_DIR}/${f}"
done

exec bash "${WORK_DIR}/apply-refraction.sh" --mode=ota "$@"
