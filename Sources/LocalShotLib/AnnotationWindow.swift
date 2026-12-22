import AppKit

/// Main editor window with annotation canvas + sidebar toolbar
public class AnnotationWindow: NSWindow {
    private let annotationView: AnnotationView
    /// Below the first height the sidebar draws shorter tool rows. The second fits
    /// 530 pt of visible screen with the title bar.
    private static let fullSidebarH: CGFloat = 556
    private static let compactSidebarH: CGFloat = 496

    /// True for annotations or typed text that no save or copy holds yet.
    public var hasUnsavedAnnotations: Bool { annotationView.hasUnsavedChanges }

    // What copy and save take from the system. Tests replace these.
    var pasteboard = NSPasteboard.general
    lazy var chooseSaveURL: (@escaping (URL?) -> Void) -> Void = { [unowned self] in runSavePanel($0) }
    lazy var presentSaveError: (Error) -> Void = { [unowned self] in
        saveFailureAlert($0).beginSheetModal(for: self)
    }

    private var toolButtons: [AnnotationToolType: NSButton] = [:]
    // Keyed by index into defaultColors, not NSColor — NSColor equality across
    // color spaces is unreliable and breaks swatch-highlight lookups.
    private var colorButtons: [Int: NSButton] = [:]
    private var strokeButtons: [CGFloat: NSButton] = [:]
    private var strokeDots: [CGFloat: NSView] = [:]

    /// `visibleFrame` is the part of the display without the menu bar and Dock.
    public init(image: NSImage, visibleFrame: NSRect? = nil) {
        annotationView = AnnotationView()
        annotationView.image = image

        // Size the window based on image, with max bounds
        let visible = visibleFrame ?? (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let maxW = visible.width * 0.85
        let maxH = visible.height * 0.85
        let scale = min(maxW / image.size.width, maxH / image.size.height, 1)
        let sidebarW: CGFloat = 180
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        let titleBarH = NSWindow.frameRect(forContentRect: .zero, styleMask: style).height

        // The sidebar stacks tools, colors and strokes down from the top and pins the
        // action buttons to the bottom. Below the minimum the stroke row meets the buttons.
        let minCanvasW: CGFloat = 320
        let minCanvasH: CGFloat = 600
        let canvasW = min(max(image.size.width * scale, minCanvasW), visible.width - sidebarW)
        let canvasH = min(
            max(image.size.height * scale, minCanvasH),
            max(visible.height - titleBarH, Self.compactSidebarH))

        // AppKit adds the title bar to this rect.
        let windowW = canvasW + sidebarW
        let content = NSRect(
            x: visible.midX - windowW / 2,
            y: visible.midY - (canvasH + titleBarH) / 2,
            width: windowW,
            height: canvasH
        )

        super.init(
            contentRect: content,
            styleMask: style,
            backing: .buffered,
            defer: false
        )

        // AppDelegate owns this window, so AppKit must not release it on close.
        self.isReleasedWhenClosed = false
        self.title = "LocalShot"
        self.backgroundColor = NSColor(white: 0.1, alpha: 1)
        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden
        self.isMovableByWindowBackground = false

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: windowW, height: canvasH))
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor

        // Sidebar
        let sidebar = buildSidebar(height: contentView.frame.height)
        sidebar.frame.origin = NSPoint(x: 0, y: 0)
        contentView.addSubview(sidebar)

        // Canvas
        annotationView.frame = NSRect(
            x: sidebarW,
            y: 0,
            width: contentView.frame.width - sidebarW,
            height: contentView.frame.height
        )
        annotationView.autoresizingMask = [.width, .height]
        contentView.addSubview(annotationView)

        self.contentView = contentView
        updateToolSelection()
        updateColorSelection()
        updateStrokeSelection()

        // Tool keys and Escape change the tool in the canvas.
        annotationView.onAnnotationsChanged = { [weak self] in self?.updateToolSelection() }

        // Wire up keyboard shortcut callbacks
        annotationView.onCopyRequest = { [weak self] in self?.handleCopy() }
        annotationView.onSaveRequest = { [weak self] in self?.saveAnnotatedImage() }

