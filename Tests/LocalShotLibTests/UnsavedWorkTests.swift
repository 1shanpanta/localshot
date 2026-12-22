import AppKit
import XCTest
@testable import LocalShotLib

/// Drives the real overlay and editor. Alerts, the save panel and the pasteboard are replaced.
final class UnsavedWorkTests: XCTestCase {
    private var app: AppDelegate!
    private var activations: NotificationCenter!
    private var asked: [String] = []
    private var discard = false
    /// The app in front, or nil for LocalShot itself.
    private var frontApp: String?
    private var returnedTo: [String] = []

    override func setUp() {
        _ = NSApplication.shared
        asked = []
        discard = false
        // A private center, so that a real app switch during a test changes nothing.
        activations = NotificationCenter()
        app = AppDelegate(activations: activations)
        app.hasScreenAccess = { true }
        app.grabScreen = { _ in makeImage(width: 200, height: 100) }
        app.confirmDiscard = { [unowned self] _, message in
            asked.append(message)
            return discard
        }
        frontApp = "Slack"
        returnedTo = []
        app.isAppActive = { true }
        app.focusRestorer = { [unowned self] in
            guard let name = frontApp else { return nil }
            return { [unowned self] in returnedTo.append(name) }
        }
    }

    override func tearDown() {
        app.editorWindow?.close()
        NSApp.windows.filter { $0 is QuickOverlayWindow }.forEach { $0.close() }
    }

