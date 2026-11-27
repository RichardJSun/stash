# Stash

A free, source-available drag-and-drop shelf for macOS 27 "Golden Gate". It's a personal-use take on the Dropover workflow, with its own name, icon and artwork.

Status: **planning done, scaffold next.** See [`PLAN.md`](PLAN.md) and the parity checklist in [`Parity/checklist.md`](Parity/checklist.md).

## Building

- **macOS:** `xcodegen && xcodebuild` (coming in milestone 1).
- **Linux dev container:** run `bash toolchain/setup.sh` as root from the parent of the checkout, then `bash toolchain/verify.sh`. Pure Swift modules test with `swift test --build-system native`. Mac targets cross-compile through the xtool Darwin SDK, which you generate from your own Xcode `.xip`.

`Parity/reference/` holds third-party screenshots for side-by-side comparison. It is git-ignored and must never be shipped.
