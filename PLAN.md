# Plan v2: Stash, a Dropover-parity shelf app for macOS 27 "Golden Gate"

Status: **awaiting approval. No code has been written.**
Changes from v1 are marked **[new]**, **[changed]** or **[removed]**.

---

## 0. Research summary (Step 1, done 2026-11-27)

**Sources fetched:**
- The dropoverapp.com home, FAQ, tips and TestFlight pages.
- 17 changelogs, from 4.3.0 to 5.4.0 (5.3.1 is folded into the 5.3.0 page).
- 8 KB guides.
- 7 cloud-service guides.
- The Mac App Store listing.
- Apple's release notes for macOS 26.0–26.6, 27.0, 27.2 and 27.3 beta 2, plus the API docs for `NSPasteboard`, `NSView`, `NSGlassEffectView` and `NSMenuItem`.

**Saved to `Parity/reference/` (107 MB, never shipped; see its README):**
- 8 App Store screenshots (2880×1800).
- 93 site images and GIFs.
- 10 demo videos.
- About 294 stills taken from them.
- Text dumps of every page.

**Baseline:** Dropover 5.4.0 (Nov 2026). It is sold only on the App Store, so it is sandboxed. It requires macOS 13+. It has a 14-day trial, then a 3-second delay unless you buy Pro ($7.99, one-time). It ships in 6 languages.

**Parity scope:** `Parity/checklist.md` has grown from 9 rows to **about 150 IDs in 17 groups (A–Q)**. Features that v1 was missing:
- Drop on the notch.
- Drop on the menu bar icon.
- Command Bar (⌘K).
- Recent Actions (hold ⌥).
- Custom Actions.
- Custom Scripts (shell/Automator).
- Redact Text.
- Stitching PDFs and images.
- PDF password protection.
- Batch rename.
- Sort By.
- Folder browsing in the detail view.
- File metadata.
- Ignored apps.
- Snap, retraction and keep-in-own-Space.
- Color labels with a tinted backdrop.
- The ⇧ Keep Open indicator.
- ⌥-click to clear a shelf.
- Built-in screenshot capture and screenshot-folder observation.
- Folder-monitoring rules with AND/OR and a delay.
- A Recent Shelves desktop widget.
- Alfred/Raycast extensions and an `open -a` CLI.
- Intelligent Shelf Naming (on-device model on macOS 27).
- A Quick Start guide.
- Opting out of online features.
- Upload history with delete and revoke.
- Email recipients for cloud shares.
- S3-compatible providers with custom domains.

**macOS 27 findings that change the plan:**

