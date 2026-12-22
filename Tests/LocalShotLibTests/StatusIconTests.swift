import AppKit
import XCTest
@testable import LocalShotLib

final class StatusIconTests: XCTestCase {
    func testCheckmarkPointsDown() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 18, pixelsHigh: 18, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        StatusBarController.drawCheckIcon().draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()

        // Row 0 is the top row, so a larger number is lower on screen.
        func lowestInk(column: Int) -> Int? {
            (0..<18).last { (bitmap.colorAt(x: column, y: $0)?.alphaComponent ?? 0) > 0.5 }
        }
        let left = try XCTUnwrap(lowestInk(column: 4))
        let vertex = try XCTUnwrap(lowestInk(column: 7))
        let right = try XCTUnwrap(lowestInk(column: 13))
        XCTAssertGreaterThan(vertex, left)
        XCTAssertGreaterThan(left, right)
    }
}
