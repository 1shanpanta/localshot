import AppKit
import XCTest
@testable import LocalShotLib

final class TextToolTests: XCTestCase {
    /// Left and bottom edge (view points, y up) and width of the red text the view shows.
    private func ink(in canvas: Canvas) throws -> (left: CGFloat, bottom: CGFloat, right: CGFloat) {
        let view = canvas.view
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = try XCTUnwrap(rep.cgImage)
        let scale = CGFloat(image.width) / view.bounds.width
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        data.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        var minX = Int.max, maxX = -1, maxY = -1
        for y in 0..<image.height {
            for x in 0..<image.width {
                let i = (y * image.width + x) * 4
                // Red text only: the caret, the border and the focus colors are not red.
                guard data[i] > 150, data[i + 1] < 90, data[i + 2] < 90 else { continue }
                minX = min(minX, x); maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, 0, "no text on screen")
        return (CGFloat(minX) / scale, view.bounds.height - CGFloat(maxY + 1) / scale, CGFloat(maxX + 1) / scale)
    }

    /// Type a character at a time, then compare the open field with the committed text.
    /// "H" and "l" stand on the baseline, so the bottom of the ink is the baseline.
    private func assertTextStaysPut(
        image: NSSize, view: NSSize, click: NSPoint, text: String = "Hill", line: UInt = #line
    ) throws -> NSRect {
        let canvas = Canvas(image: makeImage(width: Int(image.width), height: Int(image.height)), size: view)
        try canvas.type(String(text.prefix(1)), at: click)
        let editor = try XCTUnwrap(canvas.field?.currentEditor() as? NSTextView)
        for character in text.dropFirst() {
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let typed = try ink(in: canvas)

        _ = canvas.view.exportImage()
        let committed = try ink(in: canvas)

        XCTAssertEqual(committed.left, typed.left, accuracy: 1, "left edge", line: line)
        XCTAssertEqual(committed.bottom, typed.bottom, accuracy: 1, "baseline", line: line)
        XCTAssertEqual(committed.right, typed.right, accuracy: 1, "right edge", line: line)
        return try XCTUnwrap(canvas.view.annotations.first).bounds
    }

    private func pressEscape(in canvas: Canvas) throws {
        let editor = try XCTUnwrap(canvas.field?.currentEditor() as? NSTextView)
        editor.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: canvas.window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
    }

    func testEscapeKeepsTypedTextAndGivesTheCanvasTheKeys() throws {
        let canvas = Canvas(image: makeImage(width: 400, height: 300), size: NSSize(width: 400, height: 300))
        try canvas.type("Hi", at: NSPoint(x: 100, y: 150))
        try pressEscape(in: canvas)

        XCTAssertNil(canvas.field)
        XCTAssertEqual(canvas.texts, ["Hi"])
        XCTAssertIdentical(canvas.window.firstResponder, canvas.view)
    }

    func testEscapeClosesAnEmptyFieldWithoutAnAnnotation() throws {
        let canvas = Canvas(image: makeImage(width: 400, height: 300), size: NSSize(width: 400, height: 300))
        canvas.view.activeTool = .text
        canvas.click(NSPoint(x: 100, y: 150))
        try pressEscape(in: canvas)

        XCTAssertNil(canvas.field)
        XCTAssertEqual(canvas.view.annotations.count, 0)
        XCTAssertFalse(canvas.view.hasUnsavedChanges)
    }

    func testAJapaneseWordNearTheRightEdgeShowsWholeBeforeItIsConfirmed() throws {
        let canvas = Canvas(image: makeImage(width: 400, height: 300), size: NSSize(width: 400, height: 300))
        canvas.view.activeTool = .text
        canvas.click(NSPoint(x: 370, y: 150))
        let field = try XCTUnwrap(canvas.field)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let word = "スクリーンショット"
        // One character at a time, as an input method adds them.
        for count in 1...word.count {
            editor.setMarkedText(
                String(word.prefix(count)), selectedRange: NSRange(location: count, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        let width = word.size(withAttributes: [.font: try XCTUnwrap(field.font)]).width
        // The part of the editor that is on screen, neither scrolled away nor past the view.
        let shown = editor.convert(editor.visibleRect, to: canvas.view).intersection(canvas.view.bounds)
        XCTAssertGreaterThanOrEqual(shown.width, width)
        XCTAssertEqual(editor.markedRange(), NSRange(location: 0, length: word.count))
        XCTAssertIdentical(field.currentEditor(), editor)
    }

    func testThePlaceholderShowsOnAWhiteImageInDarkMode() throws {
        let white = makeImage(width: 400, height: 300) { ctx in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let canvas = Canvas(image: white, size: NSSize(width: 400, height: 300))
        canvas.window.appearance = NSAppearance(named: .darkAqua)
        canvas.view.activeTool = .text
        canvas.click(NSPoint(x: 100, y: 150))

        let view = canvas.view
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let pixels = Pixels(try XCTUnwrap(rep.cgImage))
        // The placeholder is half of the red text color, so its green falls well below white.
        let reddish = (0..<pixels.height).reduce(0) { count, y in
            count + (0..<pixels.width).filter { pixels.red($0, y) > 200 && pixels.green($0, y) < 220 }.count
        }
        XCTAssertGreaterThan(reddish, 50)
    }

    func testTextInTheMiddleIsAtTheClick() throws {
        let size = NSSize(width: 400, height: 300)
        let bounds = try assertTextStaysPut(image: size, view: size, click: NSPoint(x: 100, y: 150))
        XCTAssertEqual(bounds.origin, NSPoint(x: 100, y: 138))
    }

    func testTextNearTheRightEdgeStaysAtTheClickWhenItFits() throws {
        let size = NSSize(width: 400, height: 300)
        let bounds = try assertTextStaysPut(image: size, view: size, click: NSPoint(x: 340, y: 150))
        XCTAssertEqual(bounds.minX, 340)
    }

    func testTextThatWouldPassTheRightEdgeEndsAtIt() throws {
        let size = NSSize(width: 400, height: 300)
        let bounds = try assertTextStaysPut(image: size, view: size, click: NSPoint(x: 390, y: 150))
        XCTAssertEqual(bounds.maxX, 400, accuracy: 0.01)
    }

    func testTextOnASmallCaptureStaysInsideIt() throws {
        // A 60x60 image in the minimum canvas covers x 130-190, y 270-330.
        let bounds = try assertTextStaysPut(
            image: NSSize(width: 60, height: 60), view: NSSize(width: 320, height: 600),
            click: NSPoint(x: 180, y: 300), text: "Hi")
        XCTAssertTrue(NSRect(x: 130, y: 270, width: 60, height: 60).contains(bounds), "\(bounds)")
    }

    func testTextNearTheBottomEdgeStaysInsideTheImage() throws {
        // A 200x40 image in a 200x600 view covers y 280-320.
        let bounds = try assertTextStaysPut(
            image: NSSize(width: 200, height: 40), view: NSSize(width: 200, height: 600),
            click: NSPoint(x: 100, y: 285))
        XCTAssertEqual(bounds.minY, 280)
    }
}