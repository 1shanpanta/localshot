# LocalShot Architecture

## Overview
Native macOS screenshot tool built with Swift + AppKit. Menu bar app with screen capture, area selection, annotation editor, and quick overlay.

## Tech Stack
- **Language:** Swift 5.9
- **UI:** AppKit (NSStatusItem, NSWindow, NSView, Core Graphics)
- **Capture:** CGWindowListCreateImage (native macOS API)
- **Hotkey:** Carbon RegisterEventHotKey. The focused app does not receive ⌘⇧S/⌘⇧A
- **Build:** Swift Package Manager (two-target: lib + executable)
- **Bundle:** `scripts/bundle-app.sh` makes the .app with Info.plist, strips debug symbols and signs it. A stable identity keeps the TCC grant between rebuilds
- **Release:** `scripts/release.sh` makes an Apple silicon DMG, signs it with a Developer ID and notarizes it
- **Version:** the `VERSION` file
- **Install:** `~/Applications/LocalShot.app` (user-level, no admin needed). Reinstall via `rsync -a --delete` to preserve the bundle inode

## Package Structure
```
Package.swift
  LocalShotLib (library) -- all app logic
  localshot (executable) -- entry point only
```

## App Lifecycle
1. `main.swift` sets activation policy to `.accessory` (no dock icon)
2. `AppDelegate` creates StatusBarController, HotkeyManager, ScreenCaptureManager
3. App sits in menu bar, waiting for hotkey or menu click
4. On capture: ScreenCaptureManager -> SelectionWindow (optional) -> QuickOverlayWindow -> AnnotationWindow

## Key Files

| File | Purpose |
|------|---------|
| `main.swift` | Entry point, NSApplication setup |
| `AppDelegate.swift` | Coordinator: capture flow, clipboard, save, unsaved-work questions |
| `MainMenu.swift` | Main menu: gives the standard shortcuts a route to the focused field or window |
| `StatusBarController.swift` | NSStatusItem, context menu, template icon |
| `HotkeyManager.swift` | Carbon hot keys for Cmd+Shift+S / Cmd+Shift+A |
| `ScreenCaptureManager.swift` | CGWindowListCreateImage wrapper |
| `SelectionWindow.swift` | Transparent fullscreen overlay, drag-to-select |
| `AnnotationTool.swift` | Tool enum, shortcuts, colors |
| `Annotations.swift` | Annotation protocol + 9 concrete types |
| `AnnotationView.swift` | Custom NSView: renders image + annotations, handles mouse |
| `AnnotationWindow.swift` | Editor window with sidebar toolbar |
| `QuickOverlayWindow.swift` | Floating thumbnail with copy/annotate/save buttons |
| `DragFiles.swift` | Temp PNG files of a thumbnail drag: write, delete, launch sweep |

## Permissions
- **Screen Recording:** checked on launch via `CGPreflightScreenCaptureAccess()`, prompts via `CGRequestScreenCaptureAccess()`. Re-checked before each capture.

## Capture Flow
1. User presses Cmd+Shift+S or Cmd+Shift+A (or clicks the matching menu item)
2. Permission gate: Screen Recording checked, prompted if missing
3. CGWindowListCreateImage captures the active display (the screen the cursor is on)
4. For area: full screenshot shown behind transparent overlay, user drags to crop
5. Quick overlay appears (bottom-right of active screen, fade + slide-up, auto-closes 5s, paused on hover)
6. From the overlay: click thumbnail → editor; "Copy" → clipboard; "Save" → Desktop; **drag the thumbnail out** → drop the PNG into any other app (Claude Code, Slack, Finder, etc.)
7. Closing the editor (`Cmd+W` or red dot) releases the AnnotationWindow and its screenshot from memory immediately via `NSWindowDelegate.windowWillClose`

## Unsaved Work
- The app asks before a close, a quit or a new capture in the editor discards unsaved annotations or typed text
- A thumbnail is kept (no auto-close) after a failed save, or after Cancel on the question from Annotate
- The app asks before a quit discards a kept thumbnail. A new capture replaces it without a question

## Annotation System
- Protocol-based: each annotation type implements `draw(in:)`, `hitTest(point:)`, `move(by:)`
- AnnotationView manages the array, handles mouse events per active tool
- Blur uses real image pixels via BlurImageProvider protocol (pixelated mosaic sampling)
- Core Graphics rendering (no third-party canvas library)
- Export renders at full image resolution regardless of view scale
- Keyboard shortcuts: tool keys (V/R/E/A/L/T/P/H/B/N), Cmd+Z undo, Cmd+C copy, Cmd+S save, Escape deselect/select tool, Delete remove selected
