import AppKit

/// Custom NSView that renders the screenshot + annotations and handles drawing interactions
public class AnnotationView: NSView, BlurImageProvider {
    /// One user action, with what undo needs to reverse it.
    private enum Edit {
        case add(Annotation)
        case delete(Annotation, index: Int)
        case move(Annotation, total: NSPoint)
        case clear([Annotation])
    }

    public var image: NSImage? { didSet { needsDisplay = true } }
    public private(set) var annotations: [Annotation] = []
    private var undoStack: [Edit] = []
    public var activeTool: AnnotationToolType = .rectangle
    public var activeColor: NSColor = defaultColors[0] // Red
    public var activeStrokeWidth: CGFloat = 3
    public var activeFontSize: CGFloat = 20

    // Callbacks
    public var onAnnotationsChanged: (() -> Void)?

    // Drawing state
    private var isDragging = false
    private var dragStart: NSPoint = .zero
    private var dragCurrent: NSPoint = .zero
    private var inProgressAnnotation: Annotation?
    private var selectedAnnotation: Annotation?
    private var dragOffset: NSPoint = .zero
    private var dragTotal: NSPoint = .zero

    // Text editing
    private var textField: NSTextField?
    /// Where the click asks the open field's text to go, before it is kept inside the image.
    private var textAnchor: NSPoint = .zero

    override public var acceptsFirstResponder: Bool { true }
    override public var isFlipped: Bool { false }

    // MARK: - BlurImageProvider

    public var imageForBlur: NSImage? { image }
    public var imageDrawRectForBlur: NSRect { imageDrawRect }

    override public func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.setFillColor(NSColor(white: 0.08, alpha: 1).cgColor)
        ctx.fill(bounds)

        if let image = image {
            image.draw(in: imageDrawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }

        // The export ends at the image edge, so the screen must too.
        ctx.saveGState()
        ctx.clip(to: imageDrawRect)

        // Draw all annotations
        for annotation in annotations {
            annotation.draw(in: ctx, viewBounds: bounds)
        }

        // Draw in-progress annotation
        inProgressAnnotation?.draw(in: ctx, viewBounds: bounds)
        ctx.restoreGState()
    }

    private func clampedToImage(_ point: NSPoint) -> NSPoint {
        let rect = imageDrawRect
        return NSPoint(x: min(max(point.x, rect.minX), rect.maxX), y: min(max(point.y, rect.minY), rect.maxY))
    }

    /// The rect where the image is drawn (centered, scaled to fit)
    private var imageDrawRect: NSRect {
        guard let image = image else { return bounds }
        let imgW = image.size.width
        let imgH = image.size.height
        let scale = min(bounds.width / imgW, bounds.height / imgH, 1)
        let w = imgW * scale
        let h = imgH * scale
        let x = (bounds.width - w) / 2
        let y = (bounds.height - h) / 2
        return NSRect(x: x, y: y, width: w, height: h)
    }

    // MARK: - Mouse Events

    override public func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        commitTextEditing()

        if activeTool == .select {
            // Hit test for existing annotations (reverse order = top first)
            deselect()

            for annotation in annotations.reversed() {
                if annotation.hitTest(point: point) {
                    selectedAnnotation = annotation
                    annotation.isSelected = true
                    dragOffset = NSPoint(x: point.x - annotation.bounds.midX, y: point.y - annotation.bounds.midY)
                    isDragging = true
                    dragStart = clampedToImage(point)
                    needsDisplay = true
                    return
                }
            }
            needsDisplay = true
            return
        }

        // Nothing drawn in the margin around the image would reach the export.
        guard imageDrawRect.contains(point) else { return }

        if activeTool == .text {
            showTextField(at: point)
            return
        }

        if activeTool == .counter {
            let last = annotations.compactMap { ($0 as? CounterAnnotation)?.number }.max() ?? 0
            add(CounterAnnotation(center: point, number: last + 1, color: activeColor))
            return
        }

        isDragging = true
        dragStart = point
        dragCurrent = point

