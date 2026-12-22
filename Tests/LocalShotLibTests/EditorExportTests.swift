import AppKit
import XCTest
@testable import LocalShotLib

final class EditorExportTests: XCTestCase {
    private let size = NSSize(width: 200, height: 100)

    func testExportKeepsPixelSizePointSizeAndColorSpace() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        for scale: CGFloat in [1, 2] {
            let canvas = Canvas(image: makeImage(width: 401, height: 201, scale: scale, space: p3), size: size)
            let exported = try XCTUnwrap(canvas.view.exportImage())
            let cgImage = try XCTUnwrap(exported.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(cgImage.width, 401)
            XCTAssertEqual(cgImage.height, 201)
            XCTAssertEqual(cgImage.colorSpace?.name, p3.name)
            XCTAssertEqual(exported.size, NSSize(width: 401 / scale, height: 201 / scale))
        }
    }

    func testAnnotationsLandOnTheirPixelsWhenPointsDifferFromPixels() throws {
        // 200x100 pt at 2x fills the view exactly, so one view point is two pixels.
        let canvas = Canvas(image: makeImage(width: 400, height: 200, scale: 2), size: size)
        canvas.view.activeTool = .highlight
        canvas.view.activeColor = .white
        canvas.drag(NSPoint(x: 10, y: 10), NSPoint(x: 50, y: 30))

        let pixels = try canvas.exportPixels()
        XCTAssertEqual(pixels.lit, 80 * 40)
        XCTAssertGreaterThan(pixels.red(21, 200 - 21), 40)
        XCTAssertGreaterThan(pixels.red(98, 200 - 58), 40)
    }

    func testExportHasNoSelectionHandles() throws {
        let canvas = Canvas(image: makeImage(width: 200, height: 100), size: size)
        canvas.drag(NSPoint(x: 40, y: 20), NSPoint(x: 120, y: 70))
        let unselected = try canvas.exportPixels()

        canvas.view.activeTool = .select
        canvas.click(NSPoint(x: 40, y: 45))
        XCTAssertTrue(canvas.view.annotations[0].isSelected)

        XCTAssertFalse(try canvas.exportPixels().differs(from: unselected))
        XCTAssertTrue(canvas.view.annotations[0].isSelected, "export must not drop the selection")
    }

    func testExportIncludesTypedTextOneTime() throws {
        let canvas = Canvas(image: makeImage(width: 200, height: 100), size: size)
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))

        XCTAssertGreaterThan(try canvas.exportPixels().lit, 0)
        XCTAssertEqual(canvas.texts, ["Hello"])
        XCTAssertNil(canvas.field)
    }

    func testTextIsAddedOneTimeWhenAClickEndsTheEdit() throws {
        let canvas = Canvas(image: makeImage(width: 200, height: 100), size: size)
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))
        canvas.view.activeTool = .select
        canvas.click(NSPoint(x: 190, y: 5))

        XCTAssertEqual(canvas.texts, ["Hello"])
    }

    func testUndoWhileTypingRemovesTheTypedText() throws {
        let canvas = Canvas(image: makeImage(width: 200, height: 100), size: size)
        canvas.drag(NSPoint(x: 40, y: 20), NSPoint(x: 120, y: 70))
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))
        canvas.view.undo()

        XCTAssertEqual(canvas.view.annotations.count, 1)
        XCTAssertEqual(canvas.texts, [])
    }

    func testTextInTheOpenFieldCountsAsUnsaved() throws {
        let editor = AnnotationWindow(image: makeImage(width: 800, height: 1200, scale: 2))
        let view = try XCTUnwrap(editor.contentView?.subviews.compactMap { $0 as? AnnotationView }.first)
        XCTAssertFalse(editor.hasUnsavedAnnotations)

        view.activeTool = .text
        view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: editor.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)))
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first)
        (field.currentEditor() as? NSTextView)?.insertText("Hi", replacementRange: NSRange(location: NSNotFound, length: 0))

        XCTAssertTrue(editor.hasUnsavedAnnotations)
        editor.close()
    }
}
