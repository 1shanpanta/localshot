import AppKit

public class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusBar: StatusBarController!
    private var hotkeyManager: HotkeyManager!
    private let captureManager = ScreenCaptureManager()
    private var isCapturePending = false
    private(set) var editorWindow: AnnotationWindow?
    private var selectionWindow: SelectionWindow?
    private var overlayWindow: QuickOverlayWindow?
    private var overlayAutoCloseWork: DispatchWorkItem?
    private var isOverlayHeld = false
    var overlayLifetime: TimeInterval = 5

    // What the capture flow takes from the system. Tests replace these.
    var hasScreenAccess: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var requestScreenAccess: () -> Void = { CGRequestScreenCaptureAccess() }
    lazy var presentPermissionAlert: () -> Void = { [unowned self] in promptScreenRecording() }
    lazy var presentCaptureFailureAlert: () -> Void = { [unowned self] in runCaptureFailureAlert() }
    lazy var grabScreen: (NSScreen) -> NSImage? = captureManager.captureScreen
    var presentSelection: (SelectionWindow) -> Void = { $0.makeKeyAndOrderFront(nil) }
    /// True if the user chose to discard.
    lazy var confirmDiscard: (_ title: String, _ message: String) -> Bool = { [unowned self] in
        runDiscardAlert(title: $0, message: $1)
    }
    var runAlert: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    var activateApp: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    var desktopFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    lazy var presentSaveError: (Error) -> Void = { [unowned self] in runSaveFailureAlert($0) }
    var visibleFrame: (NSScreen) -> NSRect = { $0.visibleFrame }
    var isAppActive: () -> Bool = { NSApp.isActive }
    /// The call that gives the focus to `app`.
    var restorer: (NSRunningApplication) -> () -> Void = { app in { app.activate(options: []) } }
    /// The call that gives the focus back to the app in front, or nil if that is LocalShot.
    lazy var focusRestorer: () -> (() -> Void)? = { [unowned self] in
        guard let front = NSWorkspace.shared.frontmostApplication, !isLocalShot(front) else { return nil }
        return restorer(front)
    }
    /// For the app the user used last before the editor closes.
    private var restoreFocus: (() -> Void)?

    public override convenience init() {
        self.init(activations: NSWorkspace.shared.notificationCenter)
    }

    /// `activations` posts the app switches. Tests pass their own center.
    init(activations: NotificationCenter) {
        super.init()
        activations.addObserver(
            self, selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    private func isLocalShot(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard editorWindow != nil,
              let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              !isLocalShot(app) else { return }
        restoreFocus = restorer(app)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        DragFiles.sweep(DragFiles.folder)
        NSApp.mainMenu = MainMenu.build()
        hotkeyManager = HotkeyManager()

        statusBar = StatusBarController(
            onCaptureFullScreen: { [weak self] in self?.captureFullScreen() },
            onCaptureArea: { [weak self] in self?.captureArea() },
            onQuit: { NSApp.terminate(nil) }
        )

        hotkeyManager.start(
            onFullScreen: { [weak self] in
                DispatchQueue.main.async { self?.captureFullScreen() }
            },
            onAreaSelect: { [weak self] in
                DispatchQueue.main.async { self?.captureArea() }
            },
            onFailure: { [weak self] shortcuts in
                // Not inside a main-queue block: the queue must drain while the alert is open.
                RunLoop.main.perform { self?.reportHotkeyFailure(shortcuts) }
            }
        )

        print("LocalShot running. Cmd+Shift+S (fullscreen), Cmd+Shift+A (area).")

        // Trigger the system prompt on first launch. A capture without access
        // later shows promptScreenRecording(), which leads to System Settings.
        if !CGPreflightScreenCaptureAccess() {
            print("Screen Recording: NOT granted — requesting")
            CGRequestScreenCaptureAccess()
        } else {
            print("Screen Recording: granted")
        }
    }

    // MARK: - Permission

    /// True from the request for an alert about a capture until the user closes it.
    private var isCaptureAlertPending = false

    /// Check Screen Recording TCC. If not granted, triggers the system prompt
    /// and shows our own guidance dialog. Returns true if already granted.
    private func ensureScreenRecordingOrPrompt() -> Bool {
        if hasScreenAccess() { return true }

        // Triggers the system prompt the first time, no-op afterwards.
        requestScreenAccess()

        // Our alert explains the relaunch step that macOS's prompt glosses over.
        requestCaptureAlert(presentPermissionAlert)
        return false
    }

    private func requestCaptureAlert(_ present: @escaping () -> Void) {
        isCaptureAlertPending = true
        // Not inside a main-queue block: the queue must drain while the alert is
        // open, so that presses made then are dropped and not stored for later.
        RunLoop.main.perform { [weak self] in
            present()
            self?.isCaptureAlertPending = false
        }
    }

    private func runCaptureFailureAlert() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "LocalShot could not capture this display"
        // Access can change while the app runs, so this does not rule out the permission.
        alert.informativeText = "Try again. If it keeps failing, check LocalShot under Screen & System Audio Recording (Screen Recording on macOS 13 and 14) in System Settings, then reopen it."
        alert.alertStyle = .warning
        alert.runModal()

        NSApp.setActivationPolicy(.accessory)
    }

    private func promptScreenRecording() {
        // Temporarily become a regular app so we can show an alert
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = """
            LocalShot needs Screen Recording to capture windows. Without it, it only sees the wallpaper.

            1. Click "Open Settings" below.
            2. Turn on LocalShot under Screen & System Audio Recording (Screen Recording on macOS 13 and 14).
            3. Quit LocalShot from the menu bar and reopen it. macOS only applies newly-granted Screen Recording permission on app restart.

            If the switch is already on and captures still fail, remove LocalShot from the list, reopen it and turn it on again.
            """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Quit LocalShot")
        alert.addButton(withTitle: "Later")

        let response = alert.runModal()

        NSApp.setActivationPolicy(.accessory)

        switch response {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            NSApp.terminate(nil)
        default:
            break
        }
    }

    // MARK: - Hotkeys

    private func reportHotkeyFailure(_ shortcuts: [String]) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "LocalShot could not register \(shortcuts.joined(separator: " and "))"
        alert.informativeText = "Capture from the LocalShot menu bar icon. To use the shortcut, quit the app that holds it, then reopen LocalShot."
        alert.alertStyle = .warning
        alert.runModal()

        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Capture

    /// The screen the user is currently on (mouse cursor's screen).
    /// Falls back to NSScreen.main, then to the first connected screen.
    private func activeScreen() -> NSScreen {
        let mouseLoc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    /// An open selection or alert must be finished first. A second overlay would
    /// strand the first one, and an overlay over an alert gets no events.
    private var isCaptureBlocked: Bool {
        isCapturePending || isCaptureAlertPending || isReplaceAlertPending || isAskingToDiscard
            || selectionWindow != nil || NSApp.modalWindow != nil
    }

    /// True from a capture request until the alert about the kept thumbnail opens.
    private var isReplaceAlertPending = false

    private func capture(then handle: @escaping (NSImage, NSScreen) -> Void) {
        guard !isCaptureBlocked else { return }
        // A held thumbnail is the only copy of its capture.
        guard isOverlayHeld, overlayWindow != nil else { return startCapture(then: handle) }
        isReplaceAlertPending = true
        // Not inside a main-queue block, as in requestCaptureAlert.
        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            self.isReplaceAlertPending = false
            let restore = self.focusRestorer()
            let discard = self.askToDiscard(
                title: "Discard the screenshot?", "The screenshot in the thumbnail is not saved.")
            // The alert activated LocalShot.
            if self.isAppActive() { restore?() }
            if discard { self.startCapture(then: handle) }
        }
    }

    private func startCapture(then handle: @escaping (NSImage, NSScreen) -> Void) {
        isCapturePending = true
        // Before the delay, so the thumbnail has left the screen at the grab.
        dismissOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.isCapturePending = false
            // An alert can open during the delay.
            guard !self.isCaptureBlocked else { return }
            // Gate captures on the TCC permission so we don't silently save a
            // wallpaper-only image. If permission is missing we explicitly
            // guide the user instead of proceeding.
            guard self.ensureScreenRecordingOrPrompt() else { return }
            let screen = self.activeScreen()

            guard let image = self.grabScreen(screen) else {
                print("Capture returned nil")
                self.requestCaptureAlert(self.presentCaptureFailureAlert)
                return
            }
            handle(image, screen)
        }
    }

    func captureFullScreen() {
        capture { [weak self] image, screen in
            self?.showOverlay(image: image, on: screen)
        }
    }

    func captureArea() {
        capture { [weak self] fullImage, screen in
            guard let self else { return }
            weak var opened: SelectionWindow?
            let window = SelectionWindow(
                screenshot: fullImage,
                screen: screen,
                onSelected: { [weak self] croppedImage in
                    self?.selectionWindow?.orderOut(nil)
                    self?.selectionWindow = nil
                    // Defer to the next runloop tick so the selection window is
                    // fully torn down before the overlay panel orders front —
                    // otherwise the overlay's slide-up animation can fire while
                    // the selection window still owns the screen, leaving no
                    // visible overlay.
                    DispatchQueue.main.async {
                        self?.showOverlay(image: croppedImage, on: screen)
                    }
                },
                onCancelled: { [weak self] in
                    // A late call from an older selection must not close a newer one.
                    guard let self, let opened, self.selectionWindow === opened else { return }
                    opened.close()
                    self.selectionWindow = nil
                }
            )
            opened = window
            self.selectionWindow = window
            self.presentSelection(window)
        }
    }

    // MARK: - Overlay

    private func showOverlay(image: NSImage, on screen: NSScreen) {
        overlayAutoCloseWork?.cancel()
        overlayWindow?.close()
        overlayWindow = QuickOverlayWindow(
            image: image,
            screen: screen,
            onCopy: { [weak self] in
                self?.copyToClipboard(image: image)
                self?.dismissOverlay()
            },
            onAnnotate: { [weak self] in
                self?.annotate(image, capturedOn: screen)
            },
            onSave: { [weak self] in
                self?.quickSaveToDesktop(image: image)
            },
            onClose: { [weak self] in
                self?.dismissOverlay()
            }
        )
        isOverlayHeld = false
        overlayWindow?.onHoverChanged = { [weak self] hovering in
            self?.handleOverlayHover(hovering: hovering)
        }
        overlayWindow?.orderFront(nil)
        overlayWindow?.animateIn()

        scheduleOverlayAutoClose()
    }

    private func scheduleOverlayAutoClose() {
        overlayAutoCloseWork?.cancel()
        guard !isOverlayHeld else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.dismissOverlay()
        }
        overlayAutoCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + overlayLifetime, execute: work)
    }

    /// After an alert about this capture, the thumbnail stays until the user acts on it.
    private func holdOverlay() {
        isOverlayHeld = true
        overlayAutoCloseWork?.cancel()
        overlayAutoCloseWork = nil
    }

    private func annotate(_ image: NSImage, capturedOn screen: NSScreen) {
        // NSScreen.main is the display with the key window, which can be another one.
        guard openEditor(with: image, on: overlayWindow?.screen ?? screen) else { return }
        dismissOverlay()
    }

    private func handleOverlayHover(hovering: Bool) {
        if hovering {
            // Pause the auto-close timer while the cursor is over the overlay.
            overlayAutoCloseWork?.cancel()
            overlayAutoCloseWork = nil
        } else {
            // On mouse exit, restart the countdown so the user still gets an
            // auto-dismiss if they walked away without clicking anything.
            scheduleOverlayAutoClose()
        }
    }

    private func dismissOverlay() {
        overlayAutoCloseWork?.cancel()
        overlayAutoCloseWork = nil
        overlayWindow?.close()
        overlayWindow = nil
    }

    // MARK: - Editor

    /// False if the user kept the current editor, so the new capture is not in use.
    private func openEditor(with image: NSImage, on screen: NSScreen) -> Bool {
        // Before an alert or the editor activates LocalShot.
        if let restore = focusRestorer() { restoreFocus = restore }
        // A minimized editor is not visible, but it can still hold unsaved work.
        if let existing = editorWindow {
            // A close during a save dialog would lose the capture with no file.
            if existing.attachedSheet != nil {
                holdOverlay()
                existing.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return false
            }
            if existing.hasUnsavedAnnotations {
                // Before the alert, so that the timer cannot run while it is open.
                holdOverlay()
                guard askToDiscard("Opening a new capture will discard them.") else { return false }
            }
            // Cleared first, so that windowWillClose does not give the focus away.
            editorWindow = nil
            existing.close()
        }
        let window = AnnotationWindow(image: image, visibleFrame: visibleFrame(screen))
        window.delegate = self
        editorWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    // MARK: - Unsaved Work

    private var isAskingToDiscard = false

    /// A second request while the alert is open is refused, so the user is asked once.
    /// After a Cancel, the editor comes back to the front with key focus.
    private func askToDiscard(_ consequence: String) -> Bool {
        // Before the call, so that a refused request does not cover the open alert.
        guard !isAskingToDiscard else { return false }
        let discard = askToDiscard(
            title: "Discard annotations?", "The editor has unsaved annotations. \(consequence)")
        if !discard, let editor = editorWindow {
            editor.makeKeyAndOrderFront(nil)
            activateApp()
        }
        return discard
    }

    private func askToDiscard(title: String, _ message: String) -> Bool {
        guard !isAskingToDiscard else { return false }
        isAskingToDiscard = true
        defer { isAskingToDiscard = false }
        return confirmDiscard(title, message)
    }

    private func runDiscardAlert(title: String, message: String) -> Bool {
        // Not with an editor open: on the switch back to .accessory, macOS can
        // deactivate LocalShot and put the previous app over the editor.
        let becomesRegular = editorWindow == nil
        if becomesRegular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        let response = runAlert(alert)

        if becomesRegular { NSApp.setActivationPolicy(.accessory) }
        return response == .alertFirstButtonReturn
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let editor = sender as? AnnotationWindow, editor.hasUnsavedAnnotations else { return true }
        return askToDiscard("Closing the editor will discard them.")
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let annotated = editorWindow?.hasUnsavedAnnotations == true
        // A held thumbnail is a capture that the app promised to keep.
        let held = isOverlayHeld && overlayWindow != nil
        switch (annotated, held) {
        case (false, false):
            return .terminateNow
        case (true, false):
            return askToDiscard("Quitting will discard them.") ? .terminateNow : .terminateCancel
        case (false, true):
            return askToDiscard(title: "Discard the screenshot?", "The screenshot in the thumbnail is not saved.")
                ? .terminateNow : .terminateCancel
        case (true, true):
            return askToDiscard("Quitting will discard them and the screenshot in the thumbnail.")
                ? .terminateNow : .terminateCancel
        }
    }

    // Release the editor window (and its potentially-large screenshot) as soon
    // as the user closes it, instead of holding the reference until the next
    // capture replaces it.
    public func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? AnnotationWindow,
           closing === editorWindow {
            editorWindow = nil
            // An accessory app with no window stays active, so Cmd+V would go nowhere.
            if isAppActive() { restoreFocus?() }
            restoreFocus = nil
        }
    }

    // MARK: - Clipboard & Save

    private func copyToClipboard(image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        statusBar?.flashCopied()
    }

    private func quickSaveToDesktop(image: NSImage) {
        do {
            try writePNG(image, to: desktopFolder.appendingPathComponent(screenshotFilename()))
            statusBar?.flashSaved()
            dismissOverlay()
        } catch {
            // The thumbnail holds the only copy of the capture.
            holdOverlay()
            presentSaveError(error)
        }
    }

    private func runSaveFailureAlert(_ error: Error) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        saveFailureAlert(error).runModal()
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Shared Helpers

/// The locale is fixed so that the user's region cannot change the calendar or the digits.
func screenshotFilename(for date: Date = Date(), formatter: DateFormatter = DateFormatter()) -> String {
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
    return "LocalShot \(formatter.string(from: date)).png"
}

private struct EncodingFailure: LocalizedError {
    var errorDescription: String? { "The image could not be encoded as PNG." }
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard let png = image.pngData() else { throw EncodingFailure() }
    try png.write(to: url)
}

func saveFailureAlert(_ error: Error) -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "LocalShot could not save the screenshot"
    alert.informativeText = error.localizedDescription
    alert.alertStyle = .warning
    return alert
}

extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
