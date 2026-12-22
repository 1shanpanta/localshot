import AppKit
import XCTest
@testable import LocalShotLib

final class OverlayThumbnailTests: XCTestCase {
    private func thumbnailHeight(width: CGFloat, height: CGFloat) throws -> CGFloat {
        let overlay = QuickOverlayWindow(
            image: NSImage(size: NSSize(width: width, height: height)),
            screen: try XCTUnwrap(NSScreen.main),
            onCopy: {}, onAnnotate: {}, onSave: {}, onClose: {})
        let thumbnail = overlay.contentView?.subviews.first { $0 is NSImageView }
        return try XCTUnwrap(thumbnail).frame.height
    }

    func testWideCaptureCanStillBeGrabbed() throws {
        XCTAssertGreaterThanOrEqual(try thumbnailHeight(width: 2880, height: 48), 60)
    }
}
