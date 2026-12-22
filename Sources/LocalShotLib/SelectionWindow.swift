import AppKit

/// Transparent fullscreen overlay for area selection with crosshair and drag-to-select
public class SelectionWindow: NSPanel {
    private let onCancelled: () -> Void

    public init(
        screenshot: NSImage,
        screen: NSScreen,
        onSelected: @escaping (NSImage) -> Void,
        onCancelled: @escaping () -> Void
    ) {
        self.onCancelled = onCancelled
        super.init(
            contentRect: screen.frame,
            // Non-activating: it takes keys and clicks while another app is active.
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // AppDelegate owns this window, so AppKit must not release it on close.
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.hasShadow = false
        self.setFrame(screen.frame, display: false)

        let frame = NSRect(origin: .zero, size: screen.frame.size)
        let cgImage = screenshot.cgImage(forProposedRect: nil, context: nil, hints: nil)

        // The screenshot is a layer below the selection, so that a drag does not paint it again.
        let backdrop = NSView(frame: frame)
        backdrop.layer = CALayer()
        backdrop.wantsLayer = true
        backdrop.layer?.contents = cgImage

        let view = SelectionView(
            frame: frame,
            cgImage: cgImage,
            onSelected: onSelected,
            onCancelled: onCancelled
        )
        let content = NSView(frame: frame)
        content.wantsLayer = true
        content.addSubview(backdrop)
        content.addSubview(view)
        self.contentView = content
        // Otherwise Esc goes to the window, not the view, until the first click.
        self.makeFirstResponder(view)
    }

    override public var canBecomeKey: Bool { true }
    override public var canBecomeMain: Bool { true }

    override public func resignKey() {
        super.resignKey()
        // Esc cannot reach a window without key focus. Async, because orderOut and close also come here.
        DispatchQueue.main.async { [weak self] in self?.onCancelled() }
    }
}

private class SelectionView: NSView {
    private let cgImage: CGImage?
    private let onSelected: (NSImage) -> Void
    private let onCancelled: () -> Void

    private var isDragging = false
    private var startPoint: NSPoint = .zero
    private var currentPoint: NSPoint = .zero
    private var mouseLocation: NSPoint = .zero

    init(
        frame: NSRect,
        cgImage: CGImage?,
        onSelected: @escaping (NSImage) -> Void,
        onCancelled: @escaping () -> Void
    ) {
        self.cgImage = cgImage
        self.onSelected = onSelected
        self.onCancelled = onCancelled
        super.init(frame: frame)

        addTrackingArea(NSTrackingArea(
            rect: frame,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    // The first drag must select, not only give the window focus.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Dark overlay. The view starts transparent, so copy gives the same pixels as a
        // blend, and a blend of this many pixels is too slow for a drag.
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.fill(bounds)
        ctx.restoreGState()

        if isDragging {
            let selRect = normalizedRect

            // Clear the selection area (show screenshot through)
            ctx.clear(selRect)

            // Selection border
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(selRect)

            // Dimension label
            if let cgImage {
                let crop = pixelCropRect(for: selRect, in: cgImage)
                drawDimensionLabel(ctx: ctx, text: "\(Int(crop.width)) x \(Int(crop.height))", at: selRect)
            }
        }

        // Crosshair lines (when not dragging)
        if !isDragging {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor)
            ctx.setLineWidth(0.5)
            ctx.setLineDash(phase: 0, lengths: [4, 4])

            // Horizontal
            ctx.move(to: CGPoint(x: 0, y: mouseLocation.y))
            ctx.addLine(to: CGPoint(x: bounds.width, y: mouseLocation.y))
            // Vertical
            ctx.move(to: CGPoint(x: mouseLocation.x, y: 0))
            ctx.addLine(to: CGPoint(x: mouseLocation.x, y: bounds.height))
            ctx.strokePath()
        }

        // Help text
        if !isDragging {
            let text = "Drag to select area. Press Esc to cancel."
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.7)
            ]
            let size = (text as NSString).size(withAttributes: attrs)
            let bgRect = NSRect(
                x: bounds.midX - size.width / 2 - 12,
                y: 40,
                width: size.width + 24,
                height: size.height + 12
            )
            let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 8, yRadius: 8)
            NSColor.black.withAlphaComponent(0.6).setFill()
            bgPath.fill()
            (text as NSString).draw(
                at: NSPoint(x: bgRect.minX + 12, y: bgRect.minY + 6),
                withAttributes: attrs
            )
        }
    }

    private var normalizedRect: NSRect {
        let x = min(startPoint.x, currentPoint.x)
        let y = min(startPoint.y, currentPoint.y)
        let w = abs(currentPoint.x - startPoint.x)
        let h = abs(currentPoint.y - startPoint.y)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private func drawDimensionLabel(ctx: CGContext, text: String, at selRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let labelH = size.height + 6
        let labelW = size.width + 12

        // Position above selection, but flip to below if too close to top
        let aboveY = selRect.maxY + 6
        let belowY = selRect.minY - labelH - 6
        let labelY = aboveY + labelH > bounds.maxY ? max(belowY, 0) : aboveY

        let labelRect = NSRect(
            x: min(selRect.minX, bounds.maxX - labelW),
            y: labelY,
            width: labelW,
            height: labelH
        )

        NSGraphicsContext.saveGraphicsState()
        let bgPath = NSBezierPath(roundedRect: labelRect, xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        bgPath.fill()
        (text as NSString).draw(
            at: NSPoint(x: labelRect.minX + 6, y: labelRect.minY + 3),
            withAttributes: attrs
        )
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        isDragging = true
        startPoint = point
        currentPoint = point
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        isDragging = false

        let selRect = normalizedRect
        guard selRect.width > 5 && selRect.height > 5 else {
            needsDisplay = true
            return
        }

        // Crop the screenshot to the selected area
        guard let cgImage else { return }
        let cropRect = pixelCropRect(for: selRect, in: cgImage)
        guard cropRect.width > 0, cropRect.height > 0,
              let cropped = cgImage.cropping(to: cropRect) else { return }

        // The size is in points at the capture's scale, and matches the whole pixels cropped.
        let size = NSSize(
            width: CGFloat(cropped.width) * bounds.width / CGFloat(cgImage.width),
            height: CGFloat(cropped.height) * bounds.height / CGFloat(cgImage.height)
        )
        onSelected(NSImage(cgImage: cropped, size: size))
    }

    /// The whole pixels under a selection in view points, with the top-left origin of CGImage.
    private func pixelCropRect(for selection: NSRect, in cgImage: CGImage) -> CGRect {
        let scaleX = CGFloat(cgImage.width) / bounds.width
        let scaleY = CGFloat(cgImage.height) / bounds.height
        let rect = CGRect(
            x: selection.minX * scaleX,
            y: CGFloat(cgImage.height) - selection.maxY * scaleY,
            width: selection.width * scaleX,
            height: selection.height * scaleY
        )
        // Clamp so an edge-of-screen selection doesn't make cropping(to:) return nil.
        return rect.integral.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
    }

    override func mouseMoved(with event: NSEvent) {
        mouseLocation = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancelled()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}
