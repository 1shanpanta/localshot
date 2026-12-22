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

    func testAFlatFillIsNotAnAnnotation() {
        for tool: AnnotationToolType in [.highlight, .blur] {
            canvas.view.activeTool = tool
            canvas.drag(NSPoint(x: 20, y: 20), NSPoint(x: 120, y: 20))
            canvas.drag(NSPoint(x: 20, y: 20), NSPoint(x: 20, y: 120))
            XCTAssertEqual(canvas.view.annotations.count, 0, tool.label)

            canvas.drag(NSPoint(x: 20, y: 20), NSPoint(x: 120, y: 24))
            XCTAssertEqual(canvas.view.annotations.count, 1, "a thin \(tool.label)")
            canvas.view.undo()
        }
    }

    func testAPencilStrokeDoesNotRoundLaterRectangles() throws {
        canvas.view.activeColor = .white
        canvas.view.activeStrokeWidth = 8
        canvas.view.activeTool = .freehand
        canvas.drag(NSPoint(x: 200, y: 150), NSPoint(x: 260, y: 160))
        canvas.view.activeTool = .rectangle
        canvas.drag(NSPoint(x: 50, y: 20), NSPoint(x: 150, y: 80))

        // The outermost pixel of the bottom left corner, which a round join leaves empty.
        XCTAssertGreaterThan(try canvas.exportPixels().red(46, 200 - 17), 200)
    }

    func testAnItemInsideAnEllipseCanBeSelected() {
        canvas.view.activeTool = .arrow
        canvas.drag(NSPoint(x: 120, y: 100), NSPoint(x: 180, y: 100))
        canvas.view.activeTool = .ellipse
        canvas.drag(NSPoint(x: 50, y: 20), NSPoint(x: 250, y: 180))

        canvas.view.activeTool = .select
        canvas.click(NSPoint(x: 150, y: 100))
        XCTAssertEqual(canvas.view.annotations.map(\.isSelected), [true, false])

        canvas.click(NSPoint(x: 50, y: 100))
        XCTAssertEqual(canvas.view.annotations.map(\.isSelected), [false, true], "the outline")
    }

    func testASmallEllipseIsSelectableAtItsCenter() {
        // At stroke 8 the inner radius of a 22 point ellipse is below zero.
        let ellipse = EllipseAnnotation(origin: .zero, size: NSSize(width: 22, height: 22), color: .red, strokeWidth: 8)
        XCTAssertTrue(ellipse.hitTest(point: NSPoint(x: 11, y: 11)))
    }

    func testBlurKeepsTheColorsOfAWideGamutCapture() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let flat = try XCTUnwrap(CGColor(colorSpace: p3, components: [1, 0.2, 0.1, 1]))
        canvas = Canvas(image: makeImage(width: 300, height: 200, space: p3) { ctx in
            ctx.setFillColor(flat)
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }, size: size)
        canvas.view.activeTool = .blur
        canvas.drag(NSPoint(x: 100, y: 50), NSPoint(x: 200, y: 150))

        // Flat content looks the same inside and outside the blur. The raw bytes are
        // compared, so no conversion hides a difference.
        let exported = try XCTUnwrap(canvas.view.exportImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        func components(_ x: Int, _ y: Int) throws -> [Int] {
            let data = try XCTUnwrap(exported.dataProvider?.data)
            let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
            let offset = y * exported.bytesPerRow + x * 4
            return (0..<4).map { Int(bytes[offset + $0]) }
        }
        for (inside, outside) in zip(try components(150, 100), try components(20, 20)) {
            XCTAssertEqual(inside, outside, accuracy: 2)
        }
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
