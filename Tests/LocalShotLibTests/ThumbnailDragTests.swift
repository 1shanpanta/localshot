import AppKit
import XCTest
@testable import LocalShotLib

/// Drives a thumbnail drag through the real mouse handlers. Only the system's session is replaced.
final class ThumbnailDragTests: XCTestCase {
    private var app: AppDelegate!

    override func setUp() {
        _ = NSApplication.shared
        app = AppDelegate()
        app.hasScreenAccess = { true }
        app.grabScreen = { _ in makeImage(width: 200, height: 100) }
        app.overlayLifetime = 0.2
    }

    override func tearDown() {
        NSApp.windows.filter { $0 is QuickOverlayWindow }.forEach { $0.close() }
    }

    /// Longer than the lifetime.
    private func outlive() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }

    private func capture() throws -> NSWindow {
        func overlays() -> [NSWindow] { NSApp.windows.filter { $0 is QuickOverlayWindow && $0.isVisible } }
        let old = overlays()
        app.captureFullScreen()
        let deadline = Date().addingTimeInterval(3)
        var new: NSWindow?
        while new == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            new = overlays().first { !old.contains($0) }
        }
        return try XCTUnwrap(new)
    }

    private func startDrag(in overlay: NSWindow) throws -> ClickableImageView {
        let view = try thumbnail(in: overlay)
        var sessions = 0
        view.startSession = { _, _ in sessions += 1 }
        view.mouseDown(with: try mouse(.leftMouseDown, x: 10, in: overlay))
        view.mouseDragged(with: try mouse(.leftMouseDragged, x: 60, in: overlay))
        XCTAssertEqual(sessions, 1)
        return view
    }

    private func mouse(_ type: NSEvent.EventType, x: CGFloat, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 60), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// The pointer leaving the thumbnail, as its tracking area reports it.
    private func exit(_ overlay: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        try XCTUnwrap(overlay.contentView).mouseExited(with: event)
    }

    private func elsewhere(than overlay: NSWindow) -> NSPoint {
        NSPoint(x: overlay.frame.minX - 100, y: overlay.frame.maxY + 100)
    }

    func testTheThumbnailStaysForTheWholeDragAndTimesOutAfterIt() throws {
        let overlay = try capture()
        let view = try startDrag(in: overlay)

        try exit(overlay)
        outlive()
        XCTAssertTrue(overlay.isVisible)

        view.dragEnded(at: elsewhere(than: overlay), operation: [])
        XCTAssertTrue(overlay.isVisible)
        outlive()
        XCTAssertFalse(overlay.isVisible)
    }

    func testAReleaseOnTheThumbnailDoesNotStartTheCountdown() throws {
        let overlay = try capture()
        let view = try startDrag(in: overlay)

        view.dragEnded(at: NSPoint(x: overlay.frame.midX, y: overlay.frame.midY), operation: [])
        outlive()
        XCTAssertTrue(overlay.isVisible)

        try exit(overlay)
        outlive()
        XCTAssertFalse(overlay.isVisible)
    }

    /// A P3 Retina capture, so a lost scale or color profile shows.
    func testTheDraggedFileIsTheCaptureAtItsPixelSizeAndDPI() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let capture200x100 = makeImage(width: 401, height: 201, scale: 2, space: p3) { ctx in
            ctx.setFillColor(CGColor(colorSpace: p3, components: [1, 0, 0, 1])!)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        }
        app.grabScreen = { _ in capture200x100 }
        let overlay = try capture()
        let view = try startDrag(in: overlay)
        let file = try XCTUnwrap(view.dragFile)
        defer { view.dragEnded(at: elsewhere(than: overlay), operation: []) }

        let rep = try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: file)))
        XCTAssertEqual(rep.pixelsWide, 401)
        XCTAssertEqual(rep.pixelsHigh, 201)
        XCTAssertEqual(rep.size.width, 200.5, accuracy: 0.1)
        XCTAssertEqual(rep.size.height, 100.5, accuracy: 0.1)
        XCTAssertEqual(rep.colorSpace.cgColorSpace?.name, p3.name)
        XCTAssertFalse(Pixels(try XCTUnwrap(rep.cgImage)).differs(from: Pixels(capture200x100)))
    }

    /// The file must come from the earlier encode, not from a new one when the drag starts.
    func testTheDragWritesThePNGThatWasEncodedForTheThumbnail() throws {
        let overlay = try capture()
        let view = try thumbnail(in: overlay)
        view.png = EncodedPNG(makeImage(width: 7, height: 5))
        _ = try startDrag(in: overlay)
        let file = try XCTUnwrap(view.dragFile)
        defer { view.dragEnded(at: elsewhere(than: overlay), operation: []) }

        XCTAssertEqual(NSBitmapImageRep(data: try Data(contentsOf: file))?.pixelsWide, 7)
    }

    func testAClosedThumbnailLetsGoOfItsPNG() throws {
        let overlay = try capture()
        let view = try thumbnail(in: overlay)
        weak var png: EncodedPNG?
        png = view.png
        XCTAssertNotNil(png?.data)

        overlay.close()
        XCTAssertNil(png)
    }

    func testAHeldThumbnailDoesNotTimeOutAfterADrag() throws {
        app.presentSaveError = { _ in }
        app.desktopFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-folder-\(UUID().uuidString)")
        let overlay = try capture()
        try XCTUnwrap(buttons(in: overlay).first { $0.title == "Save" }).performClick(nil)

        let view = try startDrag(in: overlay)
        view.dragEnded(at: elsewhere(than: overlay), operation: [])
        outlive()
        XCTAssertTrue(overlay.isVisible)
    }
}

func thumbnail(in overlay: NSWindow) throws -> ClickableImageView {
    try XCTUnwrap(overlay.contentView?.subviews.compactMap { $0 as? ClickableImageView }.first)
}