    /// Longer than the delay before a capture.
    private func wait() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }

    /// Returns as soon as the thumbnail is up, so that a short lifetime has not yet run out.
    private func capture() throws -> NSWindow {
        func overlays() -> [NSWindow] { NSApp.windows.filter { $0 is QuickOverlayWindow && $0.isVisible } }
        let old = overlays()
        app.captureFullScreen()
        let deadline = Date().addingTimeInterval(3)
        var new: NSWindow?
        while new == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            new = overlays().first { !old.contains($0) }
        }
        return try XCTUnwrap(new)
    }

    private func press(_ title: String, in overlay: NSWindow) throws {
        let button = try XCTUnwrap(buttons(in: overlay).first { $0.title == title })
        button.performClick(nil)
    }

    private func openEditor() throws -> AnnotationWindow {
        try press("Annotate", in: try capture())
        let editor = try XCTUnwrap(app.editorWindow)
        editor.pasteboard = NSPasteboard.withUniqueName()
        return editor
    }

    /// An editor with one rectangle that is not saved.
    private func annotatedEditor() throws -> AnnotationWindow {
        let editor = try openEditor()
        try draw(in: editor)
        return editor
    }

    private func canvas(of editor: AnnotationWindow) throws -> AnnotationView {
        try XCTUnwrap(editor.contentView?.subviews.compactMap { $0 as? AnnotationView }.first)
    }

    private func draw(in editor: AnnotationWindow) throws {
        let view = try canvas(of: editor)
        func event(_ type: NSEvent.EventType, _ dx: CGFloat) throws -> NSEvent {
            let point = view.convert(NSPoint(x: view.bounds.midX + dx, y: view.bounds.midY + dx), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: editor.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.activeTool = .rectangle
        view.mouseDown(with: try event(.leftMouseDown, 0))
        view.mouseDragged(with: try event(.leftMouseDragged, 30))
        view.mouseUp(with: try event(.leftMouseUp, 30))
    }

    private var quitReply: NSApplication.TerminateReply { app.applicationShouldTerminate(NSApp) }

    func testClosingAnAnnotatedEditorAsksFirst() throws {
        let editor = try annotatedEditor()

        editor.performClose(nil)
        XCTAssertTrue(app.editorWindow === editor, "Cancel must keep the editor")
        XCTAssertTrue(editor.isVisible)

        discard = true
        editor.performClose(nil)
        XCTAssertNil(app.editorWindow)
        XCTAssertEqual(asked.count, 2)
    }

    func testQuitAsksOnlyWithUnsavedWork() throws {
        XCTAssertEqual(quitReply, .terminateNow)
        let editor = try openEditor()
        XCTAssertEqual(quitReply, .terminateNow)
        XCTAssertEqual(asked, [])

        try draw(in: editor)
        XCTAssertEqual(quitReply, .terminateCancel)
        discard = true
        XCTAssertEqual(quitReply, .terminateNow)
        XCTAssertEqual(asked.count, 2)
    }

    func testASecondQuitWhileTheAlertIsOpenDoesNotAskAgain() throws {
        _ = try annotatedEditor()
        var second: NSApplication.TerminateReply?
        app.confirmDiscard = { [unowned self] _, message in
            asked.append(message)
            if asked.count == 1 { second = quitReply }
            return true
        }
        XCTAssertEqual(quitReply, .terminateNow)
        XCTAssertEqual(second, .terminateCancel)
        XCTAssertEqual(asked.count, 1)
    }

    func testCopyAndSaveLeaveNothingUnsaved() throws {
        let editor = try annotatedEditor()
        let view = try canvas(of: editor)
        view.onCopyRequest?()
        XCTAssertFalse(editor.hasUnsavedAnnotations)

        try draw(in: editor)
        XCTAssertTrue(editor.hasUnsavedAnnotations, "an edit after a copy is new work")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        editor.chooseSaveURL = { $0(url) }
        view.onSaveRequest?()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(editor.hasUnsavedAnnotations)
        XCTAssertEqual(quitReply, .terminateNow)
        editor.performClose(nil)
        XCTAssertNil(app.editorWindow)
        XCTAssertEqual(asked, [])
    }

    func testACancelledSaveLeavesTheWorkUnsaved() throws {
        let editor = try annotatedEditor()
        editor.chooseSaveURL = { $0(nil) }
        try canvas(of: editor).onSaveRequest?()
        XCTAssertTrue(editor.hasUnsavedAnnotations)
    }

    func testSaveDoesNothingWhileASheetIsOpen() throws {
        let editor = try annotatedEditor()
        var panels = 0
        editor.chooseSaveURL = { _ in panels += 1 }
        let sheet = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
            styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        editor.beginSheet(sheet)
        defer { editor.endSheet(sheet) }

        try canvas(of: editor).onSaveRequest?()
        XCTAssertEqual(panels, 0)
    }

    func testAnUndoAfterASaveIsUnsavedAndAnEmptyCanvasIsNot() throws {
        let editor = try annotatedEditor()
        try draw(in: editor)
        let view = try canvas(of: editor)
        view.onCopyRequest?()

        view.undo()
        XCTAssertTrue(editor.hasUnsavedAnnotations)
        view.undo()
        XCTAssertFalse(editor.hasUnsavedAnnotations)
    }

    private func isOnScreen(_ overlay: NSWindow) -> Bool { overlay.isVisible }

    func testCancelKeepsTheNewCaptureAlsoPastItsLifetime() throws {
        let editor = try annotatedEditor()
        app.overlayLifetime = 0.2
        let overlay = try capture()

        try press("Annotate", in: overlay)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(app.editorWindow === editor)
        (overlay as? QuickOverlayWindow)?.onHoverChanged?(false)
        wait()
        XCTAssertTrue(isOnScreen(overlay))

        discard = true
        try press("Annotate", in: overlay)
        XCTAssertFalse(app.editorWindow === editor)
        XCTAssertFalse(isOnScreen(overlay))
    }

    func testTheThumbnailStaysWhileTheDiscardAlertIsOpen() throws {
        _ = try annotatedEditor()
        app.overlayLifetime = 0.8
        let overlay = try capture()
        var visibleDuringAlert = false
        app.confirmDiscard = { [unowned self] _, _ in
            (overlay as? QuickOverlayWindow)?.onHoverChanged?(false)
            wait()
            wait()
            visibleDuringAlert = isOnScreen(overlay)
            return false
        }
        try press("Annotate", in: overlay)
        XCTAssertTrue(visibleDuringAlert)
    }

    func testACapturePressWhileTheDiscardAlertIsOpenIsDropped() throws {
        _ = try annotatedEditor()
        let overlay = try capture()
        var grabs = 0
        app.grabScreen = { _ in
            grabs += 1
            return makeImage(width: 200, height: 100)
        }
        app.confirmDiscard = { [unowned self] _, message in
            asked.append(message)
            app.captureFullScreen()
            wait()
            return false
        }
        try press("Annotate", in: overlay)
        wait()
        XCTAssertEqual(grabs, 0)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(isOnScreen(overlay))
    }

    /// A thumbnail that the app holds, because its save failed.
    private func keptThumbnail() throws -> NSWindow {
        app.presentSaveError = { _ in }
        app.desktopFolder = missingFolder
        let overlay = try capture()
        try press("Save", in: overlay)
        return overlay
    }

    func testANewCaptureAsksBeforeItReplacesAKeptThumbnail() throws {
        let kept = try keptThumbnail()
        var grabs = 0
        app.grabScreen = { _ in
            grabs += 1
            return makeImage(width: 200, height: 100)
        }

        app.captureFullScreen()
        app.captureArea()
        wait()
        XCTAssertEqual(asked, ["The screenshot in the thumbnail is not saved."])
        XCTAssertEqual(grabs, 0)
        XCTAssertTrue(isOnScreen(kept))

        discard = true
        let new = try capture()
        XCTAssertEqual(asked.count, 2)
        XCTAssertFalse(isOnScreen(kept))
        XCTAssertTrue(isOnScreen(new))
    }

    func testAPressWhileTheReplaceAlertIsOpenIsNotStored() throws {
        let kept = try keptThumbnail()
        var queueDrainedDuringAlert = false
        app.confirmDiscard = { [unowned self] _, message in
            asked.append(message)
            guard asked.count == 1 else { return false }
            DispatchQueue.main.async {
                queueDrainedDuringAlert = true
                self.app.captureFullScreen()
            }
            wait()
            return false
        }
        app.captureFullScreen()
        wait()
        wait()
        XCTAssertTrue(queueDrainedDuringAlert)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(isOnScreen(kept))
    }

    func testCancelPutsTheEditorBackInFront() throws {
        let editor = try annotatedEditor()
        var activations = 0
        app.activateApp = { activations += 1 }
        let other = NSWindow(
            contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close() }

        let cancels: [(String, () throws -> Void)] = [
            ("close", { editor.performClose(nil) }),
            ("quit", { XCTAssertEqual(self.quitReply, .terminateCancel) }),
            ("replace", { try self.press("Annotate", in: try self.capture()) }),
        ]
        for (name, cancel) in cancels {
            activations = 0
            other.orderFront(nil)
            XCTAssertTrue(NSApp.orderedWindows.first { $0 === editor || $0 === other } === other, name)
            try cancel()
            XCTAssertTrue(NSApp.orderedWindows.first { $0 === editor || $0 === other } === editor, name)
            XCTAssertEqual(activations, 1, name)
        }

        discard = true
        activations = 0
        editor.performClose(nil)
        XCTAssertEqual(activations, 0, "a discard brings nothing back")
    }

    func testTheDiscardAlertLeavesTheActivationPolicyAloneWhileAnEditorIsOpen() throws {
        let before = NSApp.activationPolicy()
        defer { NSApp.setActivationPolicy(before) }
        NSApp.setActivationPolicy(.accessory)
        var policies: [NSApplication.ActivationPolicy] = []
        // A new delegate, so that the real alert code runs.
        app = AppDelegate()
        app.hasScreenAccess = { true }
        app.grabScreen = { _ in makeImage(width: 200, height: 100) }
        app.runAlert = { _ in
            policies.append(NSApp.activationPolicy())
            return .alertSecondButtonReturn
        }

        let editor = try annotatedEditor()
        XCTAssertEqual(quitReply, .terminateCancel)
        XCTAssertEqual(policies, [.accessory])

        try canvas(of: editor).onCopyRequest?()
        editor.performClose(nil)
        _ = try keptThumbnail()
        XCTAssertEqual(quitReply, .terminateCancel)
        XCTAssertEqual(policies, [.accessory, .regular], "with no editor, the alert needs .regular")
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    func testAnUntouchedThumbnailStillTimesOut() throws {
        app.overlayLifetime = 0.2
        let overlay = try capture()
        wait()
        XCTAssertFalse(isOnScreen(overlay))
        XCTAssertEqual(quitReply, .terminateNow)
    }

    func testQuitAsksAboutAKeptCaptureOnce() throws {
        let editor = try annotatedEditor()
        try press("Annotate", in: try capture())
        try canvas(of: editor).onCopyRequest?()
        asked = []

        XCTAssertEqual(quitReply, .terminateCancel)
        XCTAssertEqual(asked, ["The screenshot in the thumbnail is not saved."])
    }

    private var missingFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("no-such-folder-\(UUID().uuidString)")
    }

    func testAFailedEditorSaveShowsAnErrorAndStaysUnsaved() throws {
        let editor = try annotatedEditor()
        var errors = 0
        editor.presentSaveError = { _ in errors += 1 }
        let url = missingFolder.appendingPathComponent("a.png")
        editor.chooseSaveURL = { $0(url) }
        try canvas(of: editor).onSaveRequest?()
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(editor.hasUnsavedAnnotations)
    }

    func testAFailedSaveToDesktopKeepsTheThumbnail() throws {
        var errors = 0
        app.presentSaveError = { _ in errors += 1 }
        app.desktopFolder = missingFolder
        app.overlayLifetime = 0.2
        let overlay = try capture()

        try press("Save", in: overlay)
        (overlay as? QuickOverlayWindow)?.onHoverChanged?(false)
        wait()
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(isOnScreen(overlay))
        XCTAssertEqual(quitReply, .terminateCancel)

        app.desktopFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("desktop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: app.desktopFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app.desktopFolder) }
        try press("Save", in: overlay)
        XCTAssertFalse(isOnScreen(overlay))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: app.desktopFolder.path).count, 1)
        XCTAssertEqual(errors, 1)
    }

    func testAnnotateKeepsAnEditorThatHasAnOpenSaveDialog() throws {
        let editor = try openEditor()
        let sheet = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
            styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        editor.beginSheet(sheet)
        defer { editor.endSheet(sheet) }
        app.overlayLifetime = 0.2
        let overlay = try capture()

        try press("Annotate", in: overlay)
        wait()
        XCTAssertTrue(app.editorWindow === editor)
        XCTAssertTrue(editor.isVisible)
        XCTAssertTrue(isOnScreen(overlay), "the new capture stays")
        XCTAssertEqual(asked, [])
    }

    func testClosingTheEditorReturnsToTheAppTheUserCameFrom() throws {
        _ = try openEditor()
        // The user is in the editor when the next one replaces it.
        frontApp = nil
        let second = try openEditor()
        XCTAssertEqual(returnedTo, [], "a replaced editor keeps the focus")

        second.performClose(nil)
        XCTAssertEqual(returnedTo, ["Slack"])
    }

    func testClosingTheEditorReturnsToTheAppTheUserUsedLast() throws {
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        try XCTSkipIf(others.count < 2, "needs two other running apps")
        func activate(_ running: NSRunningApplication) {
            activations.post(
                name: NSWorkspace.didActivateApplicationNotification, object: nil,
                userInfo: [NSWorkspace.applicationUserInfoKey: running])
        }
        app.restorer = { [unowned self] running in
            { [unowned self] in returnedTo.append("pid \(running.processIdentifier)") }
        }
        let editor = try openEditor()
        activate(others[0])
        activate(others[1])
        // The user comes back to the editor.
        activate(.current)

        editor.performClose(nil)
        XCTAssertEqual(returnedTo, ["pid \(others[1].processIdentifier)"])
    }

    func testClosingTheEditorInTheBackgroundLeavesTheFocusAlone() throws {
        let editor = try openEditor()
        app.isAppActive = { false }
        editor.performClose(nil)
        XCTAssertEqual(returnedTo, [])
    }

    func testTheReplaceAlertReturnsTheFocus() throws {
        _ = try keptThumbnail()
        app.captureFullScreen()
        wait()
        XCTAssertEqual(returnedTo, ["Slack"])
    }

    func testTheEditorOpensOnTheDisplayOfTheThumbnail() throws {
        let overlay = try capture()
        // A stand-in for a second display: the left part of the real one.
        let other = try XCTUnwrap(NSScreen.main).visibleFrame
        let frame = NSRect(x: other.minX, y: other.minY, width: 700, height: other.height)
        var asked: [NSScreen] = []
        app.visibleFrame = {
            asked.append($0)
            return frame
        }
        let display = try XCTUnwrap(overlay.screen)
        try press("Annotate", in: overlay)
        XCTAssertEqual(asked, [display])
        XCTAssertEqual(try XCTUnwrap(app.editorWindow).frame.midX, frame.midX, accuracy: 1)
    }

    func testAnImageThatCannotBeEncodedIsAnError() {
        XCTAssertThrowsError(try writePNG(NSImage(size: NSSize(width: 1, height: 1)), to: missingFolder))
    }

    func testAMinimizedEditorIsNotReplacedWithoutAsking() throws {
        let editor = try annotatedEditor()
        editor.miniaturize(nil)
        wait()
        XCTAssertFalse(editor.isVisible)

        try press("Annotate", in: try capture())
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(app.editorWindow === editor)
    }
}

/// Every button under the window's content view.
func buttons(in window: NSWindow) -> [NSButton] {
    func find(_ view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(find)
    }
    return window.contentView.map(find) ?? []
}
