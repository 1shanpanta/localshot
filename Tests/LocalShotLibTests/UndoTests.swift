import AppKit
import XCTest
@testable import LocalShotLib

final class UndoTests: XCTestCase {
    private var canvas: Canvas!

    override func setUp() {
        // 1 view point is 1 image pixel, and the image fills the view.
        canvas = Canvas(image: makeImage(width: 300, height: 200), size: NSSize(width: 300, height: 200))
    }

    private var origins: [NSPoint] { canvas.view.annotations.map { $0.bounds.origin } }

    private func drawTwoRectangles() {
        canvas.drag(NSPoint(x: 20, y: 20), NSPoint(x: 80, y: 80))
        canvas.drag(NSPoint(x: 120, y: 20), NSPoint(x: 180, y: 80))
    }

    private func select(_ point: NSPoint) {
        canvas.view.activeTool = .select
        canvas.click(point)
    }

    private func pressDelete() throws {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)
        canvas.view.keyDown(with: try XCTUnwrap(event))
    }

    func testUndoRemovesTheLastAdd() {
        drawTwoRectangles()
        canvas.view.undo()
        XCTAssertEqual(origins, [NSPoint(x: 20, y: 20)])
    }

    func testUndoRestoresADeletedAnnotationInItsPlace() throws {
        drawTwoRectangles()
        select(NSPoint(x: 20, y: 50))
        try pressDelete()
        XCTAssertEqual(origins, [NSPoint(x: 120, y: 20)])

        canvas.view.undo()
        XCTAssertEqual(origins, [NSPoint(x: 20, y: 20), NSPoint(x: 120, y: 20)])
        XCTAssertFalse(canvas.view.annotations[0].isSelected)
    }

    func testUndoReversesAWholeDragInOneStep() throws {
        drawTwoRectangles()
        canvas.view.activeTool = .select
        let event = { (type: NSEvent.EventType, x: CGFloat) in
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0,
                windowNumber: self.canvas.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        canvas.view.mouseDown(with: event(.leftMouseDown, 20))
        canvas.view.mouseDragged(with: event(.leftMouseDragged, 40))
        canvas.view.mouseDragged(with: event(.leftMouseDragged, 70))
        canvas.view.mouseUp(with: event(.leftMouseUp, 70))
        XCTAssertEqual(origins[0], NSPoint(x: 70, y: 20))

        canvas.view.undo()
        XCTAssertEqual(origins, [NSPoint(x: 20, y: 20), NSPoint(x: 120, y: 20)])
    }

    func testAClickOnASelectionIsNotAnAction() {
        drawTwoRectangles()
        select(NSPoint(x: 20, y: 50))
        canvas.view.undo()
        XCTAssertEqual(origins, [NSPoint(x: 20, y: 20)])
    }

    func testUndoRestoresAClearedCanvas() {
        drawTwoRectangles()
        canvas.view.clearAll()
        XCTAssertEqual(canvas.view.annotations.count, 0)

        canvas.view.undo()
        XCTAssertEqual(origins, [NSPoint(x: 20, y: 20), NSPoint(x: 120, y: 20)])
    }

    func testCounterNumbersComeFromTheBadgesOnTheCanvas() {
        var numbers: [Int] { canvas.view.annotations.compactMap { ($0 as? CounterAnnotation)?.number } }
        canvas.view.activeTool = .counter
        for x in [30, 90, 150] { canvas.click(NSPoint(x: x, y: 100)) }
        canvas.view.undo()
        canvas.click(NSPoint(x: 210, y: 100))
        XCTAssertEqual(numbers, [1, 2, 3])

        canvas.view.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45)!)
        canvas.click(NSPoint(x: 270, y: 100))
        XCTAssertEqual(numbers, [1, 2, 3, 4])
    }

    func testAClickWithoutADragAddsNothing() {
        for tool: AnnotationToolType in [.rectangle, .ellipse, .arrow, .line, .freehand, .highlight, .blur] {
            canvas.view.activeTool = tool
            canvas.click(NSPoint(x: 100, y: 100))
            XCTAssertEqual(canvas.view.annotations.count, 0, tool.label)
        }
    }

    func testAnnotationsStayInsideTheImage() {
        // A 100x50 image centered in a 300x200 view covers x 100-200, y 75-125.
        canvas = Canvas(image: makeImage(width: 100, height: 50), size: NSSize(width: 300, height: 200))

        canvas.drag(NSPoint(x: 10, y: 10), NSPoint(x: 90, y: 60))
        canvas.view.activeTool = .counter
        canvas.click(NSPoint(x: 20, y: 20))
        canvas.view.activeTool = .text
        canvas.click(NSPoint(x: 20, y: 20))
        XCTAssertEqual(canvas.view.annotations.count, 0)
        XCTAssertNil(canvas.field)

        canvas.view.activeTool = .rectangle
        canvas.drag(NSPoint(x: 120, y: 90), NSPoint(x: 290, y: 190))
        XCTAssertEqual(canvas.view.annotations[0].bounds, NSRect(x: 120, y: 90, width: 80, height: 35))

        canvas.view.activeTool = .select
        canvas.drag(NSPoint(x: 120, y: 100), NSPoint(x: 0, y: 0))
        XCTAssertEqual(canvas.view.annotations[0].bounds.origin, NSPoint(x: 100, y: 65))
    }

    func testTheCanvasDoesNotPaintPastTheImage() throws {
        canvas = Canvas(image: makeImage(width: 100, height: 50), size: NSSize(width: 300, height: 200))
        canvas.view.activeTool = .rectangle
        canvas.view.activeColor = .white
        canvas.view.activeStrokeWidth = 8
        canvas.drag(NSPoint(x: 100, y: 75), NSPoint(x: 200, y: 125))

        let rep = try XCTUnwrap(canvas.view.bitmapImageRepForCachingDisplay(in: canvas.view.bounds))
        canvas.view.cacheDisplay(in: canvas.view.bounds, to: rep)
        let pixels = Pixels(try XCTUnwrap(rep.cgImage))
        let scale = pixels.width / 300

        XCTAssertGreaterThan(pixels.red(102 * scale, 100 * scale), 200, "the stroke inside the image")
        XCTAssertLessThan(pixels.red(98 * scale, 100 * scale), 60, "the stroke in the margin")
    }
}
