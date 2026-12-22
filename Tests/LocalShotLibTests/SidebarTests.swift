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

    /// The controls of the sidebar, in its own coordinates.
    private func controlFrames(in window: NSWindow) throws -> [NSRect] {
        let sidebar = try XCTUnwrap(window.contentView?.subviews.first { !($0 is AnnotationView) })
        return buttons(in: window).map { $0.convert($0.bounds, to: sidebar) }
    }

    /// Rows get shorter only on a short display.
    func testToolRowsKeepTheirSizeAtNormalHeights() {
        for (height, row) in [(CGFloat(590), CGFloat(28)), (530, 22)] {
            let window = AnnotationWindow(
                image: makeImage(width: 800, height: 500),
                visibleFrame: NSRect(x: 0, y: 70, width: 1280, height: height))
            defer { window.close() }
            let rows = buttons(in: window).filter { $0.frame.width == 164 }.map(\.frame.height)
            XCTAssertEqual(rows, Array(repeating: row, count: AnnotationToolType.allCases.count), "\(height)")
        }
    }

    /// 1280x800 less the menu bar and a Dock, then less a large Dock, a shorter screen,
    /// and 1024x640 with a Dock.
    func testTheEditorFitsTheVisibleAreaWithNoOverlappingControls() throws {
        for height: CGFloat in [705, 647, 590, 530] {
            let visible = NSRect(x: 0, y: 70, width: 1280, height: height)
            for size in [NSSize(width: 100, height: 100), NSSize(width: 1280, height: 800),
                         NSSize(width: 400, height: 2000), NSSize(width: 3000, height: 200)] {
                let window = AnnotationWindow(
                    image: makeImage(width: Int(size.width), height: Int(size.height)), visibleFrame: visible)
                defer { window.close() }
                XCTAssertTrue(visible.contains(window.frame), "\(size) on \(height): \(window.frame)")

                let content = try XCTUnwrap(window.contentView)
                let sidebar = try XCTUnwrap(content.subviews.first { !($0 is AnnotationView) })
                let frames = try controlFrames(in: window)
                XCTAssertEqual(frames.count, 10 + 8 + 5 + 4)
                for (index, frame) in frames.enumerated() {
                    XCTAssertTrue(sidebar.bounds.contains(frame), "\(frame) on \(height)")
                    for other in frames.dropFirst(index + 1) {
                        XCTAssertFalse(frame.intersects(other), "\(frame) and \(other) on \(height)")
                    }
                }
            }
        }
    }

    func testClicksPassThroughTheCopyFlash() throws {
        editor.pasteboard = NSPasteboard.withUniqueName()
        defer { editor.pasteboard.releaseGlobally() }
        let content = try XCTUnwrap(editor.contentView)
        let canvas = try XCTUnwrap(editor.firstResponder as? AnnotationView)
        let save = try XCTUnwrap(buttons(in: editor).first { $0.title == "Save" })
        let views = content.subviews.count

        canvas.onCopyRequest?()

        XCTAssertEqual(content.subviews.count, views + 1, "no flash to click through")
        XCTAssertTrue(content.hitTest(NSPoint(x: canvas.frame.midX, y: canvas.frame.midY)) === canvas)
        XCTAssertTrue(content.hitTest(save.convert(NSPoint(x: 40, y: 15), to: content)) === save)
    }

    func testTheRingShowsOnTheWhiteSwatch() throws {
        let white = try XCTUnwrap(swatches.first { $0.tag == defaultColors.firstIndex(of: .white) })
        white.performClick(nil)
        XCTAssertEqual(ringedColors, [white.tag])
        XCTAssertNotEqual(white.layer?.borderColor, white.layer?.backgroundColor)
    }
}
