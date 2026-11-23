#!/usr/bin/env bash
# Turns the raw captures (window on a backdrop, from shoot-all.sh) into the images the site uses:
# only the window, with transparent rounded corners, as webp. The floating look is a CSS drop shadow.
#   export.sh <raw-folder> [out-folder]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RAW="${1:?folder with the raw *-light.png / *-dark.png}"; OUT="${2:-$HERE/../../site/screens}"
mkdir -p "$OUT"
# The window sits 56 pt (112 px at 2x) inside the capture and is 1200x800 pt (2400x1600 px). Cut 2 px inside the edge, so none of the
# backdrop shows, and rounded with a radius a little over the window corner (about 46 px).
for f in "$RAW"/*-light.png "$RAW"/*-dark.png; do
  name="$(basename "$f" .png)"
  tmp="$(mktemp -t ignition-shot).png"
  magick "$f" -crop 2396x1596+114+114 +repage \
    \( -size 2396x1596 xc:none -fill white -draw "roundrectangle 0,0 2395,1595 52,52" \) \
    -alpha set -compose DstIn -composite -resize 2200x "$tmp"
  cwebp -quiet -q 86 -alpha_q 100 "$tmp" -o "$OUT/$name.webp"
  rm -f "$tmp"
  echo "$name"
done
