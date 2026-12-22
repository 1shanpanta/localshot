import AppKit
import XCTest
@testable import LocalShotLib

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// An image of `width` x `height` pixels whose point size is `pixels / scale`.
func makeImage(
    width: Int,
    height: Int,
    scale: CGFloat = 1,
    space: CGColorSpace = sRGB,
    paint: (CGContext) -> Void = { _ in }
) -> NSImage {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    paint(ctx)
    return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
}

/// RGBA bytes of an image, read back in sRGB. Row 0 is the top row.
struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = data
    }

    init(_ image: NSImage) {
        self.init(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
    }

    func red(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * width + x) * 4]) }

    func green(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * width + x) * 4 + 1]) }

    /// Pixels that are not black.
    var lit: Int {
        stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 40 || bytes[$0 + 1] > 40 || bytes[$0 + 2] > 40 }.count
    }

    func differs(from other: Pixels) -> Bool { bytes != other.bytes }
}

/// An AnnotationView in an offscreen window, driven through its real event handlers.
final class Canvas {
    let view: AnnotationView
    let window: NSWindow

    init(image: NSImage, size: NSSize) {
        view = AnnotationView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    func click(_ point: NSPoint) {
        view.mouseDown(with: mouse(.leftMouseDown, point))
        view.mouseUp(with: mouse(.leftMouseUp, point))
    }

    func drag(_ from: NSPoint, _ to: NSPoint) {
        view.mouseDown(with: mouse(.leftMouseDown, from))
        view.mouseDragged(with: mouse(.leftMouseDragged, to))
        view.mouseUp(with: mouse(.leftMouseUp, to))
    }

    var field: NSTextField? { view.subviews.compactMap { $0 as? NSTextField }.first }

    /// Open the text field at `point` and type into it, without pressing Return.
    func type(_ text: String, at point: NSPoint) throws {
        view.activeTool = .text
        click(point)
        let editor = try XCTUnwrap(field?.currentEditor() as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    var texts: [String] { view.annotations.compactMap { ($0 as? TextAnnotation)?.text } }

    func exportPixels() throws -> Pixels {
        Pixels(try XCTUnwrap(view.exportImage()))
    }
}
