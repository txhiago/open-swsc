// Crisp monochrome template Menu Bar icons inspired by the Strategic Commander silhouette.
// Rendered as resolution-independent AppKit template `NSImage`s (`isTemplate = true`) so macOS
// adapts them cleanly to Light Mode, Dark Mode, vibrancy, and Retina displays.
// Allowed AppKit UI bridge only (`NSImage`, `NSBezierPath`, `NSColor`); no CoreGraphics import.

import AppKit
import SWSCRuntime

/// High-level visual state for the Menu Bar status icon.
enum MenuBarIconState: Hashable, Sendable {
    case connected
    case disconnected
    case paused
    case recording
    case attention
}

@MainActor
enum MenuBarIconArtwork {
    private static var cache: [MenuBarIconState: NSImage] = [:]

    /// Maps the current runtime snapshot to its Menu Bar icon state.
    static func state(for snapshot: RuntimeSnapshot) -> MenuBarIconState {
        let permissionsChecked = snapshot.permissions != .unknown
        if (permissionsChecked && !snapshot.permissions.allGranted) || snapshot.isAccessibilityBlocked {
            return .attention
        }
        if case .error = snapshot.connectionState {
            return .attention
        }
        if snapshot.macroRecording.isActive {
            return .recording
        }
        if snapshot.isPaused {
            return .paused
        }
        return snapshot.isConnected ? .connected : .disconnected
    }

    /// Returns a cached `18x18 pt` monochrome template `NSImage` for `state`.
    static func image(for state: MenuBarIconState) -> NSImage {
        if let existing = cache[state] {
            return existing
        }
        let rendered = renderTemplateImage(for: state)
        cache[state] = rendered
        return rendered
    }

    // MARK: - Vector Drawing (18x18 pt, y-up)

    private static func renderTemplateImage(for state: MenuBarIconState) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            draw(state: state)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw(state: MenuBarIconState) {
        let silhouette = controllerSilhouettePath()

        switch state {
        case .disconnected:
            NSColor.black.setStroke()
            silhouette.lineWidth = 1.4
            silhouette.lineJoinStyle = .round
            silhouette.stroke()

            NSColor.black.setFill()
            for center in buttonDotCenters {
                NSBezierPath(ovalIn: dotRect(center: center, radius: 0.78)).fill()
            }

        case .connected:
            NSColor.black.setFill()
            silhouette.fill()
            punchButtonDots(radius: 1.02)

        case .paused:
            NSColor.black.setFill()
            silhouette.fill()
            punchButtonDots(radius: 0.96)
            drawPauseBadge()

        case .recording:
            NSColor.black.setFill()
            silhouette.fill()
            punchButtonDots(radius: 0.96)
            drawRecordingBadge()

        case .attention:
            NSColor.black.setFill()
            silhouette.fill()
            punchButtonDots(radius: 0.96)
            drawAttentionBadge()
        }
    }

    /// Stylized Strategic Commander silhouette (floating puck dome + right thumb-Shift wing) in `18x18 pt`.
    private static func controllerSilhouettePath() -> NSBezierPath {
        let path = NSBezierPath()
        // Normalized to sit cleanly within x: [1.6, 16.4], y: [1.8, 16.2] (1 pt breathing margin).
        path.move(to: NSPoint(x: 2.0, y: 7.4))
        // Left flank rising toward top arch
        path.curve(
            to: NSPoint(x: 7.4, y: 16.0),
            controlPoint1: NSPoint(x: 1.4, y: 12.2),
            controlPoint2: NSPoint(x: 3.6, y: 16.0)
        )
        // Top shoulder toward upper-right REC corner
        path.curve(
            to: NSPoint(x: 13.7, y: 13.7),
            controlPoint1: NSPoint(x: 10.6, y: 16.0),
            controlPoint2: NSPoint(x: 12.8, y: 15.1)
        )
        // Right thumb-Shift wing sweep
        path.curve(
            to: NSPoint(x: 16.1, y: 7.6),
            controlPoint1: NSPoint(x: 15.2, y: 12.0),
            controlPoint2: NSPoint(x: 16.5, y: 9.8)
        )
        // Lower thumb contour into palm base
        path.curve(
            to: NSPoint(x: 12.1, y: 2.3),
            controlPoint1: NSPoint(x: 15.7, y: 4.9),
            controlPoint2: NSPoint(x: 14.2, y: 2.9)
        )
        // Bottom wrist-rest curve
        path.curve(
            to: NSPoint(x: 3.9, y: 3.1),
            controlPoint1: NSPoint(x: 9.4, y: 1.6),
            controlPoint2: NSPoint(x: 5.8, y: 1.7)
        )
        // Close up the lower-left curve
        path.curve(
            to: NSPoint(x: 2.0, y: 7.4),
            controlPoint1: NSPoint(x: 2.5, y: 4.2),
            controlPoint2: NSPoint(x: 2.2, y: 5.5)
        )
        path.close()
        return path
    }

