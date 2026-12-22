import AppKit
import XCTest
@testable import LocalShotLib

/// Runs the real capture flow with the screen grab and the window ordering replaced.
final class CaptureFlowTests: XCTestCase {
    private let image = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }
    private var app: AppDelegate!
    private var grabs = 0
    private var selections: [SelectionWindow] = []

    override func setUp() {
        _ = NSApplication.shared
        grabs = 0
        selections = []
        app = AppDelegate()
        app.hasScreenAccess = { true }
        app.grabScreen = { [unowned self] _ in
            grabs += 1
            return image
        }
        app.presentSelection = { [unowned self] in selections.append($0) }
    }

    /// Longer than the delay before a capture.
    private func wait() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }

    private func pressEscape(in window: NSWindow) throws {
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
    }

    func testOneSelectionAtATime() throws {
        app.captureArea()
        app.captureArea()
        wait()
        app.captureArea()
        app.captureFullScreen()
        wait()
        XCTAssertEqual(selections.count, 1)
        XCTAssertEqual(grabs, 1)

        // Esc must reach the view before any click, and free the next capture.
        try pressEscape(in: try XCTUnwrap(selections.first))
        app.captureArea()
        wait()
        XCTAssertEqual(selections.count, 2)
    }

    func testThumbnailIsGoneWhenTheNextCaptureReadsTheScreen() {
        var thumbnailsAtGrab: [Int] = []
        app.grabScreen = { [unowned self] _ in
            thumbnailsAtGrab.append(NSApp.windows.filter { $0 is QuickOverlayWindow && $0.isVisible }.count)
            return image
        }
        app.captureFullScreen()
        wait()
        app.captureFullScreen()
        wait()
        app.captureArea()
        wait()
        XCTAssertEqual(thumbnailsAtGrab, [0, 0, 0])
    }

    func testEachAttemptWithoutPermissionShowsOneAlert() {
        var alerts = 0
        var queueDrainedDuringAlert = false
        app.hasScreenAccess = { false }
        app.requestScreenAccess = {}
        app.presentPermissionAlert = { [unowned self] in
            alerts += 1
            guard alerts == 1 else { return }
            // A press while the alert is open: it must run now and be dropped.
            DispatchQueue.main.async {
                queueDrainedDuringAlert = true
                self.app.captureFullScreen()
            }
            wait()
        }
        app.captureFullScreen()
        wait()
        wait()
        XCTAssertTrue(queueDrainedDuringAlert)
        XCTAssertEqual(alerts, 1)

        app.captureArea()
        wait()
        XCTAssertEqual(alerts, 2)
        XCTAssertEqual(grabs, 0)
    }

    func testAFailedGrabWithAccessShowsItsOwnAlert() {
        var permissionAlerts = 0
        var failureAlerts = 0
        app.grabScreen = { _ in nil }
        app.presentPermissionAlert = { permissionAlerts += 1 }
        app.presentCaptureFailureAlert = { [unowned self] in
            failureAlerts += 1
            guard failureAlerts == 1 else { return }
            // A press while the alert is open is dropped.
            DispatchQueue.main.async { self.app.captureFullScreen() }
            wait()
        }
        app.captureFullScreen()
        wait()
        wait()
        XCTAssertEqual(failureAlerts, 1)
        XCTAssertEqual(permissionAlerts, 0)

        app.captureArea()
        wait()
        XCTAssertEqual(failureAlerts, 2)
    }

    func testNoCaptureWhileAnAlertIsOpen() {
        let alert = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.titled], backing: .buffered, defer: false)
        alert.isReleasedWhenClosed = false
        let session = NSApp.beginModalSession(for: alert)
        defer {
            NSApp.endModalSession(session)
            alert.close()
        }
        app.captureArea()
        wait()
        XCTAssertEqual(grabs, 0)
    }

    /// Without these, a hotkey press in another app gives an overlay with no focus.
    func testSelectionTakesInputWhileAnotherAppIsActive() throws {
        app.captureArea()
        wait()
        let window = try XCTUnwrap(selections.first)
        XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(window.hidesOnDeactivate)
        let content = try XCTUnwrap(window.contentView)
        let clicked = content.hitTest(NSPoint(x: content.bounds.midX, y: content.bounds.midY))
        XCTAssertEqual(clicked?.acceptsFirstMouse(for: nil), true)
    }

    private func drag(in window: NSWindow, from: NSPoint, to: NSPoint, release: Bool) throws {
        let view = try XCTUnwrap(window.firstResponder as? NSView)
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, from))
        view.mouseDragged(with: try event(.leftMouseDragged, to))
        if release { view.mouseUp(with: try event(.leftMouseUp, to)) }
    }

    func testASelectionThatLosesKeyFocusEndsAndFreesTheNextCapture() throws {
        app.captureArea()
        wait()
        let first = try XCTUnwrap(selections.first)
        first.resignKey()
        wait()
        app.captureArea()
        wait()
        XCTAssertEqual(selections.count, 2)

        // A late call from the old selection must leave the new one open.
        first.resignKey()
        wait()
        app.captureArea()
        wait()
        XCTAssertEqual(selections.count, 2)
    }

    func testACompletedSelectionShowsItsThumbnailAlsoWhenItResignsKey() throws {
        defer { NSApp.windows.filter { $0 is QuickOverlayWindow }.forEach { $0.close() } }
        NSApp.windows.filter { $0 is QuickOverlayWindow }.forEach { $0.close() }
        app.captureArea()
        wait()
        let window = try XCTUnwrap(selections.first)
        try drag(in: window, from: NSPoint(x: 10, y: 10), to: NSPoint(x: 90, y: 60), release: true)
        // AppKit can do this during orderOut.
        window.resignKey()
        wait()
        XCTAssertEqual(NSApp.windows.filter { $0 is QuickOverlayWindow && $0.isVisible }.count, 1)
    }

    /// The backdrop layer with the drawn selection over it, at 2 pixels per point, as the
    /// window server stacks them. `render(in:)` cannot do this: it draws both into one surface.
    private func composite(backdrop: NSView, selection: NSView) throws -> Pixels {
        let contents = try XCTUnwrap(backdrop.layer?.contents) as! CGImage
        let rep = try XCTUnwrap(selection.bitmapImageRepForCachingDisplay(in: selection.bounds))
        selection.cacheDisplay(in: selection.bounds, to: rep)
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: Int(selection.bounds.width) * 2, height: Int(selection.bounds.height) * 2,
            bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.scaleBy(x: 2, y: 2)
        ctx.draw(contents, in: backdrop.frame)
        ctx.draw(try XCTUnwrap(rep.cgImage), in: selection.frame)
        return Pixels(try XCTUnwrap(ctx.makeImage()))
    }

    func testADragShowsTheUndimmedScreenshotInItsPlaceAndDoesNotPaintItAgain() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let size = screen.frame.size
        // A 2x screenshot, red in view points (100, 200, 100, 80) and gray elsewhere.
        let screenshot = makeImage(width: Int(size.width) * 2, height: Int(size.height) * 2, scale: 2) { ctx in
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 200, y: 400, width: 200, height: 160))
        }
        let gray = Pixels(screenshot).red(0, 0)
        app.grabScreen = { _ in screenshot }
        app.captureArea()
        wait()
        let window = try XCTUnwrap(selections.first)
        try drag(in: window, from: NSPoint(x: 100, y: 200), to: NSPoint(x: 300, y: 280), release: false)

        let content = try XCTUnwrap(window.contentView)
        let view = try XCTUnwrap(window.firstResponder as? NSView)
        let backdrop = try XCTUnwrap(content.subviews.first)
        XCTAssertTrue(content.subviews.last === view, "the selection is above the screenshot")

        let shown = try composite(backdrop: backdrop, selection: view)
        func red(_ x: Int, _ y: Int) -> Int { shown.red(x * 2, (Int(size.height) - y) * 2) }
        // Gray that the dim layer covers, read at a place with no selection near it.
        let dimmed = red(600, 500)
        XCTAssertLessThan(dimmed, 100)
        XCTAssertGreaterThan(red(102, 202), 240, "selected red from the bottom left corner, not dimmed")
        XCTAssertGreaterThan(red(198, 278), 240, "up to the top right corner")
        XCTAssertEqual(red(250, 240), gray, accuracy: 3, "selected gray, not dimmed")
        XCTAssertEqual(red(150, 195), dimmed, accuracy: 3, "red does not reach below")
        XCTAssertEqual(red(150, 320), dimmed, accuracy: 3, "or above")

        // What a drag frame paints has no screenshot in it.
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let selected = rep.colorAt(x: Int(150 * scale), y: Int((size.height - 240) * scale))
        XCTAssertEqual(selected?.alphaComponent, 0)
    }
}
