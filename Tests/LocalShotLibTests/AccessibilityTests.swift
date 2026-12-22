import AppKit
import XCTest
@testable import LocalShotLib

/// Reads what an assistive app gets: the elements of the window's accessibility tree.
/// For a button that is its cell, not the view.
final class AccessibilityTests: XCTestCase {
    private func elements(under root: Any) -> [NSAccessibilityProtocol] {
        guard let element = root as? NSAccessibilityProtocol else { return [] }
        let children = element.accessibilityChildren() ?? []
        return [element] + children.flatMap { elements(under: $0) }
    }

    private func element(_ label: String, in window: NSWindow) throws -> NSAccessibilityProtocol {
        try XCTUnwrap(
            elements(under: window).first { $0.accessibilityLabel() == label },
            "no element named \(label)")
    }

    private func isOn(_ label: String, in window: NSWindow) throws -> Bool {
        let value = try XCTUnwrap(try element(label, in: window).accessibilityValue() as? NSNumber, label)
        return value.boolValue
    }

    func testEachSidebarChoiceHasANameAndAState() throws {
        _ = NSApplication.shared
        let editor = AnnotationWindow(image: makeImage(width: 800, height: 500))
        defer { editor.close() }
        let strokes = ["Stroke 1", "Stroke 2", "Stroke 3", "Stroke 5", "Stroke 8"]
        let tools = AnnotationToolType.allCases.map(\.label)

        for name in tools + defaultColorNames + strokes {
            XCTAssertEqual(try element(name, in: editor).accessibilityRole(), .radioButton, name)
        }
        func selected() throws -> [String] {
            try (tools + defaultColorNames + strokes).filter { try isOn($0, in: editor) }
        }
        XCTAssertEqual(try selected(), ["Rectangle", "Red", "Stroke 3"])

        for name in ["Arrow", "Blue", "Stroke 8"] {
            try XCTUnwrap(buttons(in: editor).first { $0.cell?.accessibilityLabel() == name }, name)
                .performClick(nil)
        }
        XCTAssertEqual(try selected(), ["Arrow", "Blue", "Stroke 8"])
    }

    func testTheThumbnailAndItsCloseButtonHaveNames() throws {
        _ = NSApplication.shared
        var annotated = 0
        let overlay = QuickOverlayWindow(
            image: makeImage(width: 200, height: 100), screen: try XCTUnwrap(NSScreen.main),
            onCopy: {}, onAnnotate: { annotated += 1 }, onSave: {}, onClose: {})
        overlay.isReleasedWhenClosed = false
        defer { overlay.close() }

        _ = try element("Close", in: overlay)
        XCTAssertTrue(try element("Annotate screenshot", in: overlay).accessibilityPerformPress())
        XCTAssertEqual(annotated, 1)
    }
}
