# Parity reference material — DO NOT SHIP

Everything under `Parity/reference/` is third-party material (© Tappable Software / Apple)
collected on 2026-11-27 for side-by-side behavioural and visual comparison only.

Rules:
- Never copy any of these files, or derivatives of them, into `Apps/`, `Extensions/`, `Packages/`
  or any build product. The build must not reference this folder.
- Stash gets its own name, icon, artwork, copy and colours. Use these only to match *behaviour,
  layout and interaction*, never to trace artwork.
- Consider adding `Parity/reference/` to `.gitignore` (or Git LFS) — it is ~107 MB.

## Contents
| Path | What | Source |
|---|---|---|
| `appstore/appstore-en1..8.jpg` | 8 Mac App Store screenshots (2880×1800) of Dropover 5.4 on macOS 27 | apps.apple.com/us/app/id1355679052 |
| `site/*.jpg, *.gif` | Feature tiles, changelog illustrations, settings screens, KB/service screenshots (93 files) | dropoverapp.com (home, /tips, /faq, /whats-new/*, /kb/*, /services/*) |
| `videos/*.mp4` | 10 short demo clips (shake, notch drop, menu bar drop, dock, clear shelf, clipboard shortcut, Finder shortcut, select shelf, terminal, content types) | dropover.s3.eu-central-1.amazonaws.com (linked from site) |
| `stills/<clip>/NN.jpg` | ~294 stills sampled from every video and animated GIF (≈12 per clip) | derived |
| `text/site/*.txt` | Plain-text dumps of every fetched page: home, FAQ, tips, 17 changelogs 4.3.0 → 5.4.0, 8 KB guides, 7 cloud-service guides, App Store listing | dropoverapp.com, apps.apple.com |
| `text/apple/*.md` | macOS 26.x and 27.0 / 27.2 / 27.3 SDK release notes | developer.apple.com |

## Most useful frames for UI comparison
- Collapsed shelf + action menu + "All Actions" submenu: `appstore/appstore-en6.jpg`
- Detail view (grid, selection, metadata, Reveal in Finder tile): `appstore/appstore-en5.jpg`, `site/articles_5_1_detail-view.gif`
- Instant Actions row below shelf: `appstore/appstore-en7.jpg`, `site/articles_5-2_instant-actions.gif`
- In-shelf action options (Copy Dropover Link form): `appstore/appstore-en8.jpg`, `site/articles_5-3_shelf-panel.gif`
- Settings → Shelf Activation: `appstore/appstore-en4.jpg`, `site/articles_5-0_settings.jpg`
- Keyboard shortcut editor: `site/articles_keyboard-shortcuts.jpg`
- Shelf settings (name, colour, pin, own space) + colour-tinted backdrop: `site/articles_5-4_colors.gif`
- Menu bar menu (pinned / recent / All Shelves / Recent Uploads): `site/articles_5-3_menu-bar.jpg`
- Recent Actions (hold ⌥): `site/articles_5-3_recent-actions.gif`
- Keep Open indicator (⇧ while dragging out): `site/articles_5_2_1-keep-open.gif`
- Folder Monitoring rules editor: `site/articles_5_0_watched_folders.jpg`
- Screenshots settings: `site/articles_5-4_screenshots_settings.jpg`
