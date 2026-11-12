#!/usr/bin/env bash
# Assembles the Netlify site into dist/: the landing page, the install script and the app zip.
# The repo is private, so Netlify (not GitHub) serves the download.
#   scripts/deploy-site.sh path/to/Ignition.zip v1.2.3 https://your-site.netlify.app
set -euo pipefail
ZIP="${1:?path to Ignition.zip}"; VERSION="${2:?version}"; SITE_URL="${3:?site url}"
SITE_URL="${SITE_URL%/}"
cd "$(dirname "$0")/.."
rm -rf dist && mkdir dist
cp -R site/. dist/
cp "$ZIP" dist/Ignition.zip
printf '%s' "$VERSION" > dist/version.txt
sed "s|__SITE_URL__|$SITE_URL|g" scripts/install.sh > dist/install.sh
echo "dist/ ready ($VERSION)"
