import AppKit

/// The PNG of one capture, encoded in the background so that a drag can start at once.
final class EncodedPNG {
    private let queue = DispatchQueue(label: "LocalShot.png", qos: .userInitiated)
    private var encoded: Data?

    /// Reads the NSImage here, on the caller's thread. The queue gets only values
    /// that are safe to share: an immutable CGImage and the point size.
    init(_ image: NSImage) {
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let size = image.size
        queue.async { [weak self] in
            self?.encoded = Self.encode(pixels, size: size)
        }
    }

    /// Waits for the encoder if it is not done.
    var data: Data? { queue.sync { encoded } }

    private static func encode(_ pixels: CGImage, size: NSSize) -> Data? {
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        // The point size gives the file its Retina DPI.
        bitmap.size = size
        return bitmap.representation(using: .png, properties: [:])
    }
}

/// The PNG files behind a thumbnail drag. They are full screenshots, so they live
/// in the app's own temp subfolder, one folder per drag, and do not stay there.
enum DragFiles {
    static let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("LocalShot", isDirectory: true)

    /// Each drag gets its own folder: two drags in one second have the same file name,
    /// and a cancelled one must not delete a file that an earlier receiver still reads.
    static func write(_ png: Data, named name: String, in folder: URL) throws -> URL {
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let file = own.appendingPathComponent(name)
        try png.write(to: file)
        return file
    }

    /// After an accepted drop the receiver can still be reading, so the sweep takes that file later.
    static func dragEnded(_ file: URL, operation: NSDragOperation) {
        guard operation.isEmpty else { return }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    /// Deletes what is older than a day. Does nothing if `folder` is a link to somewhere else.
    static func sweep(_ folder: URL, now: Date = Date()) {
        let files = FileManager.default
        guard (try? files.attributesOfItem(atPath: folder.path))?[.type] as? FileAttributeType == .typeDirectory,
              let entries = try? files.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for entry in entries {
            guard let modified = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate,
                  now.timeIntervalSince(modified) > 24 * 60 * 60 else { continue }
            try? files.removeItem(at: entry)
        }
    }
}