        // Create in-progress annotation
        switch activeTool {
        case .rectangle:
            let a = RectAnnotation(origin: point, size: .zero, color: activeColor, strokeWidth: activeStrokeWidth)
            inProgressAnnotation = a
        case .ellipse:
            let a = EllipseAnnotation(origin: point, size: .zero, color: activeColor, strokeWidth: activeStrokeWidth)
            inProgressAnnotation = a
        case .arrow:
            let a = ArrowAnnotation(start: point, end: point, color: activeColor, strokeWidth: activeStrokeWidth)
            inProgressAnnotation = a
        case .line:
            let a = LineAnnotation(start: point, end: point, color: activeColor, strokeWidth: activeStrokeWidth)
            inProgressAnnotation = a
        case .freehand:
            let a = FreehandAnnotation(color: activeColor, strokeWidth: activeStrokeWidth)
            a.points.append(point)
            inProgressAnnotation = a
        case .highlight:
            let a = HighlightAnnotation(origin: point, size: .zero, color: activeColor)
            inProgressAnnotation = a
        case .blur:
            let a = BlurAnnotation(origin: point, size: .zero)
            a.sourceImageProvider = self
            inProgressAnnotation = a
        default:
            break
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        let point = clampedToImage(convert(event.locationInWindow, from: nil))
        dragCurrent = point

        if activeTool == .select, isDragging, let selected = selectedAnnotation {
            let delta = NSPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
            selected.move(by: delta)
            dragTotal.x += delta.x
            dragTotal.y += delta.y
            dragStart = point
            needsDisplay = true
            return
        }

        guard isDragging else { return }

        // Update in-progress annotation
        switch inProgressAnnotation {
        case let rect as RectAnnotation:
            rect.origin = NSPoint(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y))
            rect.size = NSSize(width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
        case let ellipse as EllipseAnnotation:
            ellipse.origin = NSPoint(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y))
            ellipse.size = NSSize(width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
        case let arrow as ArrowAnnotation:
            arrow.end = point
        case let line as LineAnnotation:
            line.end = point
        case let freehand as FreehandAnnotation:
            freehand.points.append(point)
        case let highlight as HighlightAnnotation:
            highlight.origin = NSPoint(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y))
            highlight.size = NSSize(width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
        case let blur as BlurAnnotation:
            blur.origin = NSPoint(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y))
            blur.size = NSSize(width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
        default:
            break
        }

        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        isDragging = false
        endMove()

        if let annotation = inProgressAnnotation {
            // Only add if it has meaningful size
            if Self.isVisible(annotation) {
                add(annotation)
            }
            inProgressAnnotation = nil
        }

        needsDisplay = true
    }

    /// False for a click without a drag. Arrow, line and pencil bounds are padded, so
    /// their real extent is checked instead.
    private static func isVisible(_ annotation: Annotation) -> Bool {
        switch annotation {
        case let arrow as ArrowAnnotation:
            return hypot(arrow.end.x - arrow.start.x, arrow.end.y - arrow.start.y) > 3
        case let line as LineAnnotation:
            return hypot(line.end.x - line.start.x, line.end.y - line.start.y) > 3
        case let freehand as FreehandAnnotation:
            return freehand.points.count > 1
        // These two are fills, so a flat drag would show nothing.
        case is HighlightAnnotation, is BlurAnnotation:
            let size = annotation.bounds.size
            return max(size.width, size.height) > 3 && min(size.width, size.height) > 1
        default:
            return annotation.bounds.width > 3 || annotation.bounds.height > 3
        }
    }

    // MARK: - Edits

    private func add(_ annotation: Annotation) {
        annotations.append(annotation)
        record(.add(annotation))
    }

    private func record(_ edit: Edit) {
        undoStack.append(edit)
        didEdit()
    }

    /// Counts the edits, so that a save can tell which state it wrote.
    private(set) var revision = 0
    private var savedRevision = 0

    /// An empty canvas has nothing to lose, also after an undo or a clear.
    var hasUnsavedChanges: Bool {
        hasPendingText || (revision != savedRevision && !annotations.isEmpty)
    }

    func markSaved(_ revision: Int) {
        savedRevision = revision
    }

    /// Every change to the annotations ends here, undo included.
    private func didEdit() {
        revision += 1
        needsDisplay = true
        onAnnotationsChanged?()
    }

    /// A whole drag is one action, recorded once.
    private func endMove() {
        guard dragTotal != .zero, let selected = selectedAnnotation else { return }
        record(.move(selected, total: dragTotal))
        dragTotal = .zero
    }

    private func deselect() {
        selectedAnnotation?.isSelected = false
        selectedAnnotation = nil
    }

    // Callbacks for window-level actions
    public var onCopyRequest: (() -> Void)?
    public var onSaveRequest: (() -> Void)?

    // The main menu sends these up the responder chain. The open text field answers
    // the ones it knows before they get here.

    @objc func saveDocument(_ sender: Any?) {
        onSaveRequest?()
    }

    @objc func copy(_ sender: Any?) {
        onCopyRequest?()
    }

    @objc func undo(_ sender: Any?) {
        // A text view does not answer this action, so the typing undo is sent on here.
        if let editor = textField?.currentEditor() as? NSTextView {
            editor.undoManager?.undo()
        } else {
            undo()
        }
    }

