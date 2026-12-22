import AppKit
import XCTest
@testable import LocalShotLib

/// A test process has no key window, so these send each menu action up the responder
/// chain from the first responder, which is the route AppKit takes from a menu item.
final class MainMenuTests: XCTestCase {
    private var canvas: Canvas!
    private var copies = 0
    private var saves = 0

    override func setUp() {
        _ = NSApplication.shared
        copies = 0
        saves = 0
        canvas = Canvas(image: makeImage(width: 200, height: 100), size: NSSize(width: 200, height: 100))
        canvas.view.onCopyRequest = { [unowned self] in copies += 1 }
        canvas.view.onSaveRequest = { [unowned self] in saves += 1 }
        canvas.window.makeFirstResponder(canvas.view)
        canvas.drag(NSPoint(x: 40, y: 20), NSPoint(x: 120, y: 70))
    }

    private var items: [NSMenuItem] {
        MainMenu.build().items.flatMap { $0.submenu?.items ?? [] }
    }

    @discardableResult
    private func choose(_ title: String) throws -> Bool {
        let item = try XCTUnwrap(items.first { $0.title == title })
        let responder = try XCTUnwrap(canvas.window.firstResponder)
        return responder.tryToPerform(try XCTUnwrap(item.action), with: item)
    }

    func testEachStandardShortcutHasAnItemForTheFocusedResponder() {
        XCTAssertEqual(
            items.map { "\($0.title) \($0.keyEquivalent)" },
            ["Save s", "Close w", "Undo z", "Cut x", "Copy c", "Paste v", "Select All a"])
        for item in items {
            XCTAssertNil(item.target, item.title)
            // Command alone, so that Cmd+Shift+Z does not undo.
            XCTAssertEqual(item.keyEquivalentModifierMask, .command, item.title)
        }
    }

    func testCanvasShortcutsReachTheCanvas() throws {
        try choose("Copy")
        try choose("Save")
        XCTAssertEqual([copies, saves], [1, 1])

        try choose("Undo")
        XCTAssertEqual(canvas.view.annotations.count, 0)
    }

    func testTheTextFieldKeepsItsOwnTextCommands() throws {
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))
        let editor = try XCTUnwrap(canvas.field?.currentEditor() as? NSTextView)

        XCTAssertTrue(try choose("Select All"))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 5))

        try choose("Undo")
        XCTAssertNotNil(canvas.field, "undo while typing must leave the field open")
        XCTAssertEqual(editor.string, "", "undo must reverse the typing")
        XCTAssertEqual(canvas.view.annotations.count, 1, "undo while typing must not touch the canvas")
    }

    func testSaveWhileTypingReachesTheCanvas() throws {
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))
        XCTAssertTrue(try choose("Save"))
        XCTAssertEqual(saves, 1)
    }

    func testCloseWhileTypingAsksTheWindowDelegate() throws {
        final class Delegate: NSObject, NSWindowDelegate {
            var asked = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool {
                asked += 1
                return false
            }
        }
        let delegate = Delegate()
        canvas.window.styleMask = [.titled, .closable]
        canvas.window.delegate = delegate
        try canvas.type("Hello", at: NSPoint(x: 20, y: 50))
        try choose("Close")
        XCTAssertEqual(delegate.asked, 1)
    }

    func testCommandShiftZUndoesNeitherInTheMenuNorOnTheCanvas() throws {
        final class Target: NSObject {
            var undos = 0
            @objc func undo(_ sender: Any?) { undos += 1 }
        }
        let target = Target()
        let menu = MainMenu.build()
        menu.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == "Undo" }?.target = target

        func key(_ flags: NSEvent.ModifierFlags, _ characters: String) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: canvas.window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 6))
        }
        let shifted = try key([.command, .shift], "Z")
        menu.performKeyEquivalent(with: shifted)
        canvas.view.keyDown(with: shifted)
        XCTAssertEqual(target.undos, 0)
        XCTAssertEqual(canvas.view.annotations.count, 1)

        menu.performKeyEquivalent(with: try key(.command, "z"))
        XCTAssertEqual(target.undos, 1)
    }
}
