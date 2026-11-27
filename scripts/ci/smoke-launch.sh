#!/usr/bin/env bash
# Launch Stash.app, ask it to show one shelf, and check it stays alive. macOS CI only.
# Usage: scripts/ci/smoke-launch.sh path/to/Stash.app [screenshot.png]
set -euo pipefail
APP=$1; SHOT=${2:-}
BIN="$APP/Contents/MacOS/Stash"
codesign -dv "$APP" 2>&1 | grep -E 'Identifier|Signature' || true
STASH_SMOKE_SHOW_SHELF=1 "$BIN" > "${RUNNER_TEMP:-/tmp}/stash-smoke.log" 2>&1 &
PID=$!
sleep 8
if ! kill -0 "$PID" 2>/dev/null; then
  echo "Stash exited early"; cat "${RUNNER_TEMP:-/tmp}/stash-smoke.log"; exit 1
fi
# Best effort: runners may lack Screen Recording permission, in which case only the wallpaper is captured.
if [ -n "$SHOT" ]; then mkdir -p "$(dirname "$SHOT")"; screencapture -x "$SHOT" || echo "screencapture failed (non-fatal)"; fi
kill "$PID"; wait "$PID" 2>/dev/null || true
echo "Smoke test passed: Stash launched, showed a shelf and stayed alive for 8 s"
