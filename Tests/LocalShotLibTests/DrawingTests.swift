import AppKit
import XCTest
@testable import LocalShotLib

final class DrawingTests: XCTestCase {
    private var canvas: Canvas!
    private let size = NSSize(width: 300, height: 200)

    override func setUp() {
        // 1 view point is 1 image pixel, and the image fills the view.
        canvas = Canvas(image: makeImage(width: 300, height: 200), size: size)
    }

    func testEveryBadgeColorHasAReadableNumber() throws {
        for (color, name) in zip(defaultColors, defaultColorNames) {
            canvas.view.clearAll()
            canvas.view.activeTool = .counter
            canvas.view.activeColor = color
            canvas.click(NSPoint(x: 100, y: 100))

            // The middle of the badge holds only the fill and the number.
            let pixels = try canvas.exportPixels()
            let values = (92..<108).flatMap { x in (92..<108).map { y in pixels.red(x, y) } }
            let low = try XCTUnwrap(values.min()), high = try XCTUnwrap(values.max())
            switch name {
            case "White": XCTAssertLessThan(low, 80, name)
            case "Black": XCTAssertGreaterThan(high, 200, name)
            default: XCTAssertEqual(high, 255, "\(name) keeps a white number")
            }
        }
    }
}