    // With only a caret, the field editor disables Copy and the menu item does nothing,
    // so the clipboard would keep its old content. AppKit asks the views before the menu.
    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           event.characters(byApplyingModifiers: .command)?.lowercased() == "c",
           let editor = textField?.currentEditor() as? NSTextView,
           editor.selectedRange().length == 0, !editor.hasMarkedText() {
            onCopyRequest?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override public func keyDown(with event: NSEvent) {
        let hasCmd = event.modifierFlags.contains(.command)

        // Delete/Backspace to remove selected
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Delete
            endMove()
            if let selected = selectedAnnotation,
               let index = annotations.firstIndex(where: { $0.id == selected.id }) {
                deselect()
                annotations.remove(at: index)
                record(.delete(selected, index: index))
                return
            }
        }

        // Match the letter the layout types with Command held, not the key position. It
        // follows AZERTY and Dvorak, and stays Latin on Russian, Greek and Hebrew layouts.
        if hasCmd {
            switch event.characters(byApplyingModifiers: .command)?.lowercased() {
            case "z" where !event.modifierFlags.contains(.shift): // no redo support
                undo()
                return
            case "c":
                onCopyRequest?()
                return
            case "s":
                onSaveRequest?()
                return
            case "w":
                // Commit first so the NSTextField doesn't orphan in the view hierarchy.
                commitTextEditing()
                window?.performClose(nil)
                return
            default:
                break
            }
        }

        // Escape deselects or switches to select tool
        if event.keyCode == 53 { // Escape
            if selectedAnnotation != nil {
                endMove()
                deselect()
                needsDisplay = true
            } else {
                activeTool = .select
                onAnnotationsChanged?()
            }
            return
        }

        // Tool shortcuts (only when no real modifiers — CapsLock is ignored so
        // shortcuts still work when the user has CapsLock on).
        let realModifiers: NSEvent.ModifierFlags = [.command, .shift, .control, .option]
        if event.modifierFlags.intersection(realModifiers).isEmpty, let tool = Self.tool(for: event) {
            activeTool = tool
            onAnnotationsChanged?()
            return
        }

        super.keyDown(with: event)
    }

    /// The tool whose letter was typed. A layout that types no Latin letters falls back to
    /// the key position.
    private static func tool(for event: NSEvent) -> AnnotationToolType? {
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if typed.first?.isASCII == true {
            return AnnotationToolType.allCases.first { $0.shortcut.lowercased() == typed }
        }
        return AnnotationToolType.allCases.first { $0.keyCode == event.keyCode }
    }

    // MARK: - Text Editing

    private func showTextField(at point: NSPoint) {
        textAnchor = NSPoint(x: point.x, y: point.y - 12)

        let field = NSTextField(frame: NSRect(x: textAnchor.x, y: textAnchor.y, width: 200, height: 28))
        // Long text scrolls on one line. A wrapped line would be hidden.
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.font = NSFont.systemFont(ofSize: activeFontSize, weight: .bold)
        field.textColor = activeColor
        field.backgroundColor = NSColor.white.withAlphaComponent(0.1)
        field.isBordered = true
        field.focusRingType = .none
        field.isEditable = true
        // The field sits on the screenshot, where the system placeholder color of dark
        // mode does not show on a light image.
        field.placeholderAttributedString = NSAttributedString(
            string: "Type here...",
            attributes: [.font: NSFont.systemFont(ofSize: activeFontSize, weight: .bold),
                         .foregroundColor: activeColor.withAlphaComponent(0.5)])
        field.target = self
        field.action = #selector(textFieldDone(_:))
        field.cell?.sendsActionOnEndEditing = true

        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
        layoutTextField()
        // Marked text of an input method posts no text change, only this.
        NotificationCenter.default.addObserver(
            self, selector: #selector(textSelectionDidChange(_:)),
            name: NSTextView.didChangeSelectionNotification, object: field.currentEditor())
    }

    @objc private func textSelectionDidChange(_ notification: Notification) {
        layoutTextField()
    }

    /// The origin of `text` once committed: at the click, moved only as far as the image
    /// needs. Text that is larger than the image starts at its left or bottom edge.
    private func textOrigin(for size: NSSize) -> NSPoint {
        let rect = imageDrawRect
        return NSPoint(
            x: min(max(textAnchor.x, rect.minX), max(rect.minX, rect.maxX - size.width)),
            y: min(max(textAnchor.y, rect.minY), max(rect.minY, rect.maxY - size.height))
        )
    }

