// CoreGraphics implementation of `EventSynthesizing`, routed through `ActiveOutputTracker`.
// See `docs/architecture.md` Section 5.1 for the stuck-key and Accessibility invariants.
//
// The synthesizer only builds `SyntheticEvent` values; a `SyntheticEventPosting` backend turns them
// into `CGEvent`s. Tests inject a fake backend and trust check, so they never post real events.

import ApplicationServices
import CoreGraphics
import SWSCKit

/// A point in the macOS global display space (origin at the top-left of the main display).
public struct ScreenPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = ScreenPoint(x: 0, y: 0)
}

/// A fully described low-level input event, ready to be turned into one `CGEvent`.
public struct SyntheticEvent: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case keyDown(UInt16)
        case keyUp(UInt16)
        /// A `.flagsChanged` event that presses the modifier's key.
        case modifierDown(KeyModifier)
        /// A `.flagsChanged` event that releases the modifier's key.
        case modifierUp(KeyModifier)
        case mouseDown(MouseButton, clickState: Int)
        case mouseUp(MouseButton, clickState: Int)
        case mouseMoved(deltaX: Int, deltaY: Int)
        case mouseDragged(MouseButton, deltaX: Int, deltaY: Int)
        /// `deltaY > 0` scrolls up, `deltaX > 0` scrolls right.
        case scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit)
    }

    public var kind: Kind
    /// The modifiers active when this event is delivered (its `CGEventFlags`).
    public var modifiers: Set<KeyModifier>
    /// The cursor position for mouse button and motion events; `nil` for keyboard and scroll events.
    public var location: ScreenPoint?

    public init(kind: Kind, modifiers: Set<KeyModifier> = [], location: ScreenPoint? = nil) {
        self.kind = kind
        self.modifiers = modifiers
        self.location = location
    }
}

/// The low-level backend that reads the cursor and posts events.
///
/// `CGEventPoster` is the production backend; tests inject a recording fake.
@MainActor
public protocol SyntheticEventPosting: AnyObject {
    /// The current cursor position.
    func cursorLocation() -> ScreenPoint
    /// `point` moved onto the visible display area; `origin` is where the motion started.
    func constrainToDisplays(_ point: ScreenPoint, from origin: ScreenPoint) -> ScreenPoint
    /// Posts one event.
    func post(_ event: SyntheticEvent)
}

/// Synthesizes input with `CGEvent`s posted to the HID event tap.
///
/// - Every press, release, and `releaseAll()` goes through an `ActiveOutputTracker`, so duplicate
///   presses post nothing, overlapping holds share modifiers, and no key, modifier, or mouse
///   button stays held.
/// - Accessibility is checked before every request. Without it, presses are neither posted nor
///   tracked and return `.accessibilityNotTrusted`; releases still clear the tracked state and are
///   posted best effort. `onAccessibilityStatusChange` reports every status change.
/// - Every event carries the flags of the modifiers held at that moment.
/// - While a mouse button is held, relative motion posts the button-matched drag event.
@MainActor
public final class CGEventSynthesizer: EventSynthesizing {
    public private(set) var accessibilityStatus: AccessibilityStatus = .unknown
    /// Called on the main actor whenever `accessibilityStatus` changes.
    public var onAccessibilityStatusChange: (@MainActor (AccessibilityStatus) -> Void)?
    /// Everything currently held.
    public private(set) var tracker = ActiveOutputTracker()

    private let poster: any SyntheticEventPosting
    private let isAccessibilityTrusted: @MainActor () -> Bool

    /// A synthesizer that posts real events through `CGEventPoster` and checks `AXIsProcessTrusted()`.
    public convenience init() {
        self.init(poster: CGEventPoster(), isAccessibilityTrusted: { AXIsProcessTrusted() })
    }

    /// A synthesizer with an injected backend and Accessibility check (used by tests).
    public init(poster: any SyntheticEventPosting, isAccessibilityTrusted: @escaping @MainActor () -> Bool) {
        self.poster = poster
        self.isAccessibilityTrusted = isAccessibilityTrusted
    }

    @discardableResult
    public func refreshAccessibilityStatus() -> AccessibilityStatus {
        let status: AccessibilityStatus = isAccessibilityTrusted() ? .trusted : .notTrusted
        if status != accessibilityStatus {
            accessibilityStatus = status
            onAccessibilityStatusChange?(status)
        }
        return status
    }

