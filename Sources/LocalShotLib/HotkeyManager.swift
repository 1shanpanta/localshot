import AppKit
import Carbon.HIToolbox

enum HotkeyAction: UInt32, CaseIterable {
    case fullScreen = 1
    case area = 2

    var letter: String { self == .fullScreen ? "s" : "a" }
    var shortcutName: String { self == .fullScreen ? "⌘⇧S" : "⌘⇧A" }
    /// The US position, for when no layout can type the letter.
    var usKeyCode: UInt32 { UInt32(self == .fullScreen ? kVK_ANSI_S : kVK_ANSI_A) }
}

/// What a key types with Command held, on one keyboard layout.
typealias KeyTranslator = (UInt16) -> String?

/// Carbon registers key positions, so find the key that types the action's letter.
func hotkeyKeyCode(for action: HotkeyAction, translators: [KeyTranslator]) -> UInt32 {
    for translate in translators {
        if let code = (UInt16(0)..<128).first(where: { translate($0)?.lowercased() == action.letter }) {
            return UInt32(code)
        }
    }
    return action.usKeyCode
}

func keyTranslator(for source: TISInputSource) -> KeyTranslator? {
    guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    return { keyCode in
        data.withUnsafeBytes { bytes -> String? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, keyCode, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
            guard status == noErr else { return nil }
            return String(utf16CodeUnits: characters, count: length)
        }
    }
}

/// The current layout first, then the Latin layout macOS uses for shortcuts.
private func currentKeyTranslators() -> [KeyTranslator] {
    [TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource()]
        .compactMap { $0.flatMap { keyTranslator(for: $0.takeRetainedValue()) } }
}

/// Global Cmd+Shift+S and Cmd+Shift+A through Carbon hot keys. They need no
/// privacy permission, and the focused app does not receive the keystroke.
public class HotkeyManager: NSObject {
    /// Registers one hot key. Returns the call that removes it, or nil on failure.
    typealias Register = (_ keyCode: UInt32, _ id: UInt32) -> (() -> Void)?

    private static let signature: OSType = 0x4C53_484B // "LSHK"

    private let register: Register
    private let translators: () -> [KeyTranslator]
    private var unregisters: [() -> Void] = []
    private var registeredKeyCodes: [UInt32] = []
    private var eventHandler: EventHandlerRef?
    private var onFullScreen: (() -> Void)?
    private var onAreaSelect: (() -> Void)?
    private var onFailure: (([String]) -> Void)?
    private var lastFireTime: TimeInterval = 0
    private let debounceInterval: TimeInterval = 0.5

    init(register: @escaping Register, translators: @escaping () -> [KeyTranslator]) {
        self.register = register
        self.translators = translators
        super.init()
    }

    public override convenience init() {
        self.init(register: HotkeyManager.registerCarbonHotkey, translators: currentKeyTranslators)
    }

    /// `onFailure` gets the names of the shortcuts that could not be registered.
    public func start(
        onFullScreen: @escaping () -> Void,
        onAreaSelect: @escaping () -> Void,
        onFailure: @escaping ([String]) -> Void
    ) {
        self.onFullScreen = onFullScreen
        self.onAreaSelect = onAreaSelect
        self.onFailure = onFailure

        guard installEventHandler() else {
            onFailure(HotkeyAction.allCases.map(\.shortcutName))
            return
        }
        registerHotkeys()

        // An accessory app is nearly always inactive, and the default behavior
        // holds distributed notifications until the app is active.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(keyboardLayoutDidChange),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc func keyboardLayoutDidChange() {
        registerHotkeys()
    }

    private func registerHotkeys() {
        let layouts = translators()
        let keyCodes = HotkeyAction.allCases.map { hotkeyKeyCode(for: $0, translators: layouts) }
        guard keyCodes != registeredKeyCodes else { return }
        registeredKeyCodes = keyCodes
        unregisterHotkeys()

        var failed: [String] = []
        for (action, keyCode) in zip(HotkeyAction.allCases, keyCodes) {
            if let unregister = register(keyCode, action.rawValue) {
                unregisters.append(unregister)
            } else {
                failed.append(action.shortcutName)
            }
        }
        if !failed.isEmpty { onFailure?(failed) }
    }

    private func unregisterHotkeys() {
        unregisters.forEach { $0() }
        unregisters = []
    }

    static func registerCarbonHotkey(keyCode: UInt32, id: UInt32) -> (() -> Void)? {
        var hotKey: EventHotKeyRef?
        // Without the exclusive option, macOS reports success for a shortcut that another app holds.
        let status = RegisterEventHotKey(
            keyCode, UInt32(cmdKey | shiftKey), EventHotKeyID(signature: signature, id: id),
            GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &hotKey)
        guard status == noErr, let hotKey else { return nil }
        return { UnregisterEventHotKey(hotKey) }
    }

    private func installEventHandler() -> Bool {
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, event, context in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == HotkeyManager.signature, let context else {
                return OSStatus(eventNotHandledErr)
            }
            Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue().fire(id: id.id)
            return noErr
        }
        return InstallEventHandler(
            GetEventDispatcherTarget(), handler, 1, &pressed,
            Unmanaged.passUnretained(self).toOpaque(), &eventHandler) == noErr
    }

    private func fire(id: UInt32) {
        guard let action = HotkeyAction(rawValue: id) else { return }

        // Debounce rapid-fire presses.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFireTime >= debounceInterval else { return }
        lastFireTime = now

        switch action {
        case .fullScreen: onFullScreen?()
        case .area: onAreaSelect?()
        }
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        unregisterHotkeys()
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
