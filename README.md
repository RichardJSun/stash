# Stash

A free, source-available drag-and-drop shelf for macOS 27 "Golden Gate" (runs on macOS 26 too). It's a personal-use take on the Dropover workflow, with its own name, icon and artwork.

Shake the pointer while dragging, and a shelf appears. Collect files, text, links and images on it from anywhere, then drag them all out at once. Shelves also have actions (resize, convert, PDF, ZIP, text recognition, sharing), Instant Actions while dragging, folder monitoring, built-in screenshots, and uploads to **your own** storage (S3, Cloudflare R2 and other S3-compatible services, Dropbox, Google Drive, OneDrive, Imgur). Stash runs no servers and has no analytics.

Status: milestones 1–9 of [`PLAN.md`](PLAN.md) are implemented. [`Parity/checklist.md`](Parity/checklist.md) marks what CI verifies and what still needs checking on a real Mac.

## Install

Download `Stash-vX.Y.Z.zip` from the [releases](https://github.com/RichardJSun/stash/releases), or take the `Stash-app` artifact from any green `macos` workflow run. Builds are ad-hoc signed, not notarized, so on first launch right-click Stash.app and choose **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Stash.app
```

Stash lives in the menu bar. The Quick Start guide opens on first launch, and you can reopen it from the menu bar.

### Cloud sharing setup

Settings → Cloud Sharing. Keys and tokens go to your login Keychain and are never written to settings.

- **S3 / R2 / B2 / MinIO:** choose a provider, then enter the bucket, region or endpoint, the access key ID and the secret. **Test Credentials** checks the configuration with a signed request. A public URL (for example an R2 custom domain) is used for links; otherwise links are presigned.
- **Dropbox, Google Drive, OneDrive:** register a free OAuth app with the provider, using redirect URI `http://127.0.0.1` (any port). Paste its client ID, then click **Connect…**.
- **Imgur:** paste an Imgur API client ID.
- **iCloud Drive:** needs a build signed with your own Apple ID team.

## Building

- **macOS:** install [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.0, then `xcodegen generate && xcodebuild -scheme StashApp -configuration Release build`.
- **Linux dev container:** run `bash toolchain/setup.sh` as root from the parent of the checkout, then `bash toolchain/verify.sh`.
  - The pure Swift modules test with `swift test`.
  - `scripts/darwin-build.sh` cross-compiles a universal, ad-hoc signed `Stash.app` through the xtool Darwin SDK, which you generate from your own Xcode `.xip`. That build is English-only, because string catalogs need Xcode's compiler.
- **CI:** `.github/workflows/macos.yml` builds with Xcode 27.2 and runs `Stash --self-test` on macOS 27 and macOS 26. The self-test is an in-process integration test that also captures screenshots. Pushing a `v*` tag publishes a release.

## Contributing translations

UI strings live in [`scripts/l10n/strings.tsv`](scripts/l10n/strings.tsv): English, German, Dutch, Simplified Chinese, Italian and Spanish. Edit it, then run `python3 scripts/l10n/build-catalog.py` to regenerate `Apps/Stash/Resources/Localizable.xcstrings`.

`Parity/reference/` holds third-party screenshots for side-by-side comparison. It is git-ignored and must never be shipped. The app icon is original and is drawn by `scripts/art/make_icon.py`.
