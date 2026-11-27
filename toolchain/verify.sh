#!/usr/bin/env bash
# Stash dev-container verification: PASS/FAIL/WARN/SKIP per tool; exit 1 if any FAIL. VERIFY_RUN_TESTS=1 also runs backend tests.
set -u
export PATH=/opt/node22/bin:/usr/local/bin:${HOME:-/root}/.cargo/bin:$PATH
ST=/usr/local/share/stash-setup; ORIG=$PWD; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; FAILS=0; WARNS=0
run() { local lvl=$1 n=$2 out; shift 2
  if out=$("$@" 2>&1); then echo "PASS  $n"; else echo "$lvl  $n"; printf '%s\n' "$out" | tail -n 8 | sed 's/^/        /'
    if [ "$lvl" = FAIL ]; then FAILS=$((FAILS+1)); else WARNS=$((WARNS+1)); fi; fi; }
chk() { run FAIL "$@"; }
opt() { run WARN "$@"; }   # informational, never fails the run
skip() { echo "SKIP  $1 -- $2"; }
ver() { local o; o=$("${@:2}" 2>&1); [[ $o == *"$1"* ]] || { echo "want '$1', got: $o"; return 1; }; }
BS=(--build-system native)   # pinned everywhere (Swift 6.4 defaults to swiftbuild)

t_apt() { dpkg -s binutils git unzip zip gnupg2 libcurl4-openssl-dev libxml2-dev libz3-dev libstdc++-13-dev libgcc-13-dev \
  libedit2 libsqlite3-0 libncurses-dev python3-venv sqlite3 jq cmake libplist-dev liblzfse-dev liblzma-dev hfsprogs 7zip \
  libplist-utils libxml2-utils icnsutils imagemagick icc-profiles-free tesseract-ocr llvm-23 lld-23 >/dev/null; }
t_lock() { local L=$ST/tools.lock k n r a s d h bad=0; [ -f "$L" ] || { echo "no $L"; return 1; }
  while IFS='|' read -r k n r a s d; do case $k in ''|\#*) continue ;;
    venv) h=$(echo "$r" | sha256sum | cut -c1-16); [ -f "$n/.ok-$h" ] || { echo "venv $n not at pins"; bad=1; } ;;
    *) [ "$d" = - ] && d=/usr/local/bin/$n; { [ -f "$ST/$n.$s" ] && [ -e "$d" ]; } || { echo "missing $n ($d)"; bad=1; } ;; esac
  done < "$L"; return $bad; }
