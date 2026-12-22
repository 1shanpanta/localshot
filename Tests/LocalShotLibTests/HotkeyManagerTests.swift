import Carbon.HIToolbox
import XCTest
@testable import LocalShotLib

final class HotkeyManagerTests: XCTestCase {
    private func layout(_ name: String) throws -> KeyTranslator {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true).takeRetainedValue() as! [TISInputSource]
        return try XCTUnwrap(sources.first.flatMap(keyTranslator(for:)), "no layout \(name)")
    }

    private func keyCodes(_ layouts: [KeyTranslator]) -> [UInt32] {
        [HotkeyAction.fullScreen, .area].map { hotkeyKeyCode(for: $0, translators: layouts) }
    }

    func testKeysFollowTheLettersOfTheLayout() throws {
        XCTAssertEqual(keyCodes([try layout("US")]), [UInt32(kVK_ANSI_S), UInt32(kVK_ANSI_A)])
        // AZERTY has A where US has Q. Dvorak has S where US has the semicolon.
        XCTAssertEqual(keyCodes([try layout("French")]), [UInt32(kVK_ANSI_S), UInt32(kVK_ANSI_Q)])
        XCTAssertEqual(keyCodes([try layout("Dvorak")]), [UInt32(kVK_ANSI_Semicolon), UInt32(kVK_ANSI_A)])
    }

    func testLayoutWithoutTheLettersUsesTheNextLayout() throws {
        let noLatin: KeyTranslator = { _ in "ы" }
        XCTAssertEqual(keyCodes([noLatin, try layout("French")])[1], UInt32(kVK_ANSI_Q))
        XCTAssertEqual(keyCodes([noLatin]), [UInt32(kVK_ANSI_S), UInt32(kVK_ANSI_A)])
    }

    func testLayoutChangeMovesTheRegisteredKeys() throws {
        var current = try layout("US")
        var active: [UInt32: UInt32] = [:]
        let manager = HotkeyManager(
            register: { keyCode, id in
                active[id] = keyCode
                return { active[id] = nil }
            },
            translators: { [current] })
        manager.start(onFullScreen: {}, onAreaSelect: {}, onFailure: { XCTFail("\($0)") })
        XCTAssertEqual(active[HotkeyAction.area.rawValue], UInt32(kVK_ANSI_A))

        current = try layout("French")
        manager.keyboardLayoutDidChange()
        XCTAssertEqual(active[HotkeyAction.area.rawValue], UInt32(kVK_ANSI_Q))
        XCTAssertEqual(active.count, 2)
    }

    func testFailedRegistrationNamesTheShortcut() {
        var failed: [String] = []
        let manager = HotkeyManager(
            register: { _, id in id == HotkeyAction.area.rawValue ? nil : {} },
            translators: { [] })
        manager.start(onFullScreen: {}, onAreaSelect: {}, onFailure: { failed += $0 })
        XCTAssertEqual(failed, ["⌘⇧A"])
    }

    /// Sends the event that Carbon sends for a press, through the installed handler.
    func testHotkeyEventRunsItsAction() throws {
        var fired: [String] = []
        var signatureAndID = EventHotKeyID(signature: 0x4C53_484B, id: HotkeyAction.area.rawValue)
        let manager = HotkeyManager(register: { _, _ in {} }, translators: { [] })
        manager.start(
            onFullScreen: { fired.append("full") },
            onAreaSelect: { fired.append("area") },
            onFailure: { XCTFail("\($0)") })

        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        let pressed = try XCTUnwrap(event)
        defer { ReleaseEvent(pressed) }
        SetEventParameter(
            pressed, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &signatureAndID)
        SendEventToEventTarget(pressed, GetEventDispatcherTarget())
        SendEventToEventTarget(pressed, GetEventDispatcherTarget())

        XCTAssertEqual(fired, ["area"], "a second press at once is dropped")

        Thread.sleep(forTimeInterval: 0.6)
        SendEventToEventTarget(pressed, GetEventDispatcherTarget())
        XCTAssertEqual(fired, ["area", "area"], "a later press counts")
        withExtendedLifetime(manager) {}
    }
}
