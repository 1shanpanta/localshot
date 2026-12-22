import AppKit
import XCTest
@testable import LocalShotLib

/// A key press as a given layout reports it: the key position and what the layout types
/// there, independent of the layout of the machine that runs the test.
private final class Key: NSEvent {
    private var code: UInt16 = 0
    private var typed = ""
    private var command = ""
    private var flags: NSEvent.ModifierFlags = []

    convenience init(_ code: UInt16, typed: String, command: String? = nil, flags: NSEvent.ModifierFlags = []) {
        self.init()
        self.code = code
        self.typed = typed
        self.command = command ?? typed
        self.flags = flags
    }

    override var keyCode: UInt16 { code }
    override var modifierFlags: NSEvent.ModifierFlags { flags }
    override var charactersIgnoringModifiers: String? { typed }
    override func characters(byApplyingModifiers modifiers: NSEvent.ModifierFlags) -> String? { command }
}

final class KeyShortcutTests: XCTestCase {
    private var canvas: Canvas!
    private var copies = 0
    private var saves = 0

    override func setUp() {
        canvas = Canvas(image: makeImage(width: 200, height: 100), size: NSSize(width: 200, height: 100))
        canvas.view.onCopyRequest = { [unowned self] in copies += 1 }
        canvas.view.onSaveRequest = { [unowned self] in saves += 1 }
        canvas.drag(NSPoint(x: 40, y: 20), NSPoint(x: 120, y: 70))
    }

    private func press(_ key: Key) {
        canvas.view.keyDown(with: key)
    }

    func testCommandShortcutsFollowTheTypedLetterOnAzerty() {
        // French: Z sits on the US W key, so this is undo and must not close the window.
        press(Key(13, typed: "z", flags: .command))
        XCTAssertEqual(canvas.view.annotations.count, 0)

        press(Key(8, typed: "c", flags: .command))
        press(Key(1, typed: "s", flags: .command))
        XCTAssertEqual([copies, saves], [1, 1])
    }

    func testCommandShortcutsWorkOnANonLatinLayout() {
        // Russian types Cyrillic without Command and Latin with it.
        press(Key(6, typed: "я", command: "z", flags: .command))
        XCTAssertEqual(canvas.view.annotations.count, 0)
    }

    func testToolKeysFollowTheTypedLetter() {
        press(Key(12, typed: "a")) // French: A sits on the US Q key.
        XCTAssertEqual(canvas.view.activeTool, .arrow)

        press(Key(0, typed: "q")) // The US A key types Q there, which is no tool.
        XCTAssertEqual(canvas.view.activeTool, .arrow)
    }

    func testToolKeysFallBackToThePositionForNonLatinLetters() {
        press(Key(37, typed: "д")) // Russian, on the US L key.
        XCTAssertEqual(canvas.view.activeTool, .line)
    }
}
