#!/usr/bin/env bash
# Cross-compile Stash.app on Linux with the xtool Darwin SDK (see toolchain/). Ad-hoc signed.
# Usage: scripts/darwin-build.sh [debug|release]   -> .build/darwin/Stash.app (universal arm64+x86_64)
set -euo pipefail
CONFIG=${1:-release}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SDKS=${SWIFT_SDKS_PATH:-$HOME/.swiftpm/swift-sdks}
BUNDLE=$SDKS/darwin.artifactbundle
[ -d "$BUNDLE" ] || { echo "No Darwin SDK: run 'xtool sdk install /path/to/Xcode.xip' first" >&2; exit 1; }
SDK_VERSION=$(jq -r .Version "$BUNDLE/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/SDKSettings.json")
MIN_MACOS=26.0

# Why each flag (verified in toolchain/verify.sh):
#  --disable-get-task-allow-entitlement  SwiftPM otherwise runs `codesign`, which does not exist on Linux
#  --toolset lld23                        xtool's bundled LLD 21 warns it does not support macOS; use LLD 23
#  -platform_version macos MIN SDK        else LC_BUILD_VERSION records sdk=MIN and macOS 27 SDK behaviour stays off
ARGS=(--package-path "$ROOT" --scratch-path "$ROOT/.build/darwin-build" --build-system native -c "$CONFIG" --product Stash
  --disable-get-task-allow-entitlement --toolset /opt/lld23/toolset.json --swift-sdks-path "$SDKS"
  -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS" -Xlinker "$SDK_VERSION")

bins=()
for arch in arm64 x86_64; do
  swift build "${ARGS[@]}" --swift-sdk "$arch-apple-macosx"
  bins+=("$(swift build "${ARGS[@]}" --swift-sdk "$arch-apple-macosx" --show-bin-path)/Stash")
done

APP=$ROOT/.build/darwin/Stash.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
llvm-lipo-23 -create "${bins[@]}" -output "$APP/Contents/MacOS/Stash"
VERSION=$(git -C "$ROOT" describe --tags --always 2>/dev/null || echo 0)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.richardjsun.stash</string>
  <key>CFBundleName</key><string>Stash</string>
  <key>CFBundleDisplayName</key><string>Stash</string>
  <key>CFBundleExecutable</key><string>Stash</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>io.github.richardjsun.stash</string>
    <key>CFBundleURLSchemes</key><array><string>stash</string></array></dict></array>
  <key>NSServices</key><array><dict>
    <key>NSMenuItem</key><dict><key>default</key><string>Add to Stash</string></dict>
    <key>NSMessage</key><string>addToStash</string><key>NSPortName</key><string>Stash</string>
    <key>NSSendTypes</key><array><string>public.file-url</string><string>NSFilenamesPboardType</string>
      <string>public.utf8-plain-text</string><string>public.url</string></array>
    <key>NSRequiredContext</key><dict/></dict></array>
</dict></plist>
PLIST
cp "$ROOT/Apps/Stash/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# String catalogs need Xcode's compiler; ship the English source strings only (the CI .app is localized).
rcodesign sign --entitlements-xml-file "$ROOT/Config/Entitlements/App.entitlements" "$APP" >/dev/null
echo "Built $APP ($(llvm-lipo-23 -archs "$APP/Contents/MacOS/Stash"); SDK $SDK_VERSION)"
