# LocalShot

A free, open-source, native macOS screenshot tool with annotation — in the spirit of CleanShot X and Shottr.

Built with Swift + AppKit. No Electron, no WebViews. Menu bar app, no Dock icon, ~1 MB binary.

![Swift](https://img.shields.io/badge/Swift-5.9%2B-orange.svg)
![macOS](https://img.shields.io/badge/macOS-13%2B-blue.svg)
![License](https://img.shields.io/badge/license-MIT-green.svg)

---

## Features

- **Capture** — full screen or drag-to-select area, with a crosshair overlay and live pixel dimensions
- **Quick overlay**: a floating thumbnail appears after every capture with one-click **Copy / Annotate / Save**. **Save** writes a PNG to your Desktop. You can drag the thumbnail into another app. The thumbnail closes after 5 seconds without the pointer on it, and that discards the capture
- **Unsaved work**: the app asks before a close, a quit or a new capture in the editor discards unsaved annotations. After a failed save, the thumbnail stays until you act on it
- **Annotation editor** — rectangles, ellipses, arrows, lines, text, freehand, highlight, pixel-blur (real pixel sampling, not a generic mosaic), and numbered counter badges
- **Keyboard-first** — every tool has a single-key shortcut; capture hotkeys work while any other app is focused
- **Multi-monitor aware** — capture, selection, and overlay all follow the screen your cursor is on
- **Menu bar only** — lives in the status bar, no Dock icon, no window unless you want one

## Install

LocalShot needs a Mac with Apple silicon and macOS 13 or later.

1. Download the DMG from the [latest release](https://github.com/1shanpanta/localshot/releases/latest).
2. Open the DMG and drag LocalShot to the Applications folder.
3. Open LocalShot. Its icon is in the menu bar.

The app is signed with a Developer ID and notarized by Apple.

### Install from source

You need Xcode or its Command Line Tools. Download or clone the repository. Then run this in its folder:

```bash
swift build -c release &&
SIGN_IDENTITY=- bash scripts/bundle-app.sh &&
mkdir -p ~/Applications &&
rsync -a --delete LocalShot.app/ ~/Applications/LocalShot.app/ &&
open ~/Applications/LocalShot.app
```

`SIGN_IDENTITY=-` signs the app ad-hoc, so you need no certificate. With an ad-hoc signature, macOS asks for permission again after each rebuild. To keep the permission, [sign with your own identity](#signing).

The app lives in your menu bar (viewfinder icon).

Install path is `~/Applications/` (your user Applications directory) rather than `/Applications/` so no admin password is needed on every rebuild. `rsync` (rather than `cp -r`) overwrites the bundle in place so the directory inode is preserved across rebuilds. If you also sign with the same identity each time, macOS keeps the Screen Recording permission when you reinstall.

## First-launch permissions

LocalShot needs one TCC permission. The prompt appears automatically on first launch:

| Permission | Why |
|---|---|
| **Screen Recording** | To capture pixels outside our own windows. |

Turn on LocalShot in **System Settings → Privacy & Security → Screen & System Audio Recording** (**Screen Recording** on macOS 13 and 14). Then quit LocalShot and open it again.

On macOS 15 and later, macOS can ask one more question, also when the switch is on. It asks if LocalShot can bypass the private window picker and access your screen and audio. LocalShot reads the screen directly and does not use that picker. Allow the access to keep captures working. macOS can repeat the question later. LocalShot records no audio.

## Capture shortcuts

| Action | Shortcut |
|---|---|
| Capture full screen | **⌘⇧S** |
| Capture area (drag to select) | **⌘⇧A** |

These are consumed by LocalShot: the focused app will **not** also see them, so Cmd+Shift+S won't also open "Save As" in your editor. The keys follow the letters S and A on your keyboard layout.

Press Esc during area select to cancel.

## Editor shortcuts

Single-key tool switches (no modifier):

| Key | Tool |
|---|---|
| **V** | Select / move |
| **R** | Rectangle |
| **E** | Ellipse |
| **A** | Arrow |
| **L** | Line |
| **T** | Text |
| **P** | Pencil (freehand) |
| **H** | Highlight |
| **B** | Blur (pixelated) |
| **N** | Counter (numbered badge) |

Editor commands:

| Shortcut | Action |
|---|---|
| **⌘Z** | Undo the last action |
| **Delete** | Remove selected annotation |
| **⌘C** | Copy the annotated image to clipboard |
| **⌘S** | Save the annotated image (file dialog) |
| **⌘W** | Close the editor |
| **Esc** | Finish the text, deselect, or switch to the Select tool |

## Build from source

```bash
# Debug build + run directly
swift build
.build/debug/localshot

# Release build + .app bundle
swift build -c release &&
SIGN_IDENTITY=- bash scripts/bundle-app.sh
```

The version comes from the `VERSION` file. The menu shows it.

### Signing

The bundle script chooses an identity by itself only when your keychains hold exactly one. With no identity, or with more than one, set `SIGN_IDENTITY`:

```bash
security find-identity -v -p codesigning        # list what you have
SIGN_IDENTITY="My Identity" bash scripts/bundle-app.sh
```

A stable identity keeps the Screen Recording permission between rebuilds. A self-signed certificate from Keychain Access is sufficient for your own Mac.

### Make a DMG

The DMG holds the app and a link to the Applications folder. To test the layout without a certificate:

```bash
bash scripts/release.sh --unsigned
```

A release for other Macs needs a Developer ID Application certificate and an App Store Connect API key. The script signs, notarizes, staples and checks the DMG:

```bash
ASC_KEY_PATH=/path/to/key.p8 \
ASC_KEY_ID=YOUR_KEY_ID \
ASC_ISSUER_ID=YOUR_ISSUER_ID \
bash scripts/release.sh
```

If the certificate is not in your keychain, also set `SIGN_P12_PATH` and `SIGN_P12_PASSWORD`. The script imports the `.p12` into a temporary keychain and removes that keychain when it stops. The comment at the top of `scripts/release.sh` lists all variables. A relative path in a variable starts at the repo root. The result is in `dist/`.

## Tech stack

- **Language:** Swift 5.9 · **Target:** macOS 13+
- **UI:** AppKit — `NSStatusItem`, `NSWindow`, custom `NSView`, `CGContext`
- **Capture:** `CGWindowListCreateImage` (per-screen, `.bestResolution`)
- **Hotkey:** Carbon `RegisterEventHotKey` (needs no permission)
- **Build:** Swift Package Manager, two-target (library + executable)

See `docs/architecture.md`, `docs/components.md`, `docs/data-model.md` for deep details.

## What LocalShot is *not*

- Not a drop-in CleanShot X replacement yet — no scrolling capture, no OCR, no video recording, no cloud upload, no GIF creation.
- Not sandboxed.
- Not universal. The build is for Apple silicon only. Open a PR if you need x86_64.

## Roadmap

- [ ] Scrolling / full-page capture
- [ ] Recent-captures history (gallery view)
- [ ] Freehand stroke smoothing (Catmull-Rom)
- [ ] Custom colors (beyond the 8 presets)
- [ ] Shutter sound on capture (opt-in)
- [ ] Migrate to `ScreenCaptureKit` (replaces `CGWindowListCreateImage`; macOS 14+)
- [ ] Universal binary (arm64 + x86_64)
- [ ] Export as GIF / video

## Known limitations

- **macOS asks for Screen Recording again when the signing identity changes.** A rebuild with a different certificate is a new app to macOS. Sign with the same identity each time to keep the permission.
- **`CGWindowListCreateImage` is obsolete in the macOS 15 SDK.** A build with a deployment target of macOS 15 or later fails, so the target stays at macOS 13. The roadmap has the move to `ScreenCaptureKit`.

## Contributing

Issues and pull requests welcome. Keep changes focused.

## License

MIT
