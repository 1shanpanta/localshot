import AppKit
import CoreGraphics

public class ScreenCaptureManager {

    public init() {}

    /// Capture a single NSScreen. Converts the NSScreen frame (bottom-left
    /// origin, relative to the primary display) into CG global coordinates
    /// (top-left origin, also relative to the primary display).
    public func captureScreen(_ screen: NSScreen) -> NSImage? {
        // The primary display is the one whose NSScreen origin is (0,0).
        let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
            ?? screen
        let rect = Self.cgRect(for: screen.frame, primaryHeight: primary.frame.height)
        guard let cgImage = CGWindowListCreateImage(
            rect,
            .optionOnScreenOnly,
            kCGNullWindowID,
            .bestResolution
        ) else { return nil }
        // The size is in points, so a Retina capture opens and pastes at its real size.
        return NSImage(cgImage: cgImage, size: screen.frame.size)
    }

    public func captureRect(_ rect: CGRect) -> NSImage? {
        guard let cgImage = CGWindowListCreateImage(
            rect,
            .optionOnScreenOnly,
            kCGNullWindowID,
            .bestResolution
        ) else { return nil }
        return NSImage(cgImage: cgImage, size: rect.size)
    }

    /// CG global coords have origin at the top-left of the primary display.
    static func cgRect(for screenFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: screenFrame.origin.x,
            y: primaryHeight - screenFrame.origin.y - screenFrame.height,
            width: screenFrame.width,
            height: screenFrame.height
        )
    }
}
