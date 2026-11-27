#!/usr/bin/env bash
# Packages Integrations/External/Alfred into Integrations/External/Stash.alfredworkflow (a zip).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/Integrations/External/Stash.alfredworkflow
rm -f "$OUT"
(cd "$ROOT/Integrations/External/Alfred" && zip -q -X -r "$OUT" .)
echo "Wrote $OUT"