    // MARK: - Keyboard

    @discardableResult
    public func keyDown(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        guard isTrusted() else { return .accessibilityNotTrusted }
        let before = tracker.activeModifiers
        return post(tracker.pressKey(keyCode, modifiers: modifiers), startingWith: before, trusted: true)
    }

    @discardableResult
    public func keyUp(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        let before = tracker.activeModifiers
        let transitions = tracker.releaseKey(keyCode, modifiers: modifiers)
        return postRelease(transitions, startingWith: before)
    }

    @discardableResult
    public func keyTap(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        guard isTrusted() else { return .accessibilityNotTrusted }
        let transitions = tracker.tapTransitions(keyCode, modifiers: modifiers)
        return post(transitions, startingWith: tracker.activeModifiers, trusted: true)
    }

    // MARK: - Mouse buttons

    @discardableResult
    public func mouseDown(_ button: MouseButton) -> SynthesisOutcome {
        guard isTrusted() else { return .accessibilityNotTrusted }
        let before = tracker.activeModifiers
        return post(tracker.pressMouseButton(button), startingWith: before, trusted: true)
    }

    @discardableResult
    public func mouseUp(_ button: MouseButton) -> SynthesisOutcome {
        let before = tracker.activeModifiers
        return postRelease(tracker.releaseMouseButton(button), startingWith: before)
    }

    @discardableResult
    public func mouseClick(_ button: MouseButton, clickCount: Int) -> SynthesisOutcome {
        guard ProfileSchema.clickCountRange.contains(clickCount) else { return .noChange }
        guard isTrusted() else { return .accessibilityNotTrusted }
        guard !tracker.isHeld(button) else { return .noChange }
        let location = poster.cursorLocation()
        let modifiers = tracker.activeModifiers
        for clickState in 1...clickCount {
            poster.post(
                SyntheticEvent(
                    kind: .mouseDown(button, clickState: clickState), modifiers: modifiers, location: location
                ))
            poster.post(
                SyntheticEvent(
                    kind: .mouseUp(button, clickState: clickState), modifiers: modifiers, location: location
                ))
        }
        return .posted(eventCount: clickCount * 2)
    }

    // MARK: - Motion & scrolling

    @discardableResult
    public func moveMouse(deltaX: Double, deltaY: Double) -> SynthesisOutcome {
        guard deltaX.isFinite, deltaY.isFinite, deltaX != 0 || deltaY != 0 else { return .noChange }
        guard isTrusted() else { return .accessibilityNotTrusted }
        let origin = poster.cursorLocation()
        let target = poster.constrainToDisplays(
            ScreenPoint(x: origin.x + deltaX, y: origin.y + deltaY), from: origin
        )
        // The delta fields keep the requested motion even when the cursor is pinned at a display
        // edge, because apps that read relative motion use them instead of the position.
        let fieldX = Self.deltaField(deltaX)
        let fieldY = Self.deltaField(deltaY)
        let kind: SyntheticEvent.Kind
        if let button = tracker.dragButton {
            kind = .mouseDragged(button, deltaX: fieldX, deltaY: fieldY)
        } else {
            kind = .mouseMoved(deltaX: fieldX, deltaY: fieldY)
        }
        poster.post(SyntheticEvent(kind: kind, modifiers: tracker.activeModifiers, location: target))
        return .posted(eventCount: 1)
    }

