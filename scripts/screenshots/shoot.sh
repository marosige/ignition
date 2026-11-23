#!/usr/bin/env bash
# Takes one landing page screenshot of Ignition running on a made-up Mac (see build_demo.py, Demo.swift).
#   shoot.sh <demo-folder> <page> <light|dark> <out.png> [single|multi]
# The demo folder is rebuilt when its profile set differs from the one asked for.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
DEMO="${1:?demo folder}"; PAGE="${2:?page}"; LOOK="${3:?light|dark}"; OUT="${4:?output png}"; SET="${5:-single}"
APP="${IGNITION_APP:-$ROOT/build/Ignition.app}"
WAIT="${SHOOT_WAIT:-9}"

[ -f "$DEMO/.set" ] && [ "$(cat "$DEMO/.set")" = "$SET" ] || { python3 "$HERE/build_demo.py" "$DEMO" "$SET" >/dev/null; echo "$SET" > "$DEMO/.set"; }

pkill -x Ignition 2>/dev/null || true
sleep 1
# Started from the bundle so the environment (HOME, ...) is ours; `open -a` then brings it to the front.
SUPPORT="$DEMO/home/Library/Application Support/Ignition"
HOME="$DEMO/home" IGNITION_HOME="$DEMO/home" IGNITION_SUPPORT_DIR="$SUPPORT" GIT_CONFIG_GLOBAL="$DEMO/gitconfig" \
IGNITION_DEMO=1 IGNITION_TOOLS="$DEMO/tools" IGNITION_DEMO_PREFS="$DEMO/live-prefs.json" \
IGNITION_DEMO_DOCK="$DEMO/live-dock.json" IGNITION_DEMO_APPS="$DEMO/apps" IGNITION_QUERY="${QUERY:-}" \
IGNITION_OPEN="$PAGE" IGNITION_APPEARANCE="$LOOK" "$APP/Contents/MacOS/Ignition" >/dev/null 2>&1 &
sleep 3
open -a "$APP"
sleep "$WAIT"
open -a "$APP"   # once more: be sure Ignition is in front when the picture is taken
sleep 1
screencapture -x -o -R24,40,1312,912 "$OUT"
pkill -x Ignition 2>/dev/null || true
