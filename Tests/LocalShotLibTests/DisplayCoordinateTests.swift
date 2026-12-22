import XCTest
@testable import LocalShotLib

/// NSScreen frames start at the bottom left of the primary display, CG rects at its top left.
final class DisplayCoordinateTests: XCTestCase {
    private func cgRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        ScreenCaptureManager.cgRect(for: CGRect(x: x, y: y, width: width, height: height), primaryHeight: 1000)
    }

    func testDisplaysAroundThePrimary() {
        XCTAssertEqual(cgRect(0, 0, 1600, 1000), CGRect(x: 0, y: 0, width: 1600, height: 1000), "primary")
        XCTAssertEqual(cgRect(100, 1000, 1200, 800), CGRect(x: 100, y: -800, width: 1200, height: 800), "above")
        XCTAssertEqual(cgRect(0, -700, 1200, 700), CGRect(x: 0, y: 1000, width: 1200, height: 700), "below")
        XCTAssertEqual(cgRect(-1920, 200, 1920, 1080), CGRect(x: -1920, y: -280, width: 1920, height: 1080), "left")
        XCTAssertEqual(cgRect(1600, -100, 1280, 720), CGRect(x: 1600, y: 380, width: 1280, height: 720), "right")
    }
}