    /// Six action button LED positions in two curved rows across the puck face.
    private static let buttonDotCenters: [NSPoint] = [
        // Top row (Buttons 1, 2, 3)
        NSPoint(x: 5.2, y: 10.6),
        NSPoint(x: 8.1, y: 11.2),
        NSPoint(x: 11.0, y: 10.6),
        // Bottom row (Buttons 4, 5, 6)
        NSPoint(x: 5.4, y: 7.5),
        NSPoint(x: 8.1, y: 8.1),
        NSPoint(x: 10.8, y: 7.5),
    ]

    private static func dotRect(center: NSPoint, radius: CGFloat) -> NSRect {
        NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    private static func punchButtonDots(radius: CGFloat) {
        withClearCompositing {
            for center in buttonDotCenters {
                NSBezierPath(ovalIn: dotRect(center: center, radius: radius)).fill()
            }
        }
    }

    /// Lower-right pause badge (`||`) cleanly separated from the controller body.
    private static func drawPauseBadge() {
        let cutout = NSRect(x: 10.0, y: 0.6, width: 7.6, height: 7.8)
        withClearCompositing {
            NSBezierPath(roundedRect: cutout, xRadius: 2.2, yRadius: 2.2).fill()
        }
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(x: 11.3, y: 1.6, width: 1.9, height: 5.8), xRadius: 0.7, yRadius: 0.7).fill()
        NSBezierPath(roundedRect: NSRect(x: 14.4, y: 1.6, width: 1.9, height: 5.8), xRadius: 0.7, yRadius: 0.7).fill()
    }

    /// Upper-right recording badge (ring + inner dot) echoing the physical `REC` button location.
    private static func drawRecordingBadge() {
        let center = NSPoint(x: 13.7, y: 13.7)
        withClearCompositing {
            NSBezierPath(ovalIn: dotRect(center: center, radius: 4.1)).fill()
        }
        NSColor.black.setStroke()
        let ring = NSBezierPath(ovalIn: dotRect(center: center, radius: 3.1))
        ring.lineWidth = 1.25
        ring.stroke()

        NSColor.black.setFill()
        NSBezierPath(ovalIn: dotRect(center: center, radius: 1.55)).fill()
    }

    /// Lower-right warning badge (rounded triangle + exclamation cutout).
    private static func drawAttentionBadge() {
        let halo = NSBezierPath()
        halo.move(to: NSPoint(x: 13.6, y: 9.8))
        halo.line(to: NSPoint(x: 17.8, y: 1.0))
        halo.line(to: NSPoint(x: 9.4, y: 1.0))
        halo.close()
        halo.lineJoinStyle = .round
        halo.lineWidth = 2.0
        withClearCompositing {
            halo.fill()
            halo.stroke()
        }

        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: 13.6, y: 8.6))
        tri.line(to: NSPoint(x: 17.0, y: 1.8))
        tri.line(to: NSPoint(x: 10.2, y: 1.8))
        tri.close()
        tri.lineJoinStyle = .round
        tri.lineWidth = 1.0
        NSColor.black.setFill()
        NSColor.black.setStroke()
        tri.fill()
        tri.stroke()

        withClearCompositing {
            NSBezierPath(roundedRect: NSRect(x: 13.1, y: 4.1, width: 1.0, height: 2.7), xRadius: 0.45, yRadius: 0.45)
                .fill()
            NSBezierPath(ovalIn: dotRect(center: NSPoint(x: 13.6, y: 2.9), radius: 0.62)).fill()
        }
    }

    private static func withClearCompositing(_ body: () -> Void) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        context.compositingOperation = .clear
        NSColor.black.setFill()
        NSColor.black.setStroke()
        body()
        context.restoreGraphicsState()
    }
}