| Topic | Finding (source) | Plan impact |
|---|---|---|
| Drag-out API | **No** `beginDraggingSession(items:gesture:source:)` exists. `NSView` only has `beginDraggingSession(with:event:source:)`. 27.0 fixed a wrong `draggingFrame` when enumerating items in `draggingSession(_:willBeginAt:)`. | **[removed]** the "new API on 27 / classic API on 26" split. One code path on both versions. |
| File promises | 27.0: `NSFilePromiseReceiver.receivePromisedFiles…` **throws and terminates** if it is called outside `prepare`/`perform`/`concludeDragOperation`. | **[new]** DropIntake must start promise reception synchronously inside `performDragOperation`, including for Instant Actions and the notch/menu-bar drop targets. A CI test asserts this. |
| SwiftUI List drops | SDK 27: `List` accepts compatible drops into reorderable content even without `.reorderableItem`, and `.dropDestination` on rows now fires. | The detail view uses **AppKit `NSCollectionView`** for grid and list, so this change cannot affect reordering. SwiftUI is used only inside cells and forms. |
| Menu images | SDK 27 hides symbol **and** non-symbol menu-item images by default. `NSMenuItem.preferredImageVisibility` is new in 27.0. | Dropover's shelf menu shows an icon on every row. **[new]** We set `preferredImageVisibility = .visible` on the shelf action menu on 27. On 26 the images show by default. |
| Pasteboard privacy | `NSPasteboard.AccessBehavior` (macOS 15.4+): only the **General** pasteboard prompts on programmatic reads, and every other pasteboard (including `.drag`) is always allowed. A read that is user-originated and paste-related is always allowed. 27.2 removed the `EnablePasteboardPrivacyDeveloperPreview` default, so assume enforcement. `detect…` APIs read without alerting. | Shake detection can read `NSPasteboard(name: .drag)` freely, so v1's "types only" rule is relaxed. **⌥⇧A (clipboard shelf from a global hotkey) is not paste-related, so it can trigger the system alert.** Onboarding checks `accessBehavior` and explains the "Always Allow" choice. ⌘V inside a shelf is paste-related and never prompts. The CI test now checks that the General pasteboard is never read at idle. |
| Accessibility permission | 27.3 b2 splits "Device Control and Data Access" into *System & App Protection Override* and *Accessibility*, adds an "ask every time" option and adds a control indicator. | **[new]** Design rule: **Stash never needs Accessibility.** It uses Carbon `RegisterEventHotKey` for global shortcuts, a global *mouse* monitor for shake (no permission needed), and `NSEvent.modifierFlags` polling for the modifier trigger. This keeps us out of the new consent flow. |
| Cross-team containers | 27.0: reading other teams' app/group containers is denied by default. | Extensions and widgets use only **our** App Group. Folder Monitoring documents the limitation. |
| Liquid Glass | `NSGlassEffectView` (26.0+) has `style`, `cornerRadius`, **`tintColor`** and `effectIsInteractive`. SwiftUI 27 adds `GeometryProxy.concentricCornerRadii`. 26.4 fixed glass backdrops not updating in inactive non-opaque windows, which matters for non-activating panels. | Shelf color tint (Dropover 5.4) maps to `tintColor`. Corners come from `concentricCornerRadii` or the system radius. **Unverified:** v1's "clear↔tinted transparency slider" is not in any release notes. The test matrix covers the Clear/Tinted appearance setting plus Reduce Transparency, and we confirm the exact control on a macOS 27 runner. |
| Foundation Models | Shipping in the 27 SDK (on-device `LanguageModelSession`). | **[new]** Intelligent Shelf Naming (M4) uses only metadata, with an availability check. On 26 the feature is skipped. |
| Screen capture | Dropover 5.4 captures screenshots and needs Screen & System Audio Recording permission. | **[new]** A ScreenCaptureKit module with its own permission onboarding. |
| StoreKit | 27 adds volume-purchase `assigned` ownership. | Only matters if we keep Pro/trial (see decision D3). |

---

## 1. Platform targets [changed]
- Deployment target macOS 26.0, built with the macOS 27 SDK (Xcode 27). macOS 27 is the primary test target.
- CI: GitHub Actions `xcode-27` (arm64, macOS 27) is authoritative. A `macos-26` job covers back-compat.
- **Single drag-out path**: `beginDraggingSession(with:event:source:)` plus `NSDraggingSource`. The source returns `.move`/`.copy` according to the ⌥/⌘/⇧ semantics (F2–F5).
- Pasteboard: follows the table above. `PasteboardReading` exposes `readGeneral(reason: .userPaste | .userCommand)`, and calling it without a reason fails to compile.
- No Accessibility permission (see above). Screen Recording is requested only when the user enables screenshots.
- Menus: a `ShelfMenuBuilder` sets `preferredImageVisibility` on 27 behind `if #available(macOS 27, *)`.

## 2. Linux-first toolchain [changed: Theos dropped]
**Theos is removed.** On Linux hosts it only targets iphone, linux and native, and it is stuck on Swift 5.8. It can't build macOS apps.

The Linux→Darwin path is:
- **Swift 6.4.3** from swift.org, with its GPG signature checked.
- The **xtool 1.24.0** darwin Swift SDK, generated from **your own Xcode 27 `.xip`** with `xtool sdk install /opt/apple/Xcode.xip`. We never download an SDK from a mirror.
- **LLVM 23** `ld64.lld` and `llvm-lipo`, which build arm64 and x86_64 and merge them into a universal binary.
- SwiftPM with **`--build-system native`** everywhere, because Swift 6.4 defaults to swiftbuild.

The Apple SDK licence ties use to Apple hardware, so you must accept this (decision D1). CI on macOS runners stays the authoritative build. XcodeGen generates the `.xcodeproj` that CI uses.

