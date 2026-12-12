import CoreGraphics
import SWSCKit
import SWSCRuntime

/// Records events instead of posting them, so tests never send real input to macOS.
@MainActor
final class RecordingEventPoster: SyntheticEventPosting {
    var cursor: ScreenPoint
    var displays: [CGRect]
    private(set) var events: [SyntheticEvent] = []
    private(set) var cursorReads = 0

    init(
        cursor: ScreenPoint = ScreenPoint(x: 100, y: 200),
        displays: [CGRect] = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]
    ) {
        self.cursor = cursor
        self.displays = displays
    }

    func cursorLocation() -> ScreenPoint {
        cursorReads += 1
        return cursor
    }

    func constrainToDisplays(_ point: ScreenPoint, from origin: ScreenPoint) -> ScreenPoint {
        ScreenGeometry.constrain(point, from: origin, to: displays)
    }

    func post(_ event: SyntheticEvent) {
        events.append(event)
        switch event.kind {
        case .mouseMoved, .mouseDragged:
            if let location = event.location {
                cursor = location
            }
        default:
            break
        }
    }

    /// Returns the recorded events and clears the log.
    func take() -> [SyntheticEvent] {
        defer { events.removeAll() }
        return events
    }
}

/// A switchable stand-in for `AXIsProcessTrusted()`.
@MainActor
final class AccessibilitySwitch {
    var isTrusted: Bool
    private(set) var checks = 0

    init(isTrusted: Bool = true) {
        self.isTrusted = isTrusted
    }

    func check() -> Bool {
        checks += 1
        return isTrusted
    }
}

/// Builds a synthesizer wired to fakes.
@MainActor
func makeSynthesizer(
    trusted: Bool = true,
    poster: RecordingEventPoster = RecordingEventPoster()
) -> (CGEventSynthesizer, RecordingEventPoster, AccessibilitySwitch) {
    let access = AccessibilitySwitch(isTrusted: trusted)
    let synthesizer = CGEventSynthesizer(poster: poster, isAccessibilityTrusted: { access.check() })
    return (synthesizer, poster, access)
}

/// A recording `EventSynthesizing` fake for runtime components (`MacroRunner`,
/// `ContinuousAxisTicker`, `RuntimeCoordinator`) that follows the same tracking rules.
@MainActor
final class FakeEventSynthesizer: EventSynthesizing {
    enum Call: Hashable {
        case keyDown(UInt16, [KeyModifier])
        case keyUp(UInt16, [KeyModifier])
        case keyTap(UInt16, [KeyModifier])
        case mouseDown(MouseButton)
        case mouseUp(MouseButton)
        case mouseClick(MouseButton, Int)
        case moveMouse(Double, Double)
        case scroll(Int, Int, ScrollUnit)
        case releaseAll
    }

    var accessibilityStatus: AccessibilityStatus = .trusted
    private(set) var calls: [Call] = []
    private(set) var transitions: [OutputTransition] = []
    private(set) var tracker = ActiveOutputTracker()

    @discardableResult
    func refreshAccessibilityStatus() -> AccessibilityStatus {
        accessibilityStatus
    }

    @discardableResult
    func keyDown(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        calls.append(.keyDown(keyCode, modifiers))
        return record(tracker.pressKey(keyCode, modifiers: modifiers))
    }

    @discardableResult
    func keyUp(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        calls.append(.keyUp(keyCode, modifiers))
        return record(tracker.releaseKey(keyCode, modifiers: modifiers))
    }

    @discardableResult
    func keyTap(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        calls.append(.keyTap(keyCode, modifiers))
        return record(tracker.tapTransitions(keyCode, modifiers: modifiers))
    }

    @discardableResult
    func mouseDown(_ button: MouseButton) -> SynthesisOutcome {
        calls.append(.mouseDown(button))
        return record(tracker.pressMouseButton(button))
    }

    @discardableResult
    func mouseUp(_ button: MouseButton) -> SynthesisOutcome {
        calls.append(.mouseUp(button))
        return record(tracker.releaseMouseButton(button))
    }

    @discardableResult
    func mouseClick(_ button: MouseButton, clickCount: Int) -> SynthesisOutcome {
        calls.append(.mouseClick(button, clickCount))
        return .posted(eventCount: clickCount * 2)
    }

    @discardableResult
    func moveMouse(deltaX: Double, deltaY: Double) -> SynthesisOutcome {
        calls.append(.moveMouse(deltaX, deltaY))
        return .posted(eventCount: 1)
    }

    @discardableResult
    func scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit) -> SynthesisOutcome {
        calls.append(.scroll(deltaX, deltaY, unit))
        return .posted(eventCount: 1)
    }

    @discardableResult
    func releaseAll() -> SynthesisOutcome {
        calls.append(.releaseAll)
        return record(tracker.releaseAll())
    }

    private func record(_ new: [OutputTransition]) -> SynthesisOutcome {
        transitions += new
        return new.isEmpty ? .noChange : .posted(eventCount: new.count)
    }
}
