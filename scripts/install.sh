#!/usr/bin/env bash
# Installs the latest Ignition on a Mac. Served from the landing page, which fills in its own address:
#   bash -c "$(curl -fsSL https://<landing page>/install.sh)"
set -euo pipefail

SITE="__SITE_URL__"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading Ignition…"
curl -fsSL "$SITE/Ignition.zip" -o "$TMP/Ignition.zip"
ditto -x -k "$TMP/Ignition.zip" "$TMP"
rm -rf /Applications/Ignition.app
mv "$TMP/Ignition.app" /Applications/Ignition.app
xattr -dr com.apple.quarantine /Applications/Ignition.app
echo "Installed. Opening Ignition…"
open /Applications/Ignition.app