    @discardableResult
    public func scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit) -> SynthesisOutcome {
        guard deltaX != 0 || deltaY != 0 else { return .noChange }
        guard isTrusted() else { return .accessibilityNotTrusted }
        poster.post(
            SyntheticEvent(
                kind: .scroll(deltaX: deltaX, deltaY: deltaY, unit: unit), modifiers: tracker.activeModifiers
            ))
        return .posted(eventCount: 1)
    }

    // MARK: - Release all

    @discardableResult
    public func releaseAll() -> SynthesisOutcome {
        let before = tracker.activeModifiers
        return postRelease(tracker.releaseAll(), startingWith: before)
    }

    // MARK: - Private

    private func isTrusted() -> Bool {
        refreshAccessibilityStatus() == .trusted
    }

    /// Posts releases best effort: they are always sent, even without Accessibility, because a
    /// dropped release is harmless and a delivered one prevents a stuck key.
    private func postRelease(_ transitions: [OutputTransition], startingWith modifiers: Set<KeyModifier>)
        -> SynthesisOutcome
    {
        guard !transitions.isEmpty else { return .noChange }
        return post(transitions, startingWith: modifiers, trusted: isTrusted())
    }

    private func post(
        _ transitions: [OutputTransition],
        startingWith modifiers: Set<KeyModifier>,
        trusted: Bool
    ) -> SynthesisOutcome {
        guard !transitions.isEmpty else { return .noChange }
        var flags = modifiers
        var cursor: ScreenPoint?
        func location() -> ScreenPoint {
            if let cursor { return cursor }
            let current = poster.cursorLocation()
            cursor = current
            return current
        }
        for transition in transitions {
            let event: SyntheticEvent
            switch transition {
            case let .keyDown(keyCode):
                event = SyntheticEvent(kind: .keyDown(keyCode), modifiers: flags)
            case let .keyUp(keyCode):
                event = SyntheticEvent(kind: .keyUp(keyCode), modifiers: flags)
            case let .modifierDown(modifier):
                flags.insert(modifier)
                event = SyntheticEvent(kind: .modifierDown(modifier), modifiers: flags)
            case let .modifierUp(modifier):
                flags.remove(modifier)
                event = SyntheticEvent(kind: .modifierUp(modifier), modifiers: flags)
            case let .mouseDown(button):
                event = SyntheticEvent(kind: .mouseDown(button, clickState: 1), modifiers: flags, location: location())
            case let .mouseUp(button):
                event = SyntheticEvent(kind: .mouseUp(button, clickState: 1), modifiers: flags, location: location())
            }
            poster.post(event)
        }
        return trusted ? .posted(eventCount: transitions.count) : .accessibilityNotTrusted
    }

    /// Rounds a motion delta to the integer `mouseEventDeltaX/Y` field, saturating on overflow.
    private static func deltaField(_ delta: Double) -> Int {
        let rounded = delta.rounded()
        let limit = Double(Int32.max)
        return Int(min(max(rounded, -limit), limit))
    }
}

// MARK: - CoreGraphics backend

/// The production backend: posts events built from a `.hidSystemState` source to `.cghidEventTap`.
@MainActor
public final class CGEventPoster: SyntheticEventPosting {
    private let source: CGEventSource?

    public init() {
        source = CGEventSource(stateID: .hidSystemState)
        // By default macOS suppresses local keyboard and mouse input for 0.25 s after a program
        // posts an event; the physical keyboard and mouse must keep working while the puck drives
        // the cursor or scrolls at ~60 Hz.
        source?.localEventsSuppressionInterval = 0
    }

    public func cursorLocation() -> ScreenPoint {
        guard let location = CGEvent(source: nil)?.location else { return .zero }
        return ScreenPoint(x: Double(location.x), y: Double(location.y))
    }

    public func constrainToDisplays(_ point: ScreenPoint, from origin: ScreenPoint) -> ScreenPoint {
        let displays = Self.activeDisplayBounds()
        return ScreenGeometry.constrain(point, from: origin, to: displays)
    }

