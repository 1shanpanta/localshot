import AppKit

/// Custom NSView that renders the screenshot + annotations and handles drawing interactions
public class AnnotationView: NSView, BlurImageProvider {
    public var image: NSImage? { didSet { needsDisplay = true } }
    public var annotations: [Annotation] = []
    public var activeTool: AnnotationToolType = .rectangle
    public var activeColor: NSColor = defaultColors[0] // Red
    public var activeStrokeWidth: CGFloat = 3
    public var activeFontSize: CGFloat = 20
    public var counterValue: Int = 1

    // Callbacks
    public var onAnnotationsChanged: (() -> Void)?

    // Drawing state
    private var isDragging = false
    private var dragStart: NSPoint = .zero
    private var dragCurrent: NSPoint = .zero
    private var inProgressAnnotation: Annotation?
    private var selectedAnnotation: Annotation?
    private var dragOffset: NSPoint = .zero

    // Text editing
    private var textField: NSTextField?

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

        // Draw all annotations
        for annotation in annotations {
            annotation.draw(in: ctx, viewBounds: bounds)
        }

        // Draw in-progress annotation
        inProgressAnnotation?.draw(in: ctx, viewBounds: bounds)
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
            selectedAnnotation?.isSelected = false
            selectedAnnotation = nil

            for annotation in annotations.reversed() {
                if annotation.hitTest(point: point) {
                    selectedAnnotation = annotation
                    annotation.isSelected = true
                    dragOffset = NSPoint(x: point.x - annotation.bounds.midX, y: point.y - annotation.bounds.midY)
                    isDragging = true
                    dragStart = point
                    needsDisplay = true
                    return
                }
            }
            needsDisplay = true
            return
        }

        if activeTool == .text {
            showTextField(at: point)
            return
        }

        if activeTool == .counter {
            let counter = CounterAnnotation(center: point, number: counterValue, color: activeColor)
            annotations.append(counter)
            counterValue += 1
            onAnnotationsChanged?()
            needsDisplay = true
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
        let point = convert(event.locationInWindow, from: nil)
        dragCurrent = point

        if activeTool == .select, isDragging, let selected = selectedAnnotation {
            let delta = NSPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
            selected.move(by: delta)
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

        if let annotation = inProgressAnnotation {
            // Only add if it has meaningful size
            let b = annotation.bounds
            if b.width > 3 || b.height > 3 || annotation is FreehandAnnotation {
                // Ensure blur annotations keep their image provider reference
                if let blur = annotation as? BlurAnnotation {
                    blur.sourceImageProvider = self
                }
                annotations.append(annotation)
                onAnnotationsChanged?()
            }
            inProgressAnnotation = nil
        }

        needsDisplay = true
    }

    // Callbacks for window-level actions
    public var onCopyRequest: (() -> Void)?
    public var onSaveRequest: (() -> Void)?

    override public func keyDown(with event: NSEvent) {
        let hasCmd = event.modifierFlags.contains(.command)

        // Delete/Backspace to remove selected
        if event.keyCode == 51 || event.keyCode == 117 { // Backspace / Delete
            if let selected = selectedAnnotation {
                annotations.removeAll { $0.id == selected.id }
                selectedAnnotation = nil
                onAnnotationsChanged?()
                needsDisplay = true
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
                selectedAnnotation?.isSelected = false
                selectedAnnotation = nil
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
            if tool == .counter { counterValue = 1 }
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
        let fieldW: CGFloat = 200
        let fieldH: CGFloat = 28

        // Clamp to view bounds so the field doesn't go off-screen
        let x = min(max(point.x, 0), bounds.width - fieldW)
        let y = min(max(point.y - 12, 0), bounds.height - fieldH)

        let field = NSTextField(frame: NSRect(x: x, y: y, width: fieldW, height: fieldH))
        field.font = NSFont.systemFont(ofSize: activeFontSize, weight: .bold)
        field.textColor = activeColor
        field.backgroundColor = NSColor.white.withAlphaComponent(0.1)
        field.isBordered = true
        field.focusRingType = .none
        field.isEditable = true
        field.placeholderString = "Type here..."
        field.target = self
        field.action = #selector(textFieldDone(_:))
        field.cell?.sendsActionOnEndEditing = true

        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
    }

    @objc private func textFieldDone(_ sender: NSTextField) {
        // Removing the field ends editing, which sends this action a second time.
        guard sender === textField else { return }
        textField = nil

        let text = sender.stringValue
        if !text.isEmpty {
            let origin = NSPoint(x: sender.frame.origin.x, y: sender.frame.origin.y)
            let annotation = TextAnnotation(origin: origin, text: text, color: activeColor, fontSize: activeFontSize)
            annotations.append(annotation)
            onAnnotationsChanged?()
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
        if !annotations.isEmpty {
            annotations.removeLast()
            onAnnotationsChanged?()
            needsDisplay = true
        }
    }

    public func clearAll() {
        commitTextEditing()
        annotations.removeAll()
        selectedAnnotation = nil
        counterValue = 1
        onAnnotationsChanged?()
        needsDisplay = true
    }

}
