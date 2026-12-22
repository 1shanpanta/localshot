import AppKit
import XCTest
@testable import LocalShotLib

final class HitTestTests: XCTestCase {
    /// What the Select tool can pick up, for each shape: points on it and points off it.
    func testEachShapeIsHitOnItAndNotBesideIt() {
        let origin = NSPoint(x: 100, y: 100), size = NSSize(width: 100, height: 60)
        let end = NSPoint(x: 200, y: 160)
        let pencil = FreehandAnnotation(color: .red, strokeWidth: 3)
        pencil.points = [origin, NSPoint(x: 200, y: 100), end]

        // The diagonal of the arrow and the line passes through (150, 130).
        let cases: [(name: String, shape: Annotation, hits: [NSPoint], misses: [NSPoint])] = [
            ("rectangle", RectAnnotation(origin: origin, size: size, color: .red, strokeWidth: 3),
             [NSPoint(x: 100, y: 130), NSPoint(x: 150, y: 165)],
             [NSPoint(x: 150, y: 130), NSPoint(x: 90, y: 130)]),
            ("ellipse", EllipseAnnotation(origin: origin, size: size, color: .red, strokeWidth: 3),
             [NSPoint(x: 100, y: 130), NSPoint(x: 150, y: 165)],
             [NSPoint(x: 150, y: 130), NSPoint(x: 102, y: 102), NSPoint(x: 90, y: 130)]),
            ("arrow", ArrowAnnotation(start: origin, end: end, color: .red, strokeWidth: 3),
             [NSPoint(x: 150, y: 130), origin, end],
             [NSPoint(x: 150, y: 150), NSPoint(x: 220, y: 172)]),
            ("line", LineAnnotation(start: origin, end: end, color: .red, strokeWidth: 3),
             [NSPoint(x: 150, y: 130), origin, end],
             [NSPoint(x: 150, y: 150), NSPoint(x: 220, y: 172)]),
            ("text", TextAnnotation(origin: origin, text: "Hello", color: .red, fontSize: 20),
             [NSPoint(x: 120, y: 112)],
             [NSPoint(x: 90, y: 112), NSPoint(x: 120, y: 135)]),
            ("pencil", pencil,
             [NSPoint(x: 150, y: 100), NSPoint(x: 200, y: 140)],
             [NSPoint(x: 150, y: 130)]),
            ("highlight", HighlightAnnotation(origin: origin, size: size, color: .red),
             [NSPoint(x: 150, y: 130)],
             [NSPoint(x: 90, y: 130), NSPoint(x: 150, y: 175)]),
            ("blur", BlurAnnotation(origin: origin, size: size),
             [NSPoint(x: 150, y: 130)],
             [NSPoint(x: 90, y: 130), NSPoint(x: 150, y: 175)]),
            ("counter", CounterAnnotation(center: origin, number: 1, color: .red),
             [origin, NSPoint(x: 115, y: 100)],
             // Inside the square around the badge, but outside its circle.
             [NSPoint(x: 118, y: 118), NSPoint(x: 130, y: 100)])
        ]

        for test in cases {
            for point in test.hits { XCTAssertTrue(test.shape.hitTest(point: point), "\(test.name) \(point)") }
            for point in test.misses { XCTAssertFalse(test.shape.hitTest(point: point), "\(test.name) \(point)") }
        }
    }
}