**Installed and verified in this container:** `toolchain/setup.sh` (96 lines, pinned, sha256-checked, idempotent, no secrets; ready to paste as the environment's setup script) plus `toolchain/verify.sh`. Result: **every required check passed, 0 failures.** Two checks SKIP until the Xcode `.xip` is supplied.

| Area | Tools (pinned) | Status |
|---|---|---|
| Swift | Swift 6.4.3, swift-format, sourcekit-lsp, llvm-cov/profdata, SwiftLint 0.65.1 | PASS |
| Darwin cross-compile | xtool 1.24.0 (+2.0.0-beta.2), LLVM 23 ld64.lld / llvm-lipo / llvm-otool | tools PASS; **SDK link test SKIP: needs Xcode.xip** |
| Project and CI | XcodeGen 2.49.0, actionlint, act, gh, yq, pinact, zizmor, yamllint, pre-commit, check-jsonschema, pbxproj, shellcheck, shfmt, xcbeautify | PASS (XcodeGen needed a fix, below) |
| Sign, package, update | rcodesign 0.29.0 (sign, notarize, staple), ldid, libdmg-hfsplus + hfsprogs + 7z (DMG round trip), plistutil, png2icns, Sparkle 2.10.1 + Ed25519 appcast venv | PASS |
| Cloud backend | Node 22, versitygw 1.11.0 (local S3 for provider tests). Wrangler, vitest and msw pins install with the backend's lockfile | PASS (backend checks begin once `backend/` exists) |
| Parity / visual diff | ImageMagick + sRGB ICC, ffmpeg, odiff, pixelmatch, dssim, Pillow, numpy, scikit-image, OpenCV, imagehash, tesseract + pytesseract, Playwright, yt-dlp | PASS |

**Xcode 27.2 SDK installed (2026-11-27).** The Darwin cross-compile check now passes: a SwiftUI and `@Observable` app links for arm64 and x86_64 and merges into a universal binary. Linux builds of the Mac app need three flags, which `scripts/darwin-build.sh` will wrap:
- `--disable-get-task-allow-entitlement` (otherwise SwiftPM calls `codesign`, which Linux doesn't have).
- `--toolset /opt/lld23/toolset.json`, so it links with LLD 23. xtool's bundled LLD 21 warns that it doesn't support macOS.
- `-Xlinker -platform_version macos 26.0 27.2`. Without this the binary records SDK 26.0, and macOS would not enable the SDK-27 behaviour.

Fix made during verification: XcodeGen aborted with "Couldn't find current username" because this container doesn't set `$USER`. `setup.sh` now installs a small wrapper that sets `USER` to the current user name when it's missing. That was the only change to the spec; every pin, URL and checksum was correct.

- No Logos: public APIs only.
- Signing and packaging: `rcodesign` (Developer ID and notarization), `ldid` (ad-hoc), `libdmg-hfsplus` (DMG), and Sparkle for updates outside the App Store.
- Every AppKit touchpoint sits behind a protocol in StashCore. The set now includes **`ScreenCapturing`, `LanguageModelNaming`, `ScriptRunning` and `HotKeyRegistering`**.
- Testable on Linux:
  - Models and the ShakeDetector, run against replayed mouse traces.
  - Action logic, including rename formats, rule evaluation for folder monitoring, sort and the S3 path templates.
  - Upload providers against a mock URLProtocol.
  - The Worker backend.
  - Pasteboard parsing against fake pasteboards.
  - Folder-rule evaluation.
  - The SigV4 signer, with AWS test vectors.

## 3. Repository layout [changed]
The layout is v1's, with these changes:
- **[removed]** The Theos `Makefile`, `layout/` and the `theos/` submodule.
- **[new]** The root `Package.swift` (SwiftPM, native build system) is the Linux build entry point. `project.yml` (XcodeGen) is used for CI and release.
- **[new]** `toolchain/setup.sh` and `toolchain/verify.sh` (done). `scripts/ci/linux/tools.lock` is the copy of the tool pins kept in the repo; `verify.sh` checks it matches the copy in `setup.sh`.
- `Packages/StashKit/Sources/`:
  - **DropIntake** gets a `PromiseReceptionGuard`, which enforces the 27 timing rule, and adds Mail message and webloc readers.
  - **ShelfUI** is split into `ShelfChrome` (glass panel, stack, title button, chevron, grabber, status-below-shelf), `ShelfDetail` (NSCollectionView grid/list, folder browsing, sort), `ShelfForms` (in-shelf action options) and `CommandBar`.
  - **Actions/Builtin** adds Compress, RemoveMetadata, Stitch (images and PDF), CreatePDF, ProtectPDF, RedactText (Vision), SetDesktopPicture, GetInfo, CopyTextContent, BatchRename, AddToPhotos and OpenWith.
  - **Actions/Custom** adds `CustomAction` (preset parameters) and `CustomScript` (`NSUserUnixTask` and Automator from the Application Scripts directory, with logs and a test runner).
  - **InstantActions** is now its own module (the bolt below the shelf, the row with 4–9 actions, and the preview inside the shelf).
  - **Screenshots** is new: ScreenCaptureKit capture plus Screenshots Observation.
  - **FolderWatch** adds a rules engine (AND/OR), a delay/batching option and nested folders.
  - **ShelfNaming** is new: Foundation Models on 27 with heuristic titles as the fallback.
  - ~~**Commerce**~~ dropped (free app).
  - **Integrations** adds `open -a` argument handling, the Alfred workflow and the Raycast extension (in `Integrations/External/`).
- `Extensions/`: ShareExtension, ControlWidgets (5 controls), **RecentShelvesWidget (S/M/L)** and FinderSync (an optional extra that Dropover lacks).
- ~~`Server/worker/`~~ removed (no cloud hosting).
- `Parity/`: `reference/` (done), `captures/` and `checklist.md` (done). This plan sits at the repo root as `PLAN.md`.

The dependency direction is unchanged.

## 4. Parity checklist
See **`Parity/checklist.md`**: groups A–Q with about 150 IDs, each with a test type (L/U/S/M). That file is the done condition.

## 5. Milestones [changed, 7 → 9]
1. **Scaffold.** Both build paths work and both CI workflows are green. A menu bar app shows an empty glass panel on 27. Hotkeys work without Accessibility.
2. **Core loop.** Intake of every content type (E1–E3), the stack, drag-out semantics (F1–F7), the promise-timing guard and the detail view (E4–E15).
3. **Triggers and windowing.** A1–A9, B1–B6, C1–C11, D1–D17, recent and pinned shelves (M1–M3, M5–M6) and the menu bar (L1–L4).
4. **Actions.** The full action menu (G1–G8, G15), in-shelf forms (G9–G10), Command Bar and Recent Actions (G11–G12), and Clipboard (J).
5. **Instant Actions, Custom Actions and Custom Scripts.** H1–H6, G13 and G14.
6. **Integrations.** Share extension, Services, App Intents/Spotlight, Control Center, desktop widget, CLI, Alfred/Raycast and adding-files behavior (N1–N9).
7. **Folder Monitoring and Screenshots.** K1–K5.
8. **Cloud sharing (no hosting).** Bring-your-own storage, S3-compatible first (R2 etc., I6), then iCloud Drive, Imgur, Dropbox, Google Drive, OneDrive (I2–I10). The built-in Stash Cloud and its Worker (I1) are ➖ out of scope.
9. **Settings, onboarding and polish.** Settings (O), lifecycle (P1, P2, P4; no commerce), Intelligent Naming (M4), localization, the macOS 27 polish pass (Q1–Q7), the screenshot parity review, and an ad-hoc-signed build (a zip or unsigned DMG from CI releases). No notarization.

**Status (2026-11-27): milestones 1–9 are implemented and merged to `main`.** 131 checklist rows are ✅ in CI,
3 are ➖ by decision, and 3 remain for the owner's Mac or sign-off (I2 iCloud Drive, N4 Control Center
controls, N5 desktop widget); see the checklist's status summary.
Verification ended up as an in-process self-test (`Stash --self-test`, run by `scripts/ci/self-test.sh` on both
runners) instead of XCUITest. It drives the real panels, menus and forms without Accessibility permission. Real
pointer and keyboard input comes from `scripts/ci/drive.swift`, which the runner's shell is allowed to run, and a
second pass turns on Reduce Transparency and Increase Contrast.

## 6. Verification (unchanged, plus additions)
- Linux, on every change:
  - `swift test --build-system native` for the pure modules.
  - Once the Xcode SDK is installed, `swift build --swift-sdk {arm64,x86_64}-apple-macosx` plus `llvm-lipo`.
  - `actionlint` and `swiftlint` on every change.
  - Run `bash toolchain/verify.sh` after any change to the environment.
- CI, on every push: `xcodegen && xcodebuild test` on xcode-27 and macos-26. This runs the unit tests, the XCUITest parity scenarios, the screenshot captures in `Parity/captures/` and these privacy tests:
  - **(a)** no General-pasteboard read at idle,
  - **(b)** no Accessibility prompt is ever triggered,
  - **(c)** promise reception happens only inside the drag callbacks.
- Done means every checklist row is ✅ (or ➖ with the user's sign-off) on macOS 27, and the user has accepted the side-by-side captures.

## 7. Decisions and blockers for the user

**Decided (2026-11-27):**
- **Free, personal use, source available.** No trial, Pro unlock or StoreKit: P3 is ➖ and the Commerce module is dropped. Pro-only Dropover features (email recipients, larger quota) come free or are dropped along with Stash Cloud.
- **No hosted service (not a SaaS).** Stash Cloud and our own Worker (I1) are ➖. Instead, users can **bring their own storage**: the S3-compatible provider (I6) is a first-class option, covering Cloudflare R2, B2, Wasabi and the rest. It supports an endpoint, a custom domain (e.g. an R2 public bucket domain), presigned links with expiry, path templates and delete-from-history. `Server/worker/` is removed. Third-party providers stay in scope.
- **No signing or notarization for now.** Builds are ad-hoc signed. D7 (Developer ID / API key), D9 (Sparkle key) and D10 (Cloudflare secrets) are no longer needed. Sparkle updates are dropped; you rebuild from source or download the CI artifact.
- **Repo is public**, because the source is available. Public repos get GitHub-hosted macOS runners free, so CI minutes stop being a concern.

**Still open:**
- ~~**D1 / D1a – Xcode SDK.**~~ **Resolved:** Xcode 27.2 `.xip` downloaded from Apple with the owner's session; the xtool SDK is installed and `scripts/darwin-build.sh` cross-builds the app.
- ~~**D2 – GitHub repo.**~~ **Resolved:** `RichardJSun/stash` (public).
- ~~**D2a – XcodeGen version.**~~ **Resolved:** pinned 2.49.0 by sha in CI.
- **D8 – Signing risk for extensions.** With ad-hoc signing, widgets, Control Center controls and the Share extension might not load or share an App Group. A free Apple ID *Personal Team* certificate in Xcode on a Mac would fix that for personal use, and would cost nothing. I'll find out which features actually break on the CI runner and report back before asking you for anything.
- ~~**D4 – Sandbox.**~~ **Decided (owner, milestone 2): the main app is not sandboxed.** Rename, Move to/Copy to, folder monitoring and custom scripts need direct access next to the user's files, and with no App Store release the sandbox would only add bookmark plumbing. Extensions (Share, widgets, Control Center) stay sandboxed and talk to the app through its URL scheme.
- ~~**D6 – Alfred/Raycast and extra languages.**~~ **Done as part of parity:** both integrations ship in the app bundle, and all six Dropover languages are in the string catalog.
- **OAuth apps for Dropbox, Google Drive and OneDrive.** Each needs a registered client ID. For personal use you would register your own (free) and enter the IDs in Settings, so none get committed to the public repo.

**Getting the Xcode SDK (D1a):**
- Apple only serves the `.xip` to a signed-in Apple ID (an `ADCDownloadAuth` session cookie). xtool can't download it, and I won't use third-party mirrors.
- Workable routes, in order of preference:
  1. **Skip it.** Build and test Darwin code on the free macOS runners. Linux handles the pure-Swift modules and linting.
  2. **Download it yourself, then share a link.** Download the `.xip` with your Apple ID on any computer, upload it to cloud storage (Google Drive, Dropbox, iCloud), and send me a share link. I fetch it here with curl.
  3. **Build the SDK on the runner, in a private repo.** A one-off workflow on the `xcode-27` runner runs `xtool sdk build /Applications/Xcode_27.app` and uploads the result as an artifact, which I download. This has to be a *private* repo: an artifact on a public repo would amount to redistributing Apple's SDK. It also takes the SDK from GitHub's licensed Xcode, which is a licence grey area, so I'd rather use option 1 or 2.

