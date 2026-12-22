import AppKit
import XCTest
@testable import LocalShotLib

final class BlurTests: XCTestCase {
    private var provider: WhiteProvider?

    /// Samples come from a white image while the content under the blur is black, so any
    /// darkness left inside the blurred area is original content that shows through.
    private final class WhiteProvider: BlurImageProvider {
        let imageForBlur: NSImage?
        let imageDrawRectForBlur: NSRect

        init(rect: NSRect) {
            imageForBlur = makeImage(width: 100, height: 100) { ctx in
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            }
            imageDrawRectForBlur = rect
        }
    }

    /// Darkest red value in the pixels that lie fully inside `rect` (view points) at `scale`.
    private func darkest(rect: NSRect, scale: CGFloat, imageRect: NSRect) throws -> Int {
        let side = Int((100 * scale).rounded(.up))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.scaleBy(x: scale, y: scale)

        let blur = BlurAnnotation(origin: rect.origin, size: rect.size)
        provider = WhiteProvider(rect: imageRect)
        blur.sourceImageProvider = provider
        blur.draw(in: ctx, viewBounds: NSRect(x: 0, y: 0, width: 100, height: 100))

        let pixels = Pixels(try XCTUnwrap(ctx.makeImage()))
        var result = 255
        for x in Int((rect.minX * scale).rounded(.up))..<Int(rect.maxX * scale) {
            for y in Int((rect.minY * scale).rounded(.up))..<Int(rect.maxY * scale) {
                result = min(result, pixels.red(x, side - 1 - y))
            }
        }
        return result
    }

    func testNoOriginalPixelShowsThroughAtFractionalScales() throws {
        let full = NSRect(x: 0, y: 0, width: 100, height: 100)
        for scale: CGFloat in [1, 1.37, 2, 2.354, 3.1] {
            for offset: CGFloat in [0, 0.3, 0.5] {
                let rect = NSRect(x: 7 + offset, y: 9 + offset, width: 73, height: 61)
                XCTAssertEqual(try darkest(rect: rect, scale: scale, imageRect: full), 255, "scale \(scale) offset \(offset)")
            }
        }
    }

    func testBlocksThatHangOverTheImageEdgeStillCoverIt() throws {
        // Blocks start at 4, 14, ... 54. The block at 54 is centered at 59, outside an image
        // that ends at 58, and still covers four of its points.
        let imageRect = NSRect(x: 0, y: 0, width: 58, height: 58)
        let inside = NSRect(x: 4, y: 4, width: 54, height: 54)
        let blur = NSRect(x: 4, y: 4, width: 70, height: 70)
        let side = 100
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let annotation = BlurAnnotation(origin: blur.origin, size: blur.size)
        provider = WhiteProvider(rect: imageRect)
        annotation.sourceImageProvider = provider
        annotation.draw(in: ctx, viewBounds: NSRect(x: 0, y: 0, width: side, height: side))

        let pixels = Pixels(try XCTUnwrap(ctx.makeImage()))
        for x in Int(inside.minX)..<Int(inside.maxX) {
            XCTAssertEqual(pixels.red(x, side - 1 - Int(inside.maxY - 1)), 255, "x \(x)")
        }
    }
}