t_lock_sync() { local R; R=$(ls "$ORIG"/*/scripts/ci/linux/tools.lock 2>/dev/null | head -1); [ -z "$R" ] && return 0
  cmp "$R" "$ST/tools.lock" || { echo "repo $R differs from setup_script bootstrap lock; update both"; return 1; }; }
t_node() { node -e 'const[a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a==22&&b>=12)?0:1)'; }
t_swift() { ver 'swift-6.4.3-RELEASE' swift --version && ver x86_64-unknown-linux-gnu swift --version \
  && [ "$(readlink -f /opt/swift)" = /opt/swift-6.4.3 ] && [ ! -e /usr/local/bin/clang ] && [ ! -e /usr/local/bin/ld.lld ]; }
mkpkg() { mkdir -p "$1" && cd "$1" && swift package init --type library --name Smoke >/dev/null \
  && printf 'import XCTest\nfinal class XT: XCTestCase { func testOne() { XCTAssertEqual(1, 1) } }\n' > Tests/SmokeTests/XCT.swift; }
t_swift_test() { local cov pd; mkpkg "$W/smoke" && swift build "${BS[@]}" || return 1
  swift test "${BS[@]}" --enable-code-coverage --xunit-output "$W/xunit.xml" && ls "$W"/xunit*.xml || return 1
  cov=$(swift test "${BS[@]}" --enable-code-coverage --show-codecov-path) && test -f "$cov" || return 1
  pd=$(find "$(swift build "${BS[@]}" --show-bin-path)" -name default.profdata -print -quit); [ -n "$pd" ] || return 1
  /opt/swift/usr/bin/llvm-profdata show "$pd" >/dev/null; }
t_swift_test_swb() { mkpkg "$W/smoke-swb" && swift test --build-system swiftbuild; }
t_llvmcov() { /opt/swift/usr/bin/llvm-cov --version && /opt/swift/usr/bin/llvm-profdata --help >/dev/null; }
t_fmt() { swift format --version >/dev/null && swift-format --version >/dev/null; }
t_lsp() { test -x /opt/swift/usr/bin/sourcekit-lsp && test -f /opt/swift/usr/lib/libsourcekitdInProc.so; }
t_swiftlint() { ver 0.65.1 swiftlint version && printf 'let value = 1;\n' > "$W/a.swift" \
  && swiftlint lint --quiet "$W/a.swift" 2>&1 | grep -q trailing_semicolon && ver 0.65.1 swiftlint-static version; }
t_xtool() { test -x /opt/xtool-1.24.0/AppRun && test -x /opt/xtool-2.0.0-beta.2/AppRun && xtool --help >/dev/null && xtool-beta --help >/dev/null; }
sdkpath() { xtool sdk status 2>/dev/null | sed -n 's/^ *Path: *//p' | head -1; }   # honours XDG_CONFIG_HOME
mksmk() { mkdir -p "$1/Sources/Smk" && printf '%s\n' '// swift-tools-version:6.2' 'import PackageDescription' \
  'let package = Package(name: "Smk", platforms: [.macOS(.v26)], targets: [.executableTarget(name: "Smk")])' > "$1/Package.swift" \
  && printf '%s\n' 'import AppKit' 'import SwiftUI' 'import Observation' '@Observable final class Model { var count = 0 }' \
  'struct V: View { @State var m = Model(); var body: some View { Text("hi \(m.count)") } }' \
  '@main struct A: App { var body: some Scene { WindowGroup { V() } } }' > "$1/Sources/Smk/App.swift"; }
# Darwin builds on Linux: no codesign (skip get-task-allow step), link with LLD 23, record the real SDK version
sdkver() { jq -r .Version "$1/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/SDKSettings.json"; }
dx() { local v; v=$(sdkver "$1/darwin.artifactbundle") || return 1; DX=(--disable-get-task-allow-entitlement \
  --toolset /opt/lld23/toolset.json -Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker "$v"); }
xlink() { # sdks-dir pkg-dir: native SwiftPM, both triples, lipo merge, LC_BUILD_VERSION sdk == SDK version
  local S=$1 D=$2 t bins=() o; dx "$S" || return 1; for t in arm64 x86_64; do
    swift build --package-path "$D" "${BS[@]}" "${DX[@]}" --swift-sdks-path "$S" --swift-sdk $t-apple-macosx 2>&1 \
      | tee "$D/log-$t" | { ! grep 'does not support linking'; } && grep -q 'Build complete' "$D/log-$t" || { tail -5 "$D/log-$t"; return 1; }
    bins+=("$(swift build --package-path "$D" "${BS[@]}" "${DX[@]}" --swift-sdks-path "$S" --swift-sdk $t-apple-macosx --show-bin-path)/Smk"); done
  llvm-otool-23 -l "${bins[0]}" | grep -A4 LC_BUILD_VERSION | grep -q "sdk $(sdkver "$S/darwin.artifactbundle")" || { echo "wrong sdk in LC_BUILD_VERSION"; return 1; }
  llvm-lipo-23 -create "${bins[@]}" -output "$D/Smk-u" && o=$(llvm-lipo-23 -archs "$D/Smk-u") && [[ $o == *arm64* && $o == *x86_64* ]]; }
t_xtool_sdk() { local B; B=$(sdkpath); [ -d "$B" ] || return 1; mksmk "$W/smk" && xlink "$(dirname "$B")" "$W/smk"; }
t_xtool_swb() { local B f; B=$(sdkpath); mksmk "$W/smk-swb" || return 1; ( cd "$W/smk-swb" && export XCODE_EXTRA_PLATFORM_FOLDERS="$B/Developer/Platforms" \
  PATH="$B/toolset/bin:$PATH" && A=(--build-system swiftbuild --triple arm64-apple-macosx --toolset "$B/toolset-swb.json") \
  && swift build "${A[@]}" && f=$(swift build "${A[@]}" --show-bin-path)/Smk && llvm-lipo-23 -archs "$f" | grep -qw arm64 ); }
t_macro_probe() { local B D=$W/probe; B=$(sdkpath); mksmk "$D" || return 1
  printf '%s\n' 'import SwiftUI' 'extension EnvironmentValues { @Entry var stashProbe: Int = 0 }' '#Preview { Text("p") }' > "$D/Sources/Smk/Probe.swift"
  dx "$(dirname "$B")" && swift build --package-path "$D" "${BS[@]}" "${DX[@]}" --swift-sdks-path "$(dirname "$B")" --swift-sdk arm64-apple-macosx; }
BETA=$(find /opt/xtool-beta-home -maxdepth 5 -type d -name darwin.artifactbundle -print -quit 2>/dev/null)
t_xtool_beta_sdk() { mksmk "$W/smk-beta" && xlink "$(dirname "$BETA")" "$W/smk-beta"; }
t_llvm23() { ver 'LLD 23.' ld64.lld-23 --version && ver 'version 23.' llvm-lipo-23 -version && llvm-otool-23 --version >/dev/null; }
t_xcodegen() { mkdir -p "$W/xg/Sources" && echo 'print(1)' > "$W/xg/Sources/main.swift" && ver 2.49.0 xcodegen --version \
  && printf 'name: Smoke\noptions:\n  bundleIdPrefix: dev.example\n  deploymentTarget:\n    macOS: "26.0"\ntargets:\n  Smoke:\n    type: application\n    platform: macOS\n    sources: [Sources]\n' > "$W/xg/project.yml" \
  && xcodegen generate --spec "$W/xg/project.yml" --project "$W/xg" > "$W/xg/log" 2>&1 \
  && ! grep -q 'Unknown key' "$W/xg/log" && grep -q 'MACOSX_DEPLOYMENT_TARGET = 26.0' "$W/xg/Smoke.xcodeproj/project.pbxproj"; }
t_rcodesign() { ver 0.29.0 rcodesign --version && rcodesign sign --help | grep -q -- --for-notarization \
  && rcodesign sign --help | grep -q -- --entitlements-xml-file && rcodesign notary-submit --help | grep -q -- --staple \
  && rcodesign encode-app-store-connect-api-key --help >/dev/null && rcodesign staple --help >/dev/null; }
t_ldid() { file /usr/local/bin/ldid | grep -q 'statically linked' \
  && echo "d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9  /usr/local/bin/ldid" | sha256sum -c --quiet -; }
t_dmg() { local d="$W/dmg"; mkdir -p "$d/stage/T.app/Contents/Frameworks/F.framework/Versions/A" \
  && echo x > "$d/stage/T.app/Contents/Frameworks/F.framework/Versions/A/F" \
  && ln -s A "$d/stage/T.app/Contents/Frameworks/F.framework/Versions/Current" \
  && (dmg 2>&1 | grep -qF '(bzip2, zlib, lzma, lzfse)') \
  && dd if=/dev/zero of="$d/s.hfs" bs=1M count=16 status=none && mkfs.hfsplus -v Stash "$d/s.hfs" >/dev/null \
  && hfsplus --symlinks clone_link --special-modes no "$d/s.hfs" addall "$d/stage" >/dev/null \
  && hfsplus "$d/s.hfs" symlink '/ ' /Applications >/dev/null && fsck.hfsplus -n "$d/s.hfs" >/dev/null \
  && dmg build "$d/s.hfs" "$d/t.dmg" --compression lzma --level 5 --run-sectors 2048 >/dev/null \
  && [ "$(tail -c 512 "$d/t.dmg" | head -c 4)" = koly ] \
  && hdutil "$d/t.dmg" ls /T.app/Contents/Frameworks/F.framework/Versions | grep -q Current && 7z l "$d/t.dmg" >/dev/null; }
t_plist() { plistutil -v && printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>k</key><true/></dict></plist>' \
  | plistutil -f json -i - -o - | grep -q '"k"' && xmllint --version >/dev/null 2>&1 && command -v png2icns >/dev/null; }
t_sparkle() { local F=/opt/sparkle/2.10.1/Sparkle.framework; ls "$F/Versions/B/XPCServices" | grep -q Installer.xpc \
  && [ "$(readlink "$F/Versions/Current")" = B ] && file /opt/sparkle/2.10.1/bin/sign_update | grep -q Mach-O; }
t_relvenv() { /opt/stash-release-venv/bin/python -I - <<'PY'
import base64, os, plistlib, xml.etree.ElementTree as ET
import cryptography as c, ds_store, mac_alias
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey as K
assert c.__version__ == '50.0.2', c.__version__
info = plistlib.loads(plistlib.dumps({'CFBundleVersion': '42', 'CFBundleShortVersionString': '1.0.0'}))
k = K.from_private_bytes(os.urandom(32)); dmg = os.urandom(4096); sig = base64.b64encode(k.sign(dmg)).decode()
S = 'http://www.andymatuschak.org/xml-namespaces/sparkle'; ET.register_namespace('sparkle', S)
rss = ET.Element('rss', {'version': '2.0'}); item = ET.SubElement(ET.SubElement(rss, 'channel'), 'item')
ET.SubElement(item, f'{{{S}}}version').text = info['CFBundleVersion']
ET.SubElement(item, f'{{{S}}}shortVersionString').text = info['CFBundleShortVersionString']
ET.SubElement(item, 'enclosure', {'url': 'https://example.invalid/Stash.dmg', 'length': str(len(dmg)),
              'type': 'application/octet-stream', f'{{{S}}}edSignature': sig})
xml = ET.tostring(rss, xml_declaration=True, encoding='utf-8'); assert b'xmlns:sparkle=' in xml
enc = ET.fromstring(xml).find('channel/item/enclosure'); got = enc.get(f'{{{S}}}edSignature'); assert got
k.public_key().verify(base64.b64decode(got), dmg); assert int(enc.get('length')) == len(dmg); print('appcast ok')
PY
}
t_actionlint() { local r="$W/al"; mkdir -p "$r/.github/workflows" && git -C "$r" init -q && ver 1.7.12 actionlint -version \
  && printf 'self-hosted-runner:\n  labels: [xcode-27, xcode-27-xlarge]\n' > "$r/.github/actionlint.yaml" \
  && printf 'on: push\njobs:\n  b:\n    runs-on: xcode-27\n    steps:\n      - run: echo ok\n' > "$r/.github/workflows/ci.yml" \
  && (cd "$r" && actionlint); }
t_gh() { ver 2.106.0 gh --version && gh workflow run --help | grep -q 'run URL will be returned'; }
t_pytools() { ver 1.38.0 yamllint --version && ver 4.7.0 pre-commit --version && ver 0.39.0 check-jsonschema --version \
  && ver 1.33.1 zizmor --version && /opt/ci-pytools/bin/python -I -c 'import pbxproj'; }
t_versitygw() { ver 1.11.0 versitygw --version && mkdir -p "$W/vd" "$W/vm" || return 1
  ROOT_ACCESS_KEY=stashtest ROOT_SECRET_KEY=stashtestsecret versitygw --port 127.0.0.1:17070 posix --sidecar "$W/vm" "$W/vd" >"$W/vgw.log" 2>&1 &
  local p=$! c; sleep 3; c=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:17070/); kill $p
  [ "$c" = 403 ] || { cat "$W/vgw.log"; echo "http $c"; return 1; }; }
t_sqlite() { [ "$(sqlite3 :memory: "create table access(service,client,auth_value); insert into access values('kTCCServiceAccessibility','com.stash.app',2); select count(*) from access;")" = 1 ]; }
t_im() { ver 'ImageMagick 6' compare -version && convert -list configure | grep -q 'DELEGATES.*lcms' && test -f /usr/share/color/icc/sRGB.icc \
  && convert -size 32x32 xc:white "$W/w.png" && convert "$W/w.png" -profile /usr/share/color/icc/sRGB.icc -strip "$W/w2.png"; }
t_ffmpeg() { [ "$(ffmpeg -hide_banner -filters 2>/dev/null | grep -cE ' (select|scdet|mpdecimate|freezedetect|tile|ssim|psnr|hstack|xstack) ')" -ge 9 ]; }
t_diffs() { ver 4.5.0 odiff --version && convert -size 16x16 xc:white "$W/p1.png" && cp "$W/p1.png" "$W/p2.png" \
  && odiff --fail-on-layout "$W/p1.png" "$W/p2.png" "$W/pd.png" >/dev/null && pixelmatch "$W/p1.png" "$W/p2.png" >/dev/null; }
t_playwright() { cd /opt/stash-ref/node && node -e "console.log(require('playwright/package.json').version)" \
  && node --input-type=module -e "import('playwright').then(m=>{if(typeof m.chromium.launch!=='function')process.exit(1)})"; }
t_parity() { /opt/stash-ref/venv/bin/python -I -c "import PIL,numpy,skimage,cv2,imagehash,pytesseract
from PIL import ImageCms; assert (PIL.__version__,numpy.__version__,skimage.__version__)==('13.0.0','2.5.5','0.26.0')
assert cv2.__version__.startswith('5.1') and hasattr(cv2,'ORB_create'); ImageCms.createProfile('sRGB')"; }
t_ytdlp() { ver 2026.11.23 yt-dlp --version && /opt/stash-ref/venv/bin/python -I -c 'import yt_dlp_ejs' \
  && grep -q 'node:/opt/node22/bin/node' /etc/yt-dlp.conf; }
t_tess() { ver 'tesseract 5.3' tesseract --version && tesseract --list-langs 2>&1 | grep -qx eng \
  && /opt/stash-ref/venv/bin/python -I -c 'import pytesseract; print(pytesseract.get_tesseract_version())'; }
t_dssim() { local o; convert -size 64x64 xc:white "$W/d.png" && o=$(dssim "$W/d.png" "$W/d.png") && awk '{exit !($1+0 < 0.0001)}' <<<"$o"; }
t_backend() { cd "$1" && npm ls --depth=0 --json 2>/dev/null | jq -e '.dependencies as $d | {"wrangler":"4.168.0",
  "@cloudflare/vitest-plugin":"1.9.2","vitest":"4.1.12","@vitest/coverage-istanbul":"4.1.12","msw":"3.0.8",
  "@msw/cloudflare":"0.2.0","typescript":"7.0.2","aws4fetch":"1.0.20"} | to_entries | all(.value == $d[.key].version)' >/dev/null \
  || { npm ls --depth=0; return 1; }
  WRANGLER_SEND_METRICS=false npx --no-install wrangler --version | grep -q 4.168.0 \
  && node_modules/@cloudflare/workerd-linux-64/bin/workerd --version && npx --no-install tsc --version | grep -q 7.0.2; }
t_backend_tests() { cd "$1" && npx --no-install tsc --noEmit -p . && CI=true WRANGLER_SEND_METRICS=false npx --no-install vitest run --coverage; }

chk "apt packages (Swift deps, DMG/plist, parity, LLVM 23)" t_apt
chk "tools.lock: every pinned binary/venv installed at its sha/pins" t_lock
opt "repo scripts/ci/linux/tools.lock matches bootstrap copy" t_lock_sync
chk "Node.js >= 22.12 (/opt/node22)" t_node
chk "Swift 6.4.3 toolchain (/opt/swift)" t_swift
chk "swift build/test --build-system native: XCTest + Swift Testing + xunit + coverage" t_swift_test
opt "swift test --build-system swiftbuild (Swift 6.4 default; informational)" t_swift_test_swb
chk "toolchain llvm-cov/llvm-profdata" t_llvmcov
chk "swift-format (bundled)" t_fmt
chk "sourcekit-lsp + libsourcekitdInProc.so" t_lsp
chk "SwiftLint 0.65.1 (dynamic SourceKit + static)" t_swiftlint
chk "xtool 1.24.0 + xtool-beta 2.0.0-beta.2 (sha-pinned AppImages)" t_xtool
if [ -n "$(sdkpath)" ] && [ -d "$(sdkpath)" ]; then
  chk "darwin SDK: SwiftUI+@Observable link, native, LLD 23, arm64+x86_64, lipo, SDK version recorded (bundle $(sdkpath))" t_xtool_sdk
  opt "darwin SDK: xtool-style swiftbuild leg (--triple + toolset-swb.json)" t_xtool_swb
  opt "darwin SDK: Apple macro probe (@Entry, #Preview via OpenAppleMacros)" t_macro_probe
else skip "darwin SDK cross-compile" "needs Xcode.xip -> 'xtool sdk install /opt/apple/Xcode.xip' (manual step)"; fi
if [ -n "$BETA" ]; then opt "xtool-beta SDK (LLD 23.1.7) link smoke via --swift-sdks-path $(dirname "$BETA")" t_xtool_beta_sdk
else skip "xtool-beta SDK link smoke" "optional: xtool-beta sdk install --slim /opt/apple/Xcode.xip"; fi
chk "LLVM 23 (ld64.lld-23, llvm-lipo-23, llvm-otool-23)" t_llvm23
chk "XcodeGen 2.49.0 (Linux build) generate" t_xcodegen
chk "rcodesign 0.29.0" t_rcodesign
chk "ldid v2.1.5-procursus8" t_ldid
chk "libdmg-hfsplus + hfsprogs + 7z DMG round trip" t_dmg
chk "plistutil / xmllint / png2icns" t_plist
chk "Sparkle 2.10.1 framework" t_sparkle
chk "release venv: Ed25519 + ElementTree sparkle appcast + plistlib + ds_store/mac_alias" t_relvenv
chk "actionlint 1.7.12 (+ xcode-27 label config)" t_actionlint
chk "shellcheck 0.11.0" ver 'version: 0.11.0' shellcheck --version
chk "shfmt 3.14.1" ver v3.14.1 shfmt --version
chk "act 0.2.98" ver 0.2.98 act --version
chk "gh 2.106.0 (dispatch returns run URL)" t_gh
chk "yq 4.54.3" ver v4.54.3 yq --version
chk "pinact 5.0.2" ver 5.0.2 pinact --version
chk "CI python tools (yamllint, pre-commit, check-jsonschema, zizmor, pbxproj)" t_pytools
chk "xcbeautify 3.2.1 (Swift runtime wrapper)" ver 3.2.1 xcbeautify --version
chk "versitygw 1.11.0 (rejects unsigned request)" t_versitygw
chk "sqlite3" t_sqlite
chk "jq" ver jq-1.7 jq --version
chk "ImageMagick 6 + sRGB ICC" t_im
chk "ffmpeg filters" t_ffmpeg
chk "odiff 4.5.0 + pixelmatch 8.0.0" t_diffs
chk "Playwright (preinstalled, symlinked into /opt/stash-ref/node)" t_playwright
chk "parity venv (Pillow, numpy, scikit-image, OpenCV, imagehash)" t_parity
chk "yt-dlp 2026.11.23 + EJS + node runtime" t_ytdlp
chk "tesseract 5.3 + pytesseract" t_tess
if command -v dssim >/dev/null; then chk "dssim 3.5.1" t_dssim; else skip "dssim" "optional; setup could not build it (needs rustup 1.97.0)"; fi
for d in "$ORIG"/*/backend; do [ -f "$d/package-lock.json" ] || continue; b=$(basename "$(dirname "$d")")
  if [ ! -d "$d/node_modules" ]; then chk "backend $b: npm ci done" false; continue; fi
  chk "backend $b: exact pins (wrangler, vitest-plugin, vitest, coverage-istanbul, msw, @msw/cloudflare, typescript, aws4fetch)" t_backend "$d"
  if [ "${VERIFY_RUN_TESTS:-0}" = 1 ]; then chk "backend $b: tsc --noEmit + vitest run --coverage" t_backend_tests "$d"
  else skip "backend $b tests" "set VERIFY_RUN_TESTS=1"; fi
done
echo "----"; echo "$FAILS failed, $WARNS warnings"; [ "$FAILS" -eq 0 ] || exit 1; echo "all required checks passed"