    /// Move the open field so that its text is where the committed text will be.
    private func layoutTextField() {
        guard let field = textField, let font = field.font,
              let editor = field.currentEditor() as? NSTextView,
              let clip = editor.superview,
              let layout = editor.layoutManager, let container = editor.textContainer else { return }

        let text = field.stringValue as NSString
        let size = text.size(withAttributes: [.font: font])
        let origin = textOrigin(for: size)
        // Text drawn at a point has its baseline this far above the point.
        let descent = -text.boundingRect(with: .zero, options: [], attributes: [.font: font]).minY

        // The baseline in the field, which has no glyph to ask while it is empty.
        layout.ensureLayout(for: container)
        let lineTop: CGFloat
        let baseline: CGFloat
        if layout.numberOfGlyphs > 0 {
            lineTop = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minY
            baseline = layout.location(forGlyphAt: 0).y
        } else {
            lineTop = layout.extraLineFragmentRect.minY
            baseline = layout.defaultBaselineOffset(for: font)
        }
        let inEditor = NSPoint(x: 0, y: editor.textContainerOrigin.y + lineTop + baseline)
        let insetX = clip.frame.minX + container.lineFragmentPadding
        let insetY = editor.convert(inEditor, to: self).y - field.frame.minY

        let x = origin.x - insetX
        // At least as wide as the text, and 200 pt where the view has room for it.
        let width = max(size.width + 2 * insetX + 4, min(200, max(40, bounds.maxX - x)))
        field.frame = NSRect(
            x: x, y: origin.y + descent - insetY,
            width: min(width, bounds.width), height: field.frame.height
        )
    }

    @objc private func textFieldDone(_ sender: NSTextField) {
        // Removing the field ends editing, which sends this action a second time.
        guard sender === textField else { return }
        textField = nil
        // The window gives the same field editor to the next field.
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)

        let text = sender.stringValue
        if !text.isEmpty {
            let annotation = TextAnnotation(origin: textAnchor, text: text, color: activeColor, fontSize: activeFontSize)
            annotation.origin = textOrigin(for: annotation.bounds.size)
            add(annotation)
        }
        sender.removeFromSuperview()
        // Restore canvas as first responder so editor shortcuts (Cmd+S, tool
        // keys) work immediately after committing text — without this, the
        // window has no first responder until the user clicks the canvas.
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    var hasPendingText: Bool { textField?.stringValue.isEmpty == false }

    private func commitTextEditing() {
        if let field = textField {
            textFieldDone(field)
        }
    }

    // MARK: - Export

    /// Render the image and annotations for copy/save, at the pixel size and color
    /// space of the capture. The point size stays, so Retina output keeps its scale.
    public func exportImage() -> NSImage? {
        commitTextEditing()
        guard let image = image,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = Self.bitmapContext(matching: source) else { return nil }
        let pixelRect = CGRect(x: 0, y: 0, width: source.width, height: source.height)

        ctx.draw(source, in: pixelRect)

        // Scale annotations from view coords to pixel coords
        let viewRect = imageDrawRect
        ctx.scaleBy(x: pixelRect.width / viewRect.width, y: pixelRect.height / viewRect.height)
        ctx.translateBy(x: -viewRect.origin.x, y: -viewRect.origin.y)

        // Selection handles are editor chrome, not content.
        let selected = selectedAnnotation
        selected?.isSelected = false
        defer { selected?.isSelected = true }

        // Text and counter annotations draw through the current NSGraphicsContext.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for annotation in annotations {
            annotation.draw(in: ctx, viewBounds: bounds)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let output = ctx.makeImage() else { return nil }
        return NSImage(cgImage: output, size: image.size)
    }

    private static func bitmapContext(matching source: CGImage) -> CGContext? {
        func context(_ space: CGColorSpace) -> CGContext? {
            CGContext(
                data: nil, width: source.width, height: source.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
        }
        return source.colorSpace.flatMap(context) ?? CGColorSpace(name: CGColorSpace.sRGB).flatMap(context)
    }

    // MARK: - Public Actions

    public func undo() {
        commitTextEditing()
        endMove()
        guard let edit = undoStack.popLast() else { return }

        switch edit {
        case .add(let annotation):
            if selectedAnnotation === annotation { deselect() }
            annotations.removeAll { $0.id == annotation.id }
        case let .delete(annotation, index):
            annotations.insert(annotation, at: index)
        case let .move(annotation, total):
            annotation.move(by: NSPoint(x: -total.x, y: -total.y))
        case let .clear(removed):
            annotations = removed
        }
        didEdit()
    }

    public func clearAll() {
        commitTextEditing()
        endMove()
        deselect()
        guard !annotations.isEmpty else { return }
        let removed = annotations
        annotations = []
        record(.clear(removed))
    }

}

extension AnnotationView: NSTextFieldDelegate {
    public func controlTextDidChange(_ notification: Notification) {
        layoutTextField()
    }

    /// Esc ends the text as Return does. The field editor gets the key, not the canvas.
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        commitTextEditing()
        return true
    }
}
