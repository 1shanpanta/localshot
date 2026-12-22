import AppKit
import XCTest
@testable import LocalShotLib

final class DragFilesTests: XCTestCase {
    private var root: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DragFilesTests-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("LocalShot", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func drag() throws -> URL {
        try DragFiles.write(Data("png".utf8), named: "shot.png", in: folder)
    }

    private var twoDaysFromNow: Date { Date(timeIntervalSinceNow: 2 * 24 * 60 * 60) }

    func testDropOnNothingDeletesTheFile() throws {
        let file = try drag()
        DragFiles.dragEnded(file, operation: [])
        XCTAssertFalse(exists(file))
    }

    func testAcceptedDropKeepsTheFile() throws {
        let file = try drag()
        DragFiles.dragEnded(file, operation: .copy)
        XCTAssertTrue(exists(file))
    }

    func testCancelledDragKeepsAnEarlierDropOfTheSameName() throws {
        let dropped = try drag()
        let cancelled = try drag()
        DragFiles.dragEnded(cancelled, operation: [])
        XCTAssertTrue(exists(dropped))
    }

    func testSweepDeletesOldFilesOnly() throws {
        let file = try drag()
        DragFiles.sweep(folder)
        XCTAssertTrue(exists(file))
        DragFiles.sweep(folder, now: twoDaysFromNow)
        XCTAssertFalse(exists(file))
    }

    func testSweepLeavesWhatIsOutsideItsFolder() throws {
        let neighbor = root.appendingPathComponent("neighbor.png")
        try Data("png".utf8).write(to: neighbor)
        _ = try drag()
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("link"), withDestinationURL: neighbor)
        DragFiles.sweep(folder, now: twoDaysFromNow)
        XCTAssertTrue(exists(neighbor))
    }

    func testSweepDoesNotFollowAFolderThatIsALink() throws {
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let file = other.appendingPathComponent("keep.png")
        try Data("png".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: other)
        DragFiles.sweep(folder, now: twoDaysFromNow)
        XCTAssertTrue(exists(file))
    }
}
