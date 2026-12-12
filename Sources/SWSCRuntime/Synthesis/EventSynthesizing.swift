// The output side of the runtime: everything the mapping engine, macro runner, and continuous
// axis ticker may synthesize, abstracted from CoreGraphics so callers can be tested with a fake.
// See `docs/architecture.md` (Sections 3 and 5.1).

import SWSCKit

/// The unit of a synthesized scroll wheel delta.
public enum ScrollUnit: String, CaseIterable, Hashable, Sendable {
    /// Whole lines, as one notch of a scroll wheel (discrete `scrollStep` actions).
    case line
    /// Pixels, for smooth continuous scrolling (`continuousScroll` axis bindings).
    case pixel
}

/// Whether macOS lets this process synthesize input events.
///
/// `CGEvent.post` silently drops events when the process is not trusted for Accessibility,
/// so the runtime and UI read this status instead of assuming that posted events arrived.
public enum AccessibilityStatus: String, Hashable, Sendable {
    /// Not checked yet.
    case unknown
    /// Accessibility access is granted; synthesized events are delivered.
    case trusted
    /// Accessibility access is missing or was revoked; synthesized events would be dropped.
    case notTrusted

    /// Actionable guidance for the user, or `nil` when no action is needed.
    public var guidance: String? {
        switch self {
        case .trusted, .unknown:
            return nil
        case .notTrusted:
            return "OpenSWSC cannot send keyboard and mouse events. Allow OpenSWSC in System Settings > "
                + "Privacy & Security > Accessibility, then restart mapping."
        }
    }
}

/// The result of one synthesis request.
public enum SynthesisOutcome: Hashable, Sendable {
    /// The request posted this many low-level events (always at least `1`).
    case posted(eventCount: Int)
    /// Nothing needed to be posted: the output was already in the requested state (a duplicate
    /// press or a release without a matching press), the delta was zero, or the request was out of
    /// range (for example a `clickCount` outside `1...3`).
    case noChange
    /// Accessibility access is missing, so macOS would drop the events.
    ///
    /// Presses are not posted and not tracked. Releases still update the tracked state and are
    /// posted best effort, so nothing stays held once access comes back.
    case accessibilityNotTrusted

    /// `true` when at least one event was posted.
    public var didPost: Bool {
        if case .posted = self { return true }
        return false
    }
}

/// Synthesizes keyboard, mouse, and scroll input on behalf of the runtime.
///
/// Every implementation must route holds through an `ActiveOutputTracker` so that duplicate
/// presses never post redundant down events, overlapping holds share modifiers safely, unmatched
/// releases are ignored, and `releaseAll()` leaves macOS input state completely clean.
///
/// Coordinates follow the macOS global display space (origin at the top-left of the main
/// display, `y` grows downward). Key codes are macOS virtual key codes (`CGKeyCode`).
@MainActor
public protocol EventSynthesizing: AnyObject {
    /// The last known Accessibility status (updated on every synthesis request).
    var accessibilityStatus: AccessibilityStatus { get }

    /// Re-checks Accessibility access without posting anything (never prompts the user).
    @discardableResult
    func refreshAccessibilityStatus() -> AccessibilityStatus

    /// Starts holding `keyCode` together with `modifiers` (a `keyHold` press or macro `keyDown`).
    ///
    /// A key code of a modifier key (for example `0x38` Shift) holds that modifier instead of a key.
    @discardableResult
    func keyDown(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome

    /// Stops one hold of `keyCode` started by `keyDown(_:modifiers:)`.
    ///
    /// Pass the same modifiers as the matching press so overlapping holds of one key release in the
    /// right order. The tracker only ever releases modifiers that a hold of this key pressed.
    @discardableResult
    func keyUp(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome

    /// Sends a complete press and release of `keyCode` with `modifiers` (a `keyTap`).
    ///
    /// Modifiers that are already held stay held; extra modifiers are pressed only for the tap.
    /// A tap of a key that is currently held is skipped (`.noChange`) so the hold is not broken.
    @discardableResult
    func keyTap(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome

    /// Starts holding `button` (a `mouseButtonHold` press or `continuousMouse.holdMouseButton`).
    @discardableResult
    func mouseDown(_ button: MouseButton) -> SynthesisOutcome

    /// Stops one hold of `button`.
    @discardableResult
    func mouseUp(_ button: MouseButton) -> SynthesisOutcome

    /// Sends a single, double, or triple click (`clickCount` `1...3`) at the cursor.
    ///
    /// A click of a button that is currently held is skipped (`.noChange`) so the hold is not broken.
    @discardableResult
    func mouseClick(_ button: MouseButton, clickCount: Int) -> SynthesisOutcome

    /// Moves the cursor by a relative delta in points (`deltaY > 0` moves down).
    ///
    /// While a mouse button is held, this posts the button-matched drag event instead of a move.
    @discardableResult
    func moveMouse(deltaX: Double, deltaY: Double) -> SynthesisOutcome

    /// Scrolls by a 2D delta (`deltaY > 0` scrolls up, `deltaX > 0` scrolls right).
    @discardableResult
    func scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit) -> SynthesisOutcome

    /// Releases every held key, mouse button, and modifier, in that order. Idempotent.
    @discardableResult
    func releaseAll() -> SynthesisOutcome
}

extension EventSynthesizing {
    /// Starts holding `combo` (a `keyHold` press).
    @discardableResult
    public func keyDown(_ combo: KeyCombo) -> SynthesisOutcome {
        keyDown(combo.keyCode, modifiers: combo.modifiers)
    }

    /// Stops one hold of `combo` (a `keyHold` release).
    @discardableResult
    public func keyUp(_ combo: KeyCombo) -> SynthesisOutcome {
        keyUp(combo.keyCode, modifiers: combo.modifiers)
    }

    /// Taps `combo` (a `keyTap` action).
    @discardableResult
    public func keyTap(_ combo: KeyCombo) -> SynthesisOutcome {
        keyTap(combo.keyCode, modifiers: combo.modifiers)
    }
}
