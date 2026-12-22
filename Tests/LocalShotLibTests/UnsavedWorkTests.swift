import AppKit
import XCTest
@testable import LocalShotLib

/// Drives the real overlay and editor. Alerts, the save panel and the pasteboard are replaced.
final class UnsavedWorkTests: XCTestCase {
    private var app: AppDelegate!
    private var asked: [String] = []
    private var discard = false

    override func setUp() {
        _ = NSApplication.shared
        asked = []
        discard = false
        app = AppDelegate()
        app.hasScreenAccess = { true }
        app.grabScreen = { _ in makeImage(width: 200, height: 100) }
        app.confirmDiscard = { [unowned self] _, message in
            asked.append(message)
            return discard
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

    private func capture() throws -> NSWindow {
        app.captureFullScreen()
        wait()
        return try XCTUnwrap(NSApp.windows.last { $0 is QuickOverlayWindow && $0.isVisible })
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