        // Make canvas first responder
        makeFirstResponder(annotationView)
    }

    // MARK: - Sidebar

    private func buildSidebar(height: CGFloat) -> NSView {
        let sidebarW: CGFloat = 180
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: sidebarW, height: height))
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor(white: 0.11, alpha: 1).cgColor
        sidebar.autoresizingMask = [.height]

        var y = height - 12

        // Title
        y -= 20
        let title = makeLabel("TOOLS", size: 10, color: .init(white: 0.4, alpha: 1), bold: true)
        title.frame.origin = NSPoint(x: 14, y: y)
        sidebar.addSubview(title)

        // Tool buttons
        y -= 8
        let rowPitch: CGFloat = height < Self.fullSidebarH ? 24 : 30
        for tool in AnnotationToolType.allCases {
            y -= rowPitch
            let btn = makeToolButton(tool: tool, y: y, height: rowPitch - 2)
            sidebar.addSubview(btn)
            toolButtons[tool] = btn
        }

        // Divider
        y -= 16
        let div1 = makeDivider(y: y, width: sidebarW)
        sidebar.addSubview(div1)

        // Color section
        y -= 20
        let colorLabel = makeLabel("COLOR", size: 10, color: .init(white: 0.4, alpha: 1), bold: true)
        colorLabel.frame.origin = NSPoint(x: 14, y: y)
        sidebar.addSubview(colorLabel)

        y -= 8
        let colorRow = NSView(frame: NSRect(x: 12, y: y - 28, width: sidebarW - 24, height: 28))
        var cx: CGFloat = 0
        for (index, color) in defaultColors.enumerated() {
            let btn = makeColorButton(color: color, x: cx)
            btn.tag = index
            makeChoice(btn, name: defaultColorNames[index])
            colorRow.addSubview(btn)
            colorButtons[index] = btn
            // 18pt swatch + 1pt gap; 8 swatches fit in (sidebarW - 24) = 156.
            cx += 19
        }
        sidebar.addSubview(colorRow)
        y -= 36

        // Stroke width section
        y -= 12
        let strokeLabel = makeLabel("STROKE", size: 10, color: .init(white: 0.4, alpha: 1), bold: true)
        strokeLabel.frame.origin = NSPoint(x: 14, y: y)
        sidebar.addSubview(strokeLabel)

        y -= 8
        let strokeRow = NSView(frame: NSRect(x: 12, y: y - 28, width: sidebarW - 24, height: 28))
        var sx: CGFloat = 0
        for width: CGFloat in [1, 2, 3, 5, 8] {
            let btn = makeStrokeButton(width: width, x: sx)
            makeChoice(btn, name: "Stroke \(Int(width))")
            strokeRow.addSubview(btn)
            strokeButtons[width] = btn
            sx += 30
        }
        sidebar.addSubview(strokeRow)

        // Action buttons at bottom
        let actionsY: CGFloat = 12
        let copyBtn = makeActionButton(title: "Copy", x: 12, y: actionsY + 38, color: NSColor(red: 0.29, green: 0.62, blue: 1.0, alpha: 1), action: #selector(handleCopy))
        sidebar.addSubview(copyBtn)

        let saveBtn = makeActionButton(title: "Save", x: 12, y: actionsY, color: NSColor(red: 0.2, green: 0.83, blue: 0.6, alpha: 1), action: #selector(saveAnnotatedImage))
        sidebar.addSubview(saveBtn)

        // Undo + Clear row
        let undoBtn = makeSmallAction(title: "Undo", x: 97, y: actionsY + 38, action: #selector(handleUndo))
        sidebar.addSubview(undoBtn)

        let clearBtn = makeSmallAction(title: "Clear", x: 97, y: actionsY, action: #selector(handleClear))
        sidebar.addSubview(clearBtn)

        return sidebar
    }

    // MARK: - Button Factories

    private func makeToolButton(tool: AnnotationToolType, y: CGFloat, height: CGFloat) -> NSButton {
        let btn = NSButton(frame: NSRect(x: 8, y: y, width: 164, height: height))
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.title = "  \(tool.label)"
        btn.font = NSFont.systemFont(ofSize: 12)
        btn.contentTintColor = .white
        btn.alignment = .left
        btn.tag = AnnotationToolType.allCases.firstIndex(of: tool)!
        btn.target = self
        btn.action = #selector(toolSelected(_:))
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6

        makeChoice(btn, name: tool.label)

        // Add shortcut hint
        let shortcutLabel = NSTextField(labelWithString: tool.shortcut)
        shortcutLabel.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .medium)
        shortcutLabel.textColor = NSColor(white: 0.35, alpha: 1)
        // One point below the center of the row.
        shortcutLabel.frame = NSRect(x: 144, y: (height - 14) / 2 - 1, width: 16, height: 14)
        btn.addSubview(shortcutLabel)

        return btn
    }

    /// One of a set where one is active. VoiceOver reads it as a radio button, with its state.
    /// The accessibility element of a button is its cell, so the values go there.
    private func makeChoice(_ button: NSButton, name: String) {
        button.toolTip = name
        button.cell?.setAccessibilityLabel(name)
        button.cell?.setAccessibilityRole(.radioButton)
    }

    private func makeColorButton(color: NSColor, x: CGFloat) -> NSButton {
        let btn = NSButton(frame: NSRect(x: x, y: 4, width: 18, height: 18))
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.title = ""
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 9
        btn.layer?.backgroundColor = color.cgColor
        btn.target = self
        btn.action = #selector(colorSelected(_:))
        return btn
    }

    private func makeStrokeButton(width: CGFloat, x: CGFloat) -> NSButton {
        let btn = NSButton(frame: NSRect(x: x, y: 2, width: 26, height: 26))
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.title = ""
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 4
        btn.tag = Int(width)
        btn.target = self
        btn.action = #selector(strokeSelected(_:))

        // Draw a circle sized by width
        let dot = NSView(frame: NSRect(
            x: 13 - min(width + 1, 8),
            y: 13 - min(width + 1, 8),
            width: min(width + 1, 8) * 2,
            height: min(width + 1, 8) * 2
        ))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = min(width + 1, 8)
        dot.layer?.backgroundColor = annotationView.activeColor.cgColor
        btn.addSubview(dot)
        strokeDots[width] = dot

        return btn
    }

    private func makeActionButton(title: String, x: CGFloat, y: CGFloat, color: NSColor, action: Selector) -> NSButton {
        let btn = FlatButton(frame: NSRect(x: x, y: y, width: 80, height: 30))
        btn.title = title
        btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        btn.contentTintColor = color
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.layer?.backgroundColor = color.withAlphaComponent(0.15).cgColor
        btn.target = self
        btn.action = action
        return btn
    }

    private func makeSmallAction(title: String, x: CGFloat, y: CGFloat, action: Selector) -> NSButton {
        let btn = FlatButton(frame: NSRect(x: x, y: y, width: 72, height: 30))
        btn.title = title
        btn.font = NSFont.systemFont(ofSize: 11)
        btn.contentTintColor = NSColor(white: 0.6, alpha: 1)
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.layer?.backgroundColor = NSColor(white: 1, alpha: 0.06).cgColor
        btn.target = self
        btn.action = action
        return btn
    }

    /// Covers the whole window while it fades, so it must let clicks through.
    private class FlashView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    // MARK: - FlatButton

    /// NSButton subclass that suppresses macOS's default `.recessed`
    /// highlight (the white-ish overlay that paints the whole button area
    /// on click) and replaces it with a subtle alpha-dim press animation,
    /// matching the click feel of native macOS toolbar buttons.
    private class FlatButton: NSButton {
        override init(frame: NSRect) {
            super.init(frame: frame)
            self.bezelStyle = .recessed
            self.isBordered = false
        }

        required init?(coder: NSCoder) { fatalError() }

        // Force the cell to never report itself as highlighted so AppKit
        // skips the recessed pressed-state overlay. The press feedback is
        // entirely driven by the alpha animation in mouseDown below.
        override var isHighlighted: Bool {
            get { false }
            set { }
        }

        override func mouseDown(with event: NSEvent) {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 0.7
            }
            super.mouseDown(with: event)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1.0
            }
        }
    }

    private func makeLabel(_ text: String, size: CGFloat, color: NSColor, bold: Bool) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size)
        label.textColor = color
        label.sizeToFit()
        return label
    }

    private func makeDivider(y: CGFloat, width: CGFloat) -> NSView {
        let div = NSView(frame: NSRect(x: 12, y: y, width: width - 24, height: 1))
        div.wantsLayer = true
        div.layer?.backgroundColor = NSColor(white: 1, alpha: 0.06).cgColor
        return div
    }

    // MARK: - Actions

    @objc private func toolSelected(_ sender: NSButton) {
        let tool = AnnotationToolType.allCases[sender.tag]
        annotationView.activeTool = tool
        updateToolSelection()
        makeFirstResponder(annotationView)
    }

    @objc private func colorSelected(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < defaultColors.count else { return }
        annotationView.activeColor = defaultColors[idx]
        refreshStrokeDotColors()
        updateColorSelection()
        makeFirstResponder(annotationView)
    }

    private var activeColorIndex: Int? {
        defaultColors.firstIndex(where: { $0 == annotationView.activeColor })
    }

    private func refreshStrokeDotColors() {
        for (_, dot) in strokeDots {
            dot.layer?.backgroundColor = annotationView.activeColor.cgColor
        }
    }

    @objc private func strokeSelected(_ sender: NSButton) {
        annotationView.activeStrokeWidth = CGFloat(sender.tag)
        updateStrokeSelection()
        makeFirstResponder(annotationView)
    }

    @objc private func handleCopy() {
        guard let image = annotationView.exportImage() else { return }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([image]) else { return }
        annotationView.markSaved(annotationView.revision)

        // Green flash feedback like CleanShot
        if let content = contentView {
            let flash = FlashView(frame: content.bounds)
            flash.wantsLayer = true
            flash.layer?.backgroundColor = NSColor(red: 0.2, green: 0.83, blue: 0.6, alpha: 0.15).cgColor
            content.addSubview(flash)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.5
                flash.animator().alphaValue = 0
            }, completionHandler: {
                flash.removeFromSuperview()
            })
        }
    }

    @objc private func saveAnnotatedImage() {
        // The menu shortcut also arrives from the save sheet. A second sheet would
        // queue behind the first and open after it.
        guard attachedSheet == nil, let image = annotationView.exportImage() else { return }
        let exported = annotationView.revision

        chooseSaveURL { [weak self] url in
            guard let url else { return }
            do {
                try writePNG(image, to: url)
                self?.annotationView.markSaved(exported)
            } catch {
                self?.presentSaveError(error)
            }
        }
    }

    /// Calls `completion` with nil when the user cancels.
    private func runSavePanel(_ completion: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = screenshotFilename()
        panel.canCreateDirectories = true

        panel.beginSheetModal(for: self) { response in
            // An error alert cannot open while the save sheet is still attached.
            panel.orderOut(nil)
            completion(response == .OK ? panel.url : nil)
        }
    }

    @objc private func handleUndo() {
        annotationView.undo()
        makeFirstResponder(annotationView)
    }

    @objc private func handleClear() {
        annotationView.clearAll()
        makeFirstResponder(annotationView)
    }

    // MARK: - UI Updates

    private func updateToolSelection() {
        for (tool, btn) in toolButtons {
            btn.cell?.setAccessibilityValue(NSNumber(value: tool == annotationView.activeTool))
            if tool == annotationView.activeTool {
                btn.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
                btn.contentTintColor = .white
            } else {
                btn.layer?.backgroundColor = nil
                btn.contentTintColor = NSColor(white: 0.6, alpha: 1)
            }
        }
    }

    private func updateColorSelection() {
        let selectedIdx = activeColorIndex
        for (idx, btn) in colorButtons {
            let isSelected = (idx == selectedIdx)
            btn.layer?.borderWidth = isSelected ? 2 : 0
            // A white ring does not show on the white swatch.
            let ring = defaultColors[idx] == NSColor.white
                ? NSColor(red: 0.29, green: 0.62, blue: 1.0, alpha: 1)
                : .white
            btn.layer?.borderColor = ring.cgColor
            btn.cell?.setAccessibilityValue(NSNumber(value: isSelected))
        }
    }

    private func updateStrokeSelection() {
        for (width, btn) in strokeButtons {
            let isSelected = width == annotationView.activeStrokeWidth
            btn.cell?.setAccessibilityValue(NSNumber(value: isSelected))
            btn.layer?.backgroundColor = isSelected
                ? NSColor(white: 1, alpha: 0.12).cgColor
                : nil
        }
    }
}
