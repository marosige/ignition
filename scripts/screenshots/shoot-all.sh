#!/usr/bin/env bash
# Takes the landing page screenshots, light and dark, into site/screens/ (name-light.png, name-dark.png).
#   shoot-all.sh <demo-folder> [out-folder]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEMO="${1:?demo folder}"; OUT="${2:-$HERE/../../site/screens}"
mkdir -p "$OUT"
# name:page-to-open:profile-set (the last one needs several profiles, the others show a single one)
SHOTS=(${SHOTS:-overview:overview:single settings:prefs:single apps:software:single dock:dock:single backup:sync:single profiles:profiles:multi})
for look in light dark; do
  for entry in "${SHOTS[@]}"; do
    IFS=: read -r name page set <<< "$entry"
    "$HERE/shoot.sh" "$DEMO" "$page" "$look" "$OUT/$name-$look.png" "$set"
    echo "$name-$look"
  done
done
