#!/usr/bin/env bash
# Build the app extensions' sources on Linux against the installed Darwin SDK. The real extension
# bundles are built by xcodebuild in CI. Usage: scripts/typecheck-extensions.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SDKS=${SWIFT_SDKS_PATH:-$HOME/.swiftpm/swift-sdks}
for target in StashShareExtension StashWidgetsExtension; do
  swift build --package-path "$ROOT" --scratch-path "$ROOT/.build/darwin-build" --build-system native \
    --disable-get-task-allow-entitlement --toolset /opt/lld23/toolset.json --swift-sdks-path "$SDKS" \
    --swift-sdk arm64-apple-macosx --target "$target"
  echo "build ok: $target"
done
