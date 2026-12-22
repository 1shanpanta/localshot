import AppKit
import XCTest
@testable import LocalShotLib

/// A window that AppKit releases on close is released again when its owner lets go.
/// That second release kills the test process, so a regression here is a crash, not a failed assert.
final class WindowLifetimeTests: XCTestCase {
    private let image = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }

    func testEditorSurvivesClose() {
        weak var closed: NSWindow?
        autoreleasepool {
            var window: AnnotationWindow? = AnnotationWindow(image: image)
            closed = window
            window?.close()
            XCTAssertNotNil(closed)
            window = nil
        }
    }

    func testSelectionSurvivesClose() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        weak var closed: NSWindow?
        autoreleasepool {
            var window: SelectionWindow? = SelectionWindow(
                screenshot: image, screen: screen, onSelected: { _ in }, onCancelled: {})
            closed = window
            window?.close()
            XCTAssertNotNil(closed)
            window = nil
        }
    }
}
