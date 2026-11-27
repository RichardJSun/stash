#!/usr/bin/env bash
# Run Stash's in-process self-test on a macOS runner and capture a screenshot whenever it asks.
# Usage: scripts/ci/self-test.sh path/to/Stash.app capture-dir [label] [extra app flags...]
set -uo pipefail
APP=$1; OUT=$2; LABEL=${3:-}
EXTRA=("${@:4}")
mkdir -p "$OUT"
LOG="$OUT/selftest${LABEL:+-$LABEL}.log"
# The runner's shell may post input events (the app may not): build the input driver the app scripts.
DRIVE="${RUNNER_TEMP:-/tmp}/stash-drive"
DRIVER_FLAG=()
if swiftc -O "$(dirname "$0")/drive.swift" -o "$DRIVE" 2>"$OUT/drive-build.log"; then DRIVER_FLAG=(--input-driver); else echo "input driver unavailable"; fi
# Run under lldb so a crash prints a full backtrace into the log.
STASH_DEBUG_FRAMES=1 lldb --batch -o run -k "thread backtrace all" -k "quit 1" -- \
  "$APP/Contents/MacOS/Stash" --self-test --capture-dir "$OUT" ${DRIVER_FLAG[@]+"${DRIVER_FLAG[@]}"} ${EXTRA[@]+"${EXTRA[@]}"} > "$LOG" 2>&1 &
PID=$!
deadline=$((SECONDS + 600))
while kill -0 "$PID" 2>/dev/null; do
  for req in "$OUT"/*.request; do
    [ -e "$req" ] || continue
    name=$(basename "$req" .request)
    screencapture -x "$OUT/${name}${LABEL:+-$LABEL}.png" || echo "screencapture failed for $name"
    rm -f "$req"
  done
  for req in "$OUT"/*.input; do
    [ -e "$req" ] || continue
    "$DRIVE" "$req" || echo "input driver failed for $(basename "$req")"
    rm -f "$req"
  done
  if [ $SECONDS -gt $deadline ]; then echo "self-test timed out"; kill "$PID"; break; fi
  sleep 0.2
done
wait "$PID"; STATUS=$?
grep -E '^(SELFTEST|FRAME)' "$LOG" | head -400 || true
if [ "$STATUS" -ne 0 ] || ! grep -q 'SELFTEST DONE failures=0' "$LOG"; then
  echo "Self-test failed (exit $STATUS)"
  grep -E 'Exception|Assertion failure|Fatal error|could not|stop reason' "$LOG" | head -20 || true
  grep -vE '^SELFTEST' "$LOG" | grep -vE '\[General\] [0-9]' | tail -80; exit 1
fi
echo "Self-test passed"
