import AppKit
import XCTest
@testable import LocalShotLib

final class SidebarTests: XCTestCase {
    private var editor: AnnotationWindow!

    override func setUp() {
        _ = NSApplication.shared
        editor = AnnotationWindow(image: makeImage(width: 800, height: 500))
    }

    override func tearDown() {
        editor.close()
    }

    private var tools: [NSButton] {
        buttons(in: editor).filter { button in
            AnnotationToolType.allCases.contains { button.title == "  \($0.label)" }
        }
    }

    private var swatches: [NSButton] {
        buttons(in: editor).filter { $0.title.isEmpty && $0.frame.width == 18 }
    }

    private var strokes: [NSButton] {
        buttons(in: editor).filter { $0.title.isEmpty && $0.frame.width == 26 }
    }

    private var highlightedTools: [String] {
        tools.filter { $0.layer?.backgroundColor != nil }.map { $0.title }
    }

    private var ringedColors: [Int] {
        swatches.filter { ($0.layer?.borderWidth ?? 0) > 0 }.map(\.tag)
    }

    private var highlightedStrokes: [Int] {
        strokes.filter { $0.layer?.backgroundColor != nil }.map(\.tag)
    }

    private func press(_ characters: String, keyCode: UInt16) throws {
        let canvas = try XCTUnwrap(editor.firstResponder as? AnnotationView)
        canvas.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: editor.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)))
    }

    func testTheDefaultToolColorAndStrokeAreMarked() {
        XCTAssertEqual(highlightedTools, ["  Rectangle"])
        XCTAssertEqual(ringedColors, [0])
        XCTAssertEqual(highlightedStrokes, [3])
    }

    func testTheSidebarFollowsToolKeysAndEscape() throws {
        try press("a", keyCode: 0)
        XCTAssertEqual(highlightedTools, ["  Arrow"])
        try press("\u{1b}", keyCode: 53)
        XCTAssertEqual(highlightedTools, ["  Select"])
    }

    func testTheRingShowsOnTheWhiteSwatch() throws {
        let white = try XCTUnwrap(swatches.first { $0.tag == defaultColors.firstIndex(of: .white) })
        white.performClick(nil)
        XCTAssertEqual(ringedColors, [white.tag])
        XCTAssertNotEqual(white.layer?.borderColor, white.layer?.backgroundColor)
    }
}
