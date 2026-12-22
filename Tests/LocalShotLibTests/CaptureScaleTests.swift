import AppKit
import XCTest
@testable import LocalShotLib

final class CaptureScaleTests: XCTestCase {
    func testAreaCropTakesTheSelectedPixelsAndKeepsThePointSize() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let width = Int(screen.frame.width) * 2
        let height = Int(screen.frame.height) * 2
        // Red exactly where the selection below lands: view points (10, 20, 100.5, 50) at 2x.
        let screenshot = makeImage(width: width, height: height, scale: 2) { ctx in
            ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 40, width: 201, height: 100))
        }

        var cropped: NSImage?
        let window = SelectionWindow(screenshot: screenshot, screen: screen, onSelected: { cropped = $0 }, onCancelled: {})
        let view = try XCTUnwrap(window.firstResponder as? NSView)
        let event = { (type: NSEvent.EventType, x: CGFloat, y: CGFloat) in
            NSEvent.mouseEvent(
                with: type, location: view.convert(NSPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, 10, 20))
        view.mouseUp(with: event(.leftMouseUp, 110.5, 70))
        window.close()

        let image = try XCTUnwrap(cropped)
        let pixels = Pixels(image)
        XCTAssertEqual(pixels.width, 201)
        XCTAssertEqual(pixels.height, 100)
        XCTAssertEqual(pixels.lit, 201 * 100)
        XCTAssertEqual(image.size, NSSize(width: 100.5, height: 50))
    }

    func testPNGOfARetinaImageKeepsItsPixelsAndPointSize() throws {
        let view = Canvas(image: makeImage(width: 400, height: 200, scale: 2), size: NSSize(width: 200, height: 100)).view
        let png = try XCTUnwrap(view.exportImage()?.pngData())
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))

        XCTAssertEqual(rep.pixelsWide, 400)
        XCTAssertEqual(rep.size, NSSize(width: 200, height: 100))
    }

    func testEditorCanvasIsSizedInPoints() throws {
        let editor = AnnotationWindow(image: makeImage(width: 800, height: 1200, scale: 2))
        let view = try XCTUnwrap(editor.contentView?.subviews.compactMap { $0 as? AnnotationView }.first)
        // 400x600 pt fits the display, so the canvas is not scaled.
        XCTAssertEqual(view.frame.width, 400)
        editor.close()
    }
}
