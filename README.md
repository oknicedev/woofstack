# WoofStack

**Sit. Stay. Sorted.** · [woofstack.oknice.dev](https://woofstack.oknice.dev) · An OK, nice! app. WoofStack sniffs out every screenshot on your Mac,
reads it, gives it a real name, tags it and fetches it into one tidy, searchable library.
Everything happens on-device with Apple Vision. Your screenshots never leave the Mac; the only
network request is a check for a new version on GitHub.

## What it does

- **Finds screenshots everywhere:** the macOS screenshot marker, default names in 40+ languages,
  CleanShot/Shottr/Xnapper/Snagit names, iPhone screenshots (screen size + no camera data), Spotlight.
- **Reads them:** full OCR, scene labels, QR codes, links, language.
- **Knows what they are:** Code, Terminal, Errors, Tickets (Jira/YouTrack/Linear keys), Chats, Email,
  Social, Web, Receipts, Shopping, Maps, Design, App UI, Documents, Spreadsheets, Calendar,
  Meetings, Video, Settings, Images.
- **Knows where they came from:** the app in front when you took it, or the app name in the menu bar
  of full-screen captures.
- **Names them:** `Screenshot 2026-12-05 at 14.32.10.png` → `2026-12-05 Xcode – Build Failed.png`
  (pattern editable: `{date} {time} {app} {title} {kind} {original}`…).
- **Files them:** into `~/Pictures/Screenshots`, by month, kind, app or flat. Finder tags too.
- **Flags sensitive ones:** passwords, API keys, card numbers (Luhn), IBANs, ID numbers.
- **Finds duplicates:** difference hash + text comparison.
- **Search that understands you:** `receipts last week`, `app:slack`, `kind:error`, `has:link`,
  `has:qr`, `is:fav`, `#taxes`, `"exact phrase"`. Matches light up inside the images.
- **Quick Find (⇧⌘2) from anywhere:** type, Return copies the screenshot, paste it wherever you are.
- **Color picker (⌥⌘C):** the eyedropper in the menu bar window or toolbar shows the system loupe;
  click any pixel and its hex (`#3A7BD5`, sRGB) is on the clipboard.
- **Everything is undoable** (⌘Z). Nothing is deleted unless you ask, and then it goes to the Trash.

## Install

Download **WoofStack.dmg** from the [latest release](https://github.com/oknicedev/woofstack/releases/latest)
and drag WoofStack to Applications. The build isn't notarized, so macOS asks once: click **Done**, then
**System Settings → Privacy & Security → Open Anyway**. Or skip that dialog with one Terminal line, which
downloads the latest release, checks its checksum and signature, and installs it ([read the script](https://woofstack.oknice.dev/install.sh)):

```bash
curl -fsSL https://woofstack.oknice.dev/install.sh | bash
```

After that WoofStack updates itself: it checks GitHub Releases at launch and every 12 hours, shows a red
dot on the menu bar icon when a new version is out, and **Install & Restart** downloads it, verifies the
SHA-256, bundle id and code signature, swaps the app and relaunches.

## Website

`site/` is the landing page at [woofstack.oknice.dev](https://woofstack.oknice.dev), with a playable demo and the
Terminal installer. See [site/README.md](site/README.md).

## Build & run

```bash
scripts/build-app.sh            # build/WoofStack.app
scripts/build-app.sh --install  # copy to /Applications and launch
```

## Releasing

```bash
scripts/publish.sh 1.1                # bump, build, commit, tag and publish a GitHub release
scripts/publish.sh 1.1 notes/1.1.md   # with your own release notes
```

`scripts/release.sh` builds the universal app, the DMG and the in-app update (`WoofStack.app.zip` +
`.sha256`) into `dist/`. Builds are ad-hoc signed unless `SIGN_IDENTITY` is set (see
`scripts/signing.local.example`); keep the same signer across releases or the updater refuses them.

## Command line

```bash
WoofStack --analyze <images…>   # print kind, app, title, tags, links and the new name
WoofStack --bench               # time the hot paths against your real library (no UI)
WoofStack --perf                # run the app with performance logging
```

## Measuring performance

Turn logging on with `--perf`, `WOOFSTACK_PERF=1`, or
`defaults write dev.oknice.woofstack debugPerf -bool YES`. Every 2 s it writes a summary to
stderr and `~/Library/Logs/WoofStack/perf.log`:

- timings (count, avg, max, total) for publish, recompute, insert, analysis and thumbnails
- how often key view bodies ran (`GridView.body`, `Sidebar.body`)
- `⚠️ main thread stalled N ms` for every main-thread hang over 50 ms
- `🖱 scroll` after each real scroll: fps, dropped frames, worst frame

Scroll benchmark: the app scrolls a column by itself for 6 s and logs fps, dropped frames, p95
and worst frame time, and how busy the main thread was (busy → app code; idle → rendering).

```bash
build/WoofStack.app/Contents/MacOS/WoofStack --perf --scrolltest grid   # or sidebar, inspector
swift scripts/scrolltest.swift inspector                                # in a running --perf instance
swift scripts/clicktest.swift            # click, double-click and right-click a grid cell; logs who got them
swift scripts/clicktest.swift snapshot   # saves the window as drawn to ~/Library/Logs/WoofStack/window.png
```

Pair it with `sample <pid> 4` for a profile. Things it has caught: a flow layout re-laying out
every item per frame (sticky headers), Auto Layout self-sizing of cells, per-cell tooltips and
tracking areas, selectable text (cursor rects), image shadows, and `NSCursor.set` per frame,
which is very slow with custom Accessibility pointers (see `UI/CursorGuard.swift`).

Wrap new code in `Perf.measure("name") { … }` or `Perf.tick("name")`. Signposts are always on, so
Instruments → Points of Interest shows the same intervals.

## Layout

- `Engine/`: `Detector` (is it a screenshot?), `Analyzer` (Vision), `Classifier` (kind, app, title,
  sensitive, tags), `AppCatalog`, `Organizer` (naming + moving), `Watcher` (FSEvents)
- `Store/`: `Database` (SQLite), `Library` (state + indexing + undo), `Search`, `Thumbnails`
- `UI/`: main window, inspector, preview, Quick Find, toast, menu bar, settings, onboarding, brand kit
