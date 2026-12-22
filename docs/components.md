# LocalShot Components

Native macOS screenshot + annotation tool. Swift 5.9, AppKit, CoreGraphics, QuartzCore, Carbon (hot keys and keyboard layouts). macOS 13+.

---

## AppDelegate

Central orchestrator. Owns all major components.

| Managed Component | Role |
|---|---|
| StatusBarController | Menu bar icon + menu |
| HotkeyManager | Global keyboard shortcuts |
| ScreenCaptureManager | Screenshot capture |
| SelectionWindow | Area selection overlay |
| QuickOverlayWindow | Post-capture thumbnail |
| AnnotationWindow | Full editor |

**Key methods:**
- `captureFullScreen()` — capture entire active screen
- `captureArea()` — launch area selection flow
- `showOverlay(image:on:)` — display QuickOverlayWindow with captured image
- `openEditor(with:)` — open AnnotationWindow with image; prompts to discard if existing editor has unsaved annotations
- `windowShouldClose(_:)`: asks before a close discards unsaved annotations
- `applicationShouldTerminate(_:)`: asks before a quit discards unsaved annotations or a kept thumbnail
- `copyToClipboard(image:)` — copy current image to pasteboard
- `quickSaveToDesktop(image:)` — write a `LocalShot YYYY-MM-DD at HH.mm.ss.png` file to the user's Desktop
- `windowWillClose(_:)` — `NSWindowDelegate` callback that releases the editor reference (and its screenshot) the moment the user closes the editor

---

## StatusBarController

NSStatusItem in the macOS menu bar.

- Custom hand-drawn viewfinder/crosshair icon (template-tinted)
- `flashCopied()` — checkmark glyph flash after Copy
- `flashSaved()` — down-arrow glyph flash after Save (lets the user tell copy from save apart at a glance)

**Menu items:**

| Item | Shortcut |
|---|---|
| Capture Full Screen | Cmd+Shift+S |
| Capture Area | Cmd+Shift+A |
| LocalShot version (disabled) | none |
| Quit | — |

The version item reads `CFBundleShortVersionString`. A binary without a bundle does not show it.

---

## MainMenu

The app's main menu. The app has no Dock icon, so the menu is on screen only while an alert is open. Its shortcuts go to the field or window that has focus.

| Menu | Items |
|---|---|
| File | Save (Cmd+S), Close (Cmd+W) |
| Edit | Undo (Cmd+Z), Cut (Cmd+X), Copy (Cmd+C), Paste (Cmd+V), Select All (Cmd+A) |

---

## HotkeyManager

Carbon `RegisterEventHotKey`. The focused app does not receive the keystroke, and no privacy permission is necessary.

- The key code of each hot key is the key that types `s` or `a` on the current keyboard layout.
- A layout change registers the hot keys again.
- A failed registration shows an alert.
- Presses are debounced to 500 ms.

| Action | Shortcut |
|---|---|
| Capture Full Screen | Cmd+Shift+S |
| Capture Area | Cmd+Shift+A |

---

## ScreenCaptureManager

Thin wrapper around `CGWindowListCreateImage`.

- `captureScreen(_ screen: NSScreen)` — captures the full frame of a specific NSScreen, converting NSScreen's bottom-left coordinates into CG global top-left coordinates relative to the primary display
- `captureRect(_ rect: CGRect)` — captures a specific CGRect region in CG global coordinates

---

## SelectionWindow

Transparent fullscreen NSWindow for area selection. Contains `SelectionView` (NSView subclass).

**Behavior:**
- Crosshair cursor
- Drag-to-select rectangle
- Dark overlay with transparent cutout over selected area
- Dimension label showing pixel dimensions (W x H)
- Esc to cancel

---

## QuickOverlayWindow

NSPanel floating thumbnail in bottom-right corner. Shown immediately after capture.

**Action bar:**
- Copy
- Annotate
- Save
- Close

**Thumbnail interactions:**
- **Click** — opens the annotation editor
- **Drag-out** — initiates an `NSDraggingSession` with a temp PNG file URL on the pasteboard, so you can drop the screenshot into Claude Code, Slack, Messages, Finder, mail composers, etc. Click vs drag is disambiguated by a 4pt movement threshold. The temp file is in `$TMPDIR/LocalShot` (`DragFiles.swift`): a drag that is dropped nowhere deletes it at once, and each launch deletes files older than one day

**Behavior:**
- Auto-closes after 5 seconds (paused while cursor is over the overlay)
- Kept (no auto-close) after a failed save, or after Cancel on the question from Annotate. The app asks before a new capture replaces it
- Fade + 20pt slide-up animation on appear
- `.nonactivatingPanel` so opening it doesn't steal focus from your current app

---

## AnnotationWindow

Main editor NSWindow. Dark sidebar + canvas layout. Non-resizable; minimum canvas size is 320×600. On a short display the height goes down to 496, the floor for the sidebar. Below 556 the tool rows are shorter.

**Sidebar contents:**
- 10 tool buttons with single-key shortcuts
- 8-color palette (18pt circular swatches, fits inside the 156pt color row)
- 5 stroke width options
- Action buttons: Copy, Save, Undo, Clear — implemented as `FlatButton`, a private `NSButton` subclass that suppresses macOS's default recessed pressed-overlay and replaces it with a subtle alpha-dim press animation

**Canvas:** `AnnotationView` (see below)

---

## AnnotationView

Custom NSView that renders the screenshot + all annotations.

**Responsibilities:**
- Mouse event handling for all tools (mouseDown, mouseDragged, mouseUp)
- Inline text field editing for TextAnnotation
- Annotation selection and dragging
- Keyboard shortcuts for tool switching
- Export at full image resolution (scales view coordinates to image coordinates)

---

## AnnotationTool

`AnnotationToolType` enum with 10 cases.

| Tool | Label | Shortcut | Description |
|---|---|---|---|
| select | Select | V | Select/move annotations |
| rectangle | Rectangle | R | Draw rectangles |
| ellipse | Ellipse | E | Draw ellipses |
| arrow | Arrow | A | Draw arrows with arrowheads |
| line | Line | L | Draw straight lines |
| text | Text | T | Place editable text |
| freehand | Pencil | P | Freehand pencil drawing |
| highlight | Highlight | H | Semi-transparent highlight |
| blur | Blur | B | Pixelated mosaic blur |
| counter | Counter | N | Numbered circle badges |

- `defaultColors` — array of 8 default NSColor values

---

## Annotations

`Annotation` protocol + 9 concrete implementations.

**Protocol requirements:**
- `id: UUID`
- `color: NSColor`
- `strokeWidth: CGFloat`
- `isSelected: Bool`
- `bounds: NSRect`
- `draw(in ctx: CGContext, viewBounds: NSRect)`
- `hitTest(point: NSPoint) -> Bool`
- `move(by delta: NSPoint)`

**Implementations:**

| Type | Properties | Notes |
|---|---|---|
| RectAnnotation | origin, size | Stroked rectangle |
| EllipseAnnotation | origin, size | Stroked ellipse |
| ArrowAnnotation | start, end | Line + arrowhead |
| LineAnnotation | start, end | Straight line |
| TextAnnotation | origin, text, fontSize | Bold system font |
| FreehandAnnotation | points array | Connected line segments |
| HighlightAnnotation | origin, size | Semi-transparent fill (0.3 alpha) |
| BlurAnnotation | origin, size | Pixelated mosaic effect |
| CounterAnnotation | center, number, radius=16 | Filled circle with white number |

- All selected annotations render `drawSelectionHandles()` (corner/edge handles)
