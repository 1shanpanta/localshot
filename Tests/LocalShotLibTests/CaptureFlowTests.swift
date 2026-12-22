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
        XCTAssertEqual(window.contentView?.acceptsFirstMouse(for: nil), true)
    }
}
