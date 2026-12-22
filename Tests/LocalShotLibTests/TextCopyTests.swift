import AppKit
import XCTest
@testable import LocalShotLib

/// Cmd+C goes to the views of the window first, and to the main menu only when none takes it.
final class TextCopyTests: XCTestCase {
    private var canvas: Canvas!
    private var copies = 0

    override func setUp() {
        _ = NSApplication.shared
        copies = 0
        canvas = Canvas(image: makeImage(width: 200, height: 100), size: NSSize(width: 200, height: 100))
        canvas.view.onCopyRequest = { [unowned self] in copies += 1 }
        canvas.window.makeFirstResponder(canvas.view)
    }

    private func commandC(in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
    }

    private func openEditor(_ text: String) throws -> NSTextView {
        try canvas.type(text, at: NSPoint(x: 20, y: 50))
        return try XCTUnwrap(canvas.field?.currentEditor() as? NSTextView)
    }

    func testCopyWithOnlyACaretCopiesTheImageOnce() throws {
        let window = AnnotationWindow(image: makeImage(width: 400, height: 300))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.pasteboard = NSPasteboard.withUniqueName()
        defer { window.pasteboard.releaseGlobally() }
        let view = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? AnnotationView }.first)
        view.activeTool = .text
        view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)))
        let field = try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("Hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        let before = window.pasteboard.changeCount

        XCTAssertTrue(window.performKeyEquivalent(with: try commandC(in: window)))

        // clearContents is the one step that raises the count, so a second copy raises it again.
        XCTAssertEqual(window.pasteboard.changeCount, before + 1)
        XCTAssertTrue(window.pasteboard.canReadObject(forClasses: [NSImage.self], options: nil))
        XCTAssertEqual(view.annotations.compactMap { ($0 as? TextAnnotation)?.text }, ["Hello"])
    }

    func testCopyWithSelectedTextStaysWithTheTextField() throws {
        let editor = try openEditor("Hello")
        editor.setSelectedRange(NSRange(location: 0, length: 3))

        XCTAssertFalse(canvas.window.performKeyEquivalent(with: try commandC(in: canvas.window)))
        XCTAssertEqual(copies, 0)
        XCTAssertNotNil(canvas.field, "the text must stay open")
    }

    func testCopyDuringACompositionDoesNothing() throws {
        let editor = try openEditor("a")
        editor.setMarkedText(
            "にほん", selectedRange: NSRange(location: 3, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        let marked = editor.markedRange()
        let event = try commandC(in: canvas.window)

        XCTAssertFalse(canvas.window.performKeyEquivalent(with: event))
        // AppKit sends the key on to the field editor when no key equivalent takes it.
        canvas.window.sendEvent(event)

        XCTAssertEqual(copies, 0)
        XCTAssertEqual(editor.markedRange(), marked)
        XCTAssertNotNil(canvas.field)
    }

    /// With no text field the menu item copies, so the view must not copy as well.
    func testCopyWithoutATextFieldIsLeftToTheMenu() throws {
        XCTAssertFalse(canvas.window.performKeyEquivalent(with: try commandC(in: canvas.window)))
        XCTAssertEqual(copies, 0)
    }
}
