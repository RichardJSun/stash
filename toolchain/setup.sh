#!/usr/bin/env bash
# Stash dev container (Ubuntu 24.04 x86_64, root). Pinned, idempotent, non-interactive, no secrets.
set -euo pipefail
[ "$(id -u)" = 0 ] && [ "$(uname -m)" = x86_64 ] || { echo "must run as root on x86_64" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true PATH=/opt/node22/bin:/usr/local/bin:${HOME:-/root}/.cargo/bin:$PATH
TOP=$PWD; GH=https://github.com; ST=/usr/local/share/stash-setup; mkdir -p "$ST" /opt/apple /opt/xtool-beta-home
fetch() { curl -fsSL --retry 3 -o "$3" "$1"; echo "$2  $3" | sha256sum -c --quiet -; }
get() { # kind name repo asset sha256 dest: verify, unpack in a temp dir, move into place only on success
  local k=$1 n=$2 s=$5 d=$6 t; [ "$d" = - ] && d=/usr/local/bin/$n; [ -f "$ST/$n.$s" ] && [ -e "$d" ] && return 0
  t=$(mktemp -d -p /var/tmp); fetch "$GH/$3/releases/download/$4" "$s" "$t/a"; mkdir "$t/x"; mkdir -p "${d%/*}"; rm -rf "$d.new"
  case $k in img) chmod +x "$t/a"; (cd "$t/x" && "$t/a" --appimage-extract >/dev/null </dev/null); mv "$t/x/squashfs-root" "$d.new" ;;
    dir) tar -xf "$t/a" -C "$t/x"; mv "$t/x" "$d.new" ;;
    *) case $4 in *.zip) unzip -q "$t/a" -d "$t/x" ;; *.tar.*|*.tgz) tar -xf "$t/a" -C "$t/x" ;; *) cp "$t/a" "$t/x/$n" ;; esac
       install -m 0755 "$(find "$t/x" -type f -name "$n" -print -quit)" "$d.new" ;; esac
  rm -rf "$d"; mv "$d.new" "$d"; rm -rf "$t"; touch "$ST/$n.$s"; }
venv() { local d=$1 h; shift; h=$(echo "$*" | sha256sum | cut -c1-16); [ -f "$d/.ok-$h" ] && return 0
  [ -x "$d/bin/python" ] || /usr/bin/python3 -m venv "$d"; "$d/bin/pip" install -q --disable-pip-version-check "$@" </dev/null; touch "$d/.ok-$h"; }
wrap() { printf '#!/bin/sh\n%s\nexec %s "$@"\n' "$2" "$3" > "/usr/local/bin/$1"; chmod 0755 "/usr/local/bin/$1"; }
node -e 'const[a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a==22&&b>=12)?0:1)' || { echo 'need Node>=22.12' >&2; exit 1; }
P="binutils git unzip zip gnupg2 curl ca-certificates xz-utils file rsync jq make cmake pkg-config build-essential libc6-dev"
P+=" libcurl4-openssl-dev libedit2 libgcc-13-dev libpython3-dev libsqlite3-0 libstdc++-13-dev libxml2-dev libncurses-dev"
P+=" libz3-dev tzdata zlib1g-dev python3-venv python3-pip sqlite3 openssl libssl-dev libplist-dev libplist-utils libbz2-dev"
P+=" liblzma-dev liblzfse-dev lzfse hfsprogs 7zip libxml2-utils icnsutils imagemagick icc-profiles-free fonts-dejavu-core"
P+=" tesseract-ocr tesseract-ocr-eng llvm-23 lld-23"
K=/usr/share/keyrings/apt-llvm.asc; L=/etc/apt/sources.list.d/llvm-23.list
[ -s "$K" ] || curl -fsSL --retry 3 -o "$K" https://apt.llvm.org/llvm-snapshot.gpg.key
[ -f "$L" ] || echo "deb [signed-by=$K] http://apt.llvm.org/noble/ llvm-toolchain-noble-23 main" > "$L"
dpkg -s $P >/dev/null 2>&1 || { apt-get -q update; apt-get -qy install --no-install-recommends $P; }
SV=6.4.3; SP=/opt/swift-$SV; SU=https://download.swift.org/swift-$SV-release/ubuntu2404/swift-$SV-RELEASE/swift-$SV-RELEASE-ubuntu24.04.tar.gz
if ! "$SP/usr/bin/swift" --version 2>/dev/null | grep -q "swift-$SV-RELEASE"; then
  t=$(mktemp -d -p /var/tmp); export GNUPGHOME="$t/g"; mkdir -m 700 "$GNUPGHOME"
  curl -fsSL --retry 3 -o "$t/s.tgz" "$SU"; curl -fsSL --retry 3 -o "$t/s.sig" "$SU.sig"
  curl -fsSL --compressed https://www.swift.org/keys/all-keys.asc | gpg --batch -q --import
  gpg --batch -q --verify "$t/s.sig" "$t/s.tgz"; mkdir "$t/x"; tar -xzf "$t/s.tgz" -C "$t/x" --strip-components=1
  chmod -R o+r "$t/x/usr/lib/swift"; rm -rf "$SP"; mv "$t/x" "$SP"; unset GNUPGHOME; rm -rf "$t"
