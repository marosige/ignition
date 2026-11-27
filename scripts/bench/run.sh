#!/usr/bin/env bash
# Measures how Apps & Tools responds on a made-up Mac with a lot of software (see build_bench.py, Bench.swift).
#   run.sh <bench-folder> [results-file]   (builds the folder when it is missing; REBUILD=1 starts it fresh)
# Runs a release build next to the Ignition you use, invisible and in the background; it quits by itself.
# COLD=1 removes the kept software lists first (a first launch).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BENCH="${1:?bench folder}"; OUT="${2:-$BENCH/results.txt}"
[ -d "$BENCH/home" ] && [ "${REBUILD:-0}" != "1" ] || python3 "$HERE/build_bench.py" "$BENCH" "${SCALE:-1}"
SUPPORT="$BENCH/home/Library/Application Support/Ignition"
[ "${COLD:-0}" = "1" ] && rm -f "$SUPPORT/cache/software.json"
(cd "$ROOT" && swift build -c release >/dev/null)
BIN="$(cd "$ROOT" && swift build -c release --show-bin-path)/Ignition"
rm -f "$OUT"
HOME="$BENCH/home" IGNITION_HOME="$BENCH/home" IGNITION_SUPPORT_DIR="$SUPPORT" GIT_CONFIG_GLOBAL="$BENCH/gitconfig" \
IGNITION_DEMO=1 IGNITION_TOOLS="$BENCH/tools" IGNITION_DEMO_PREFS="$BENCH/live-prefs.json" \
IGNITION_DEMO_DOCK="$BENCH/live-dock.json" IGNITION_DEMO_APPS="$BENCH/apps" IGNITION_OPEN=overview \
IGNITION_BENCH="$OUT" IGNITION_BENCH_ROUNDS="${ROUNDS:-1}" IGNITION_BENCH_HAMMER="${HAMMER:-}" IGNITION_BENCH_HAMMER_KIND="${KIND:-}" IGNITION_BENCH_SHOT="${SHOTS:+${SHOT_PAGE:-1}}" IGNITION_DEMO_WALLPAPER="${WALLPAPER:-}" "$BIN" 2>"$BENCH/stderr.log" &
PID=$!
echo "running (pid $PID)…" >&2
# SAMPLE=<file>: once the first round is done, record where the main thread spends its time (for 20 seconds).
if [ -n "${SAMPLE:-}" ]; then
  until grep -qE "Mac read again|background change 3 |edit 3 |tab 3 " "$BENCH/stderr.log" 2>/dev/null || ! kill -0 $PID 2>/dev/null; do sleep 0.5; done
  kill -0 $PID 2>/dev/null && sample $PID 20 -file "$SAMPLE" >/dev/null 2>&1
fi
# SHOTS=<folder>: screenshots of the pages (the window stays behind your other windows).
if [ -n "${SHOTS:-}" ]; then
  mkdir -p "$SHOTS"; done_shots=""
  while kill -0 $PID 2>/dev/null; do
    while read -r _ wid name; do
      case " $done_shots " in *" $name "*) continue;; esac
      screencapture -x -o -l "$wid" "$SHOTS/$name.png" && done_shots="$done_shots $name" && echo "shot: $SHOTS/$name.png" >&2
    done < <(grep "^SHOT " "$BENCH/stderr.log" 2>/dev/null)
    sleep 0.3
  done
fi
wait $PID || true
cat "$OUT"