    public func post(_ event: SyntheticEvent) {
        event.makeCGEvent(source: source)?.post(tap: .cghidEventTap)
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// Pure display-clamping math used by `CGEventPoster`.
public enum ScreenGeometry {
    /// Returns `point` unchanged when it lies on any display; otherwise clamps it into the display
    /// that contains `origin` (or the first display). Without displays, returns `point`.
    public static func constrain(_ point: ScreenPoint, from origin: ScreenPoint, to displays: [CGRect]) -> ScreenPoint {
        guard !displays.isEmpty else { return point }
        let candidate = CGPoint(x: point.x, y: point.y)
        if displays.contains(where: { $0.contains(candidate) }) {
            return point
        }
        let start = CGPoint(x: origin.x, y: origin.y)
        let display = displays.first { $0.contains(start) } ?? displays[0]
        return ScreenPoint(
            x: min(max(point.x, Double(display.minX)), Double(display.maxX) - 1),
            y: min(max(point.y, Double(display.minY)), Double(display.maxY) - 1)
        )
    }
}

// MARK: - CGEvent mapping

extension KeyModifier {
    /// The `CGEventFlags` mask of this modifier.
    public var eventFlag: CGEventFlags {
        switch self {
        case .command: return .maskCommand
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .function: return .maskSecondaryFn
        }
    }

    /// The combined `CGEventFlags` of `modifiers`.
    public static func eventFlags(_ modifiers: Set<KeyModifier>) -> CGEventFlags {
        modifiers.reduce(into: CGEventFlags()) { $0.insert($1.eventFlag) }
    }
}

extension MouseButton {
    /// The `mouseEventButtonNumber` of this button (`0` left, `1` right, `2` middle, `3`, `4`).
    public var buttonNumber: Int64 {
        switch self {
        case .left: return 0
        case .right: return 1
        case .middle: return 2
        case .button4: return 3
        case .button5: return 4
        }
    }

    public var downEventType: CGEventType {
        switch self {
        case .left: return .leftMouseDown
        case .right: return .rightMouseDown
        case .middle, .button4, .button5: return .otherMouseDown
        }
    }

    public var upEventType: CGEventType {
        switch self {
        case .left: return .leftMouseUp
        case .right: return .rightMouseUp
        case .middle, .button4, .button5: return .otherMouseUp
        }
    }

    public var draggedEventType: CGEventType {
        switch self {
        case .left: return .leftMouseDragged
        case .right: return .rightMouseDragged
        case .middle, .button4, .button5: return .otherMouseDragged
        }
    }
}

extension SyntheticEvent {
    /// Builds the `CGEvent` for this description without posting it.
    public func makeCGEvent(source: CGEventSource?) -> CGEvent? {
        let event: CGEvent?
        switch kind {
        case let .keyDown(keyCode):
            event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: true)
        case let .keyUp(keyCode):
            event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: false)
        case let .modifierDown(modifier), let .modifierUp(modifier):
            let isDown: Bool
            if case .modifierDown = kind { isDown = true } else { isDown = false }
            event = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(modifier.virtualKeyCode), keyDown: isDown
            )
            event?.type = .flagsChanged
        case let .mouseDown(button, clickState):
            event = Self.mouseEvent(source, button.downEventType, button, location, clickState: clickState)
        case let .mouseUp(button, clickState):
            event = Self.mouseEvent(source, button.upEventType, button, location, clickState: clickState)
        case let .mouseMoved(deltaX, deltaY):
            event = Self.mouseEvent(source, .mouseMoved, .left, location, clickState: 0)
            event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
            event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
        case let .mouseDragged(button, deltaX, deltaY):
            event = Self.mouseEvent(source, button.draggedEventType, button, location, clickState: 1)
            event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(deltaX))
            event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(deltaY))
        case let .scroll(deltaX, deltaY, unit):
            // Wheel 1 is vertical (positive scrolls up); wheel 2 is horizontal (positive scrolls left).
            event = CGEvent(
                scrollWheelEvent2Source: source,
                units: unit == .line ? .line : .pixel,
                wheelCount: 2,
                wheel1: Self.wheelValue(deltaY),
                wheel2: Self.negatedWheelValue(deltaX),
                wheel3: 0
            )
            if unit == .pixel {
                event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            }
        }
        event?.flags = KeyModifier.eventFlags(modifiers)
        return event
    }

    private static func mouseEvent(
        _ source: CGEventSource?,
        _ type: CGEventType,
        _ button: MouseButton,
        _ location: ScreenPoint?,
        clickState: Int
    ) -> CGEvent? {
        let point = location.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero
        let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: CGMouseButton(rawValue: UInt32(button.buttonNumber)) ?? .center
        )
        event?.setIntegerValueField(.mouseEventButtonNumber, value: button.buttonNumber)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        return event
    }

    private static func wheelValue(_ delta: Int) -> Int32 {
        Int32(clamping: delta)
    }

    /// `-delta` as a wheel value, saturating instead of trapping on overflow.
    private static func negatedWheelValue(_ delta: Int) -> Int32 {
        let value = Int32(clamping: delta)
        return value == .min ? .max : -value
    }
}