fi
ln -sfn "$SP" /opt/swift; printf 'export LINUX_SOURCEKIT_LIB_PATH=/opt/swift/usr/lib\n' > /etc/profile.d/stash-swift.sh
for b in swift swiftc swift-build swift-test swift-package swift-run swift-format sourcekit-lsp swift-demangle; do
  if [ -e "/opt/swift/usr/bin/$b" ]; then ln -sf "/opt/swift/usr/bin/$b" "/usr/local/bin/$b"; fi; done
LK=$ST/tools.lock; cat > "$LK" <<'EOF'
# Bootstrap copy of scripts/ci/linux/tools.lock. kind|name|repo|asset|sha256|dest (- = /usr/local/bin/name); venv|dir|pins
bin|actionlint|rhysd/actionlint|v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz|8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8|-
bin|shellcheck|koalaman/shellcheck|v0.11.0/shellcheck-v0.11.0.linux.x86_64.tar.xz|8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198|-
bin|shfmt|mvdan/sh|v3.14.1/shfmt_v3.14.1_linux_amd64|76e77641faa025814b77f153b29796b8e6fa2fca03e0c76a691608b86c7ea7bf|-
bin|act|nektos/act|v0.2.98/act_Linux_x86_64.tar.gz|d3344bd0810c04b000d2444030b08c90ab9fbf905bbe2c3e26298be00c620d65|-
bin|gh|cli/cli|v2.106.0/gh_2.106.0_linux_amd64.tar.gz|a476449fa9625413c54a3734eded62e9e480e49f421ff08e7f3b3879c059a033|-
bin|yq|mikefarah/yq|v4.54.3/yq_linux_amd64|129534601871538efe0ba4c5e62a34fb1d5f469bcb975c4fddeb467d82974973|-
bin|pinact|suzuki-shunsuke/pinact|v5.0.2/pinact_linux_amd64.tar.gz|7f003d8f51e984c2264d2009d430e3e0e87ae404a0e2dc2a9a277b0f731bf5b7|-
bin|rcodesign|indygreg/apple-platform-rs|apple-codesign%2F0.29.0/apple-codesign-0.29.0-x86_64-unknown-linux-musl.tar.gz|dbe85cedd8ee4217b64e9a0e4c2aef92ab8bcaaa41f20bde99781ff02e600002|-
bin|ldid|ProcursusTeam/ldid|v2.1.5-procursus8/ldid_linux_x86_64|d7d8c8b06ec913b2778e3e2e0306b5383e83fafe994a3f8acf25f4a525e2a9e9|-
bin|versitygw|versity/versitygw|v1.11.0/versitygw_v1.11.0_Linux_x86_64.tar.gz|1f075c9dc92fef232f5b3c7465711ddc5e1b062b2b6df4a3bd246a4be5b35b52|-
bin|swiftlint|realm/SwiftLint|0.65.1/swiftlint_linux_amd64.zip|caeed6f4a679c35539ffaf124f6c4ab4a8416917f7d8796279dc52b74026059d|/opt/swiftlint/0.65.1/swiftlint
bin|swiftlint-static|realm/SwiftLint|0.65.1/swiftlint_linux_amd64.zip|caeed6f4a679c35539ffaf124f6c4ab4a8416917f7d8796279dc52b74026059d|/opt/swiftlint/0.65.1/swiftlint-static
bin|xcbeautify|cpisciotta/xcbeautify|3.2.1/xcbeautify-3.2.1-x86_64-unknown-linux-gnu.tar.xz|5302e480b01910fcda9071fcc5a64f0a7fce904965834a1e9ed065bc9638bfe9|/opt/xcbeautify-3.2.1/xcbeautify
img|xtool-1.24.0|xtool-org/xtool|1.24.0/xtool-x86_64.AppImage|dbfd9d7216f077c84c171b688c4173c37c23ca76bf7fd185d1a9ae8a53dab59f|/opt/xtool-1.24.0
img|xtool-2.0.0-beta.2|xtool-org/xtool|2.0.0-beta.2/xtool-x86_64.AppImage|512fce299d48b0c59e7bd32787a07ecd018d61a529ed17757b9019d709a667fd|/opt/xtool-2.0.0-beta.2
dir|sparkle-2.10.1|sparkle-project/Sparkle|2.10.1/Sparkle-2.10.1.tar.xz|1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27|/opt/sparkle/2.10.1
venv|/opt/stash-release-venv|cryptography==50.0.2 ds-store==1.3.4 mac-alias==2.2.4
venv|/opt/ci-pytools|yamllint==1.38.0 pre-commit==4.7.0 check-jsonschema==0.39.0 pbxproj==4.3.3 zizmor==1.33.1
venv|/opt/stash-ref/venv|Pillow==13.0.0 numpy==2.5.5 scikit-image==0.26.0 opencv-python-headless==5.1.0.95 imagehash==4.3.2 pytesseract==0.3.13 yt-dlp[default]==2026.11.23
EOF
R=$(ls "$TOP"/*/scripts/ci/linux/tools.lock 2>/dev/null | head -1 || true)
if [ -n "$R" ] && ! cmp -s "$R" "$LK"; then echo "WARN: using $R (differs from bootstrap copy)" >&2; LK=$R; fi
while IFS='|' read -r -u 3 k n r a s d; do case $k in ''|\#*) ;; venv) read -ra V <<<"$r"; venv "$n" "${V[@]}" ;;
  *) get "$k" "$n" "$r" "$a" "$s" "$d" ;; esac; done 3< "$LK"
wrap swiftlint 'export LINUX_SOURCEKIT_LIB_PATH=${LINUX_SOURCEKIT_LIB_PATH:-/opt/swift/usr/lib}' /opt/swiftlint/0.65.1/swiftlint
ln -sf /opt/swiftlint/0.65.1/swiftlint-static /usr/local/bin/swiftlint-static
wrap xcbeautify 'export LD_LIBRARY_PATH=/opt/swift/usr/lib/swift/linux${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}' /opt/xcbeautify-3.2.1/xcbeautify
wrap xtool : /opt/xtool-1.24.0/AppRun
# xtool 1.24.0's SDK bundles LLD 21 ("does not support linking for platform macOS"); toolset to link with LLD 23 instead
mkdir -p /opt/lld23/bin; ln -sf /usr/bin/ld64.lld-23 /opt/lld23/bin/ld64.lld
printf '{"schemaVersion":"1.0","linker":{"path":"/opt/lld23/bin/ld64.lld"}}\n' > /opt/lld23/toolset.json
wrap xtool-beta 'export HOME=/opt/xtool-beta-home; unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME' /opt/xtool-2.0.0-beta.2/AppRun
for b in yamllint pre-commit check-jsonschema zizmor; do ln -sf "/opt/ci-pytools/bin/$b" "/usr/local/bin/$b"; done
ln -sf /opt/stash-ref/venv/bin/yt-dlp /usr/local/bin/yt-dlp
grep -qs -- '--js-runtimes' /etc/yt-dlp.conf || echo '--js-runtimes node:/opt/node22/bin/node' >> /etc/yt-dlp.conf
if ! xcodegen --version 2>/dev/null | grep -q 2.49.0; then XG=/usr/local/src/XcodeGen; rm -rf "$XG"
  git clone -q --depth 1 --branch 2.49.0 https://github.com/yonaskolb/XcodeGen "$XG"; (cd "$XG" && make install PREFIX=/usr/local); fi
# XcodeGen aborts "Couldn't find current username" when $USER is unset (cloud containers); libexec keeps ../share presets path
if file /usr/local/bin/xcodegen | grep -q ELF; then mkdir -p /usr/local/libexec; mv -f /usr/local/bin/xcodegen /usr/local/libexec/; fi
wrap xcodegen 'export USER=${USER:-$(id -un)}' /usr/local/libexec/xcodegen
LDH=e18579b391950589b9ed16ee630c54ce4319bb29; S=/usr/local/src/libdmg-hfsplus
if [ "$(cat "$ST/libdmg-hfsplus.rev" 2>/dev/null)" != "$LDH" ] || [ ! -x /usr/local/bin/hdutil ]; then
  rm -rf "$S"; git clone -q https://github.com/mozilla/libdmg-hfsplus "$S"; git -C "$S" checkout -q "$LDH"
  cmake -S "$S" -B "$S/build" -DCMAKE_BUILD_TYPE=Release >/dev/null; cmake --build "$S/build" -j"$(nproc)" >/dev/null
  cmake --install "$S/build" --prefix /usr/local >/dev/null; echo "$LDH" > "$ST/libdmg-hfsplus.rev"; fi
NW=/opt/stash-ref/node; mkdir -p "$NW"
if [ ! -x "$NW/node_modules/.bin/odiff" ]; then (cd "$NW" && { [ -f package.json ] || npm init -y >/dev/null; } \
  && npm install -s --no-audit --no-fund --save-exact odiff-bin@4.5.0 pixelmatch@8.0.0 pngjs@7.0.0); fi
for b in odiff pixelmatch; do wrap $b 'export PATH=/opt/node22/bin:$PATH' "$NW/node_modules/.bin/$b"; done
PWG=; for r in "$(npm root -g)" /opt/node22/lib/node_modules /usr/local/lib/node_modules /usr/lib/node_modules; do
  if [ -f "$r/playwright/package.json" ]; then PWG=$r/playwright; break; fi; done
if [ -z "$PWG" ]; then echo "WARN: preinstalled Playwright not found; not reinstalling (parity web captures disabled)" >&2
elif [ ! -e "$NW/node_modules/playwright" ]; then ln -s "$PWG" "$NW/node_modules/playwright"; fi
if ! command -v dssim >/dev/null; then { command -v rustup >/dev/null && rustup toolchain install 1.97.0 --profile minimal >/dev/null \
  && cargo +1.97.0 install -q --locked dssim@3.5.1 --root /usr/local; } || echo "WARN: dssim not built (optional)" >&2; fi
for d in "$TOP"/*/backend; do [ -f "$d/package-lock.json" ] || continue
  [ "$d/node_modules/.package-lock.json" -nt "$d/package-lock.json" ] || (cd "$d" && npm ci --no-audit --no-fund); done
echo "stash setup complete"
