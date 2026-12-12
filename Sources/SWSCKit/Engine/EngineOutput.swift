// Typed outputs of the pure mapping engine (Stage 3.3), consumed by `RuntimeCoordinator` (Stage 4).
// Source of truth: `docs/architecture.md` (Sections 3, 5.1, 5.2) and `docs/profile-schema.md` (Section 2).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

/// The physical control that originated an engine event or owns an active hold.
///
/// Holds are keyed by this value, never by layer (`docs/architecture.md` Section 5.2), so a `Shift` change
/// while a control is held cannot orphan or re-route its release.
public enum EngineControlSource: Hashable, Sendable, CustomStringConvertible {
    /// A programmable button (`button1...6`, `zoomIn`, `zoomOut`, `rec`).
    case button(MappableButton)
    /// A discrete puck direction (`left`, `right`, `forward`, `back`, `counterClockwise`, `clockwise`).
    case axisDirection(PuckDirection)

    /// The programmable button, or `nil` for a puck direction.
    public var button: MappableButton? {
        if case let .button(button) = self { return button }
        return nil
    }

    /// The puck direction, or `nil` for a button.
    public var axisDirection: PuckDirection? {
        if case let .axisDirection(direction) = self { return direction }
        return nil
    }

    /// A stable name: the button or direction raw value (`"button1"`, `"left"`, `"clockwise"`).
    ///
    /// `RuntimeCoordinator` maps `.button(b)` to `MacroSource.button(b)` and `.axisDirection(d)` to
    /// `MacroSource.control(d.rawValue)`.
    public var name: String {
        switch self {
        case let .button(button): button.rawValue
        case let .axisDirection(direction): direction.rawValue
        }
    }

    public var description: String {
        switch self {
        case let .button(button): "button(\(button.rawValue))"
        case let .axisDirection(direction): "axisDirection(\(direction.rawValue))"
        }
    }
}

/// One discrete output the engine asks the runtime to perform, in order.
///
/// Every `keyDown`/`mouseDown` the engine emits is matched by exactly one later `keyUp`/`mouseUp` with the
/// same value (on the originating control's release, on centering for a continuous `holdMouseButton`, or
/// at a boundary transition). Taps, clicks, and scroll steps are self-contained.
public enum EngineEvent: Hashable, Sendable, CustomStringConvertible {
    /// Press and hold `KeyCombo` (modifiers + key) until the matching `keyUp`.
    case keyDown(KeyCombo)
    /// Release a combo previously sent with `keyDown`.
    case keyUp(KeyCombo)
    /// A complete press + release.
    case keyTap(KeyCombo)
    /// Press and hold a mouse button until the matching `mouseUp`.
    case mouseDown(MouseButton)
    /// Release a mouse button previously sent with `mouseDown`.
    case mouseUp(MouseButton)
    /// A single, double, or triple click (`clickCount` in `1...3`).
    case mouseClick(button: MouseButton, clickCount: Int)
    /// One discrete scroll impulse, with the profile's raw `deltaX`/`deltaY`.
    case scrollStep(deltaX: Int, deltaY: Int)
    /// Start (or toggle, per `MacroRunner` semantics) `macro` for `source`.
    case macroTrigger(MacroDefinition, source: EngineControlSource)
    /// The control that triggered a `.repeatWhileHeld` macro was released.
    case macroRelease(source: EngineControlSource)
    /// Cancel every running macro (emitted at every boundary transition).
    case cancelAllMacros

    public var description: String {
        switch self {
        case let .keyDown(combo): "keyDown(\(combo.keyCode)\(Self.describe(combo.modifiers)))"
        case let .keyUp(combo): "keyUp(\(combo.keyCode)\(Self.describe(combo.modifiers)))"
        case let .keyTap(combo): "keyTap(\(combo.keyCode)\(Self.describe(combo.modifiers)))"
        case let .mouseDown(button): "mouseDown(\(button.rawValue))"
        case let .mouseUp(button): "mouseUp(\(button.rawValue))"
        case let .mouseClick(button, clickCount): "mouseClick(\(button.rawValue) x\(clickCount))"
        case let .scrollStep(deltaX, deltaY): "scrollStep(\(deltaX), \(deltaY))"
        case let .macroTrigger(macro, source): "macroTrigger(\(macro.name), \(source))"
        case let .macroRelease(source): "macroRelease(\(source))"
        case .cancelAllMacros: "cancelAllMacros"
        }
    }

    private static func describe(_ modifiers: [KeyModifier]) -> String {
        modifiers.isEmpty ? "" : " " + modifiers.map(\.rawValue).joined(separator: "+")
    }
}

/// The conditioned velocity of a continuous scroll source.
///
/// `velocityX`/`velocityY` are in `-1.0...1.0`: deadzone removed, response curve applied, and the binding's
/// invert flags applied. Signs keep the puck convention (`X > 0` = right, `Y > 0` = back toward the user,
/// `Rz > 0` = clockwise); `ContinuousAxisTicker` owns the mapping to `CGEvent` scroll direction and rate.
public struct ContinuousScrollOutput: Hashable, Sendable {
    public var velocityX: Double
    public var velocityY: Double
    /// The binding's `speed` multiplier (not applied to the velocity).
    public var speed: Double

    public init(velocityX: Double, velocityY: Double, speed: Double) {
        self.velocityX = velocityX
        self.velocityY = velocityY
        self.speed = speed
    }

    /// `true` while the source has a non-zero velocity.
    public var isActive: Bool { velocityX != 0 || velocityY != 0 }
}

/// The conditioned velocity of `X`/`Y` in `continuousMouse` mode.
///
/// `velocityX`/`velocityY` are in `-1.0...1.0` (deadzone, curve, and invert flags applied; `X > 0` = right,
/// `Y > 0` = back toward the user, i.e. down on screen).
public struct ContinuousMouseOutput: Hashable, Sendable {
    public var velocityX: Double
    public var velocityY: Double
    /// The binding's `speed` multiplier (not applied to the velocity).
    public var speed: Double
    /// The binding's configured `holdMouseButton` (held only while deflected; see
    /// `ContinuousAxesSnapshot.heldMouseButton` for what is actually held now).
    public var holdMouseButton: MouseButton?

    public init(velocityX: Double, velocityY: Double, speed: Double, holdMouseButton: MouseButton?) {
        self.velocityX = velocityX
        self.velocityY = velocityY
        self.speed = speed
        self.holdMouseButton = holdMouseButton
    }

    /// `true` while the cursor should move.
    public var isActive: Bool { velocityX != 0 || velocityY != 0 }
}

/// The level state of every continuous axis output, for `ContinuousAxisTicker`.
///
/// A field is `nil` when the active layer does not bind that source in that mode. The ticker runs only
/// while `isActive` is `true`. Mouse button presses and releases for `holdMouseButton` are emitted as
/// explicit `mouseDown`/`mouseUp` events; `heldMouseButton` tells the ticker to post button-matched
/// `*MouseDragged` events instead of `.mouseMoved`.
public struct ContinuousAxesSnapshot: Hashable, Sendable {
    /// `X`/`Y` in `continuousMouse` mode.
    public var mouse: ContinuousMouseOutput?
    /// `X`/`Y` in `continuousScroll` mode.
    public var xyScroll: ContinuousScrollOutput?
    /// `Rz` in `continuousScroll` mode, already routed to its `ScrollAxis` (vertical -> `velocityY`,
    /// horizontal -> `velocityX`).
    public var rzScroll: ContinuousScrollOutput?
    /// The continuous `holdMouseButton` the engine currently holds down (after a `mouseDown`, before the
    /// matching `mouseUp`), or `nil`.
    public var heldMouseButton: MouseButton?

    public init(
        mouse: ContinuousMouseOutput? = nil,
        xyScroll: ContinuousScrollOutput? = nil,
        rzScroll: ContinuousScrollOutput? = nil,
        heldMouseButton: MouseButton? = nil
    ) {
        self.mouse = mouse
        self.xyScroll = xyScroll
        self.rzScroll = rzScroll
        self.heldMouseButton = heldMouseButton
    }

    /// No continuous source bound and nothing held.
    public static let idle = ContinuousAxesSnapshot()

    /// `true` while any continuous source has a non-zero velocity.
    public var isActive: Bool {
        (mouse?.isActive ?? false) || (xyScroll?.isActive ?? false) || (rzScroll?.isActive ?? false)
    }
}

/// The result of one `MappingEngine` call: what to perform now and the state to show.
///
/// Perform `actions` strictly in order, then apply `continuousAxes` to the ticker and send `leds` to the
/// device (`DeviceSessionManager` deduplicates unchanged reports). Re-arm the deadline timer for
/// `nextDeadline` after every call.
public struct EngineOutput: Equatable, Sendable {
    /// Ordered discrete outputs.
    public var actions: [EngineEvent]
    /// The continuous axis state after this call.
    public var continuousAxes: ContinuousAxesSnapshot
    /// The active layer (`ProfileSwitchPosition` + debounced `ShiftMask`).
    public var layer: LayerKey
    /// The desired LED state (slot values are always `0...2`).
    public var leds: LEDStateReport
    /// Whether mapping is paused.
    public var isPaused: Bool
    /// The next instant to call `advance(to:)`, or `nil` when nothing is pending.
    public var nextDeadline: ContinuousClock.Instant?
    /// Committed (debounced) physical button edges produced by `process(report:at:)` or `advance(to:)`.
    /// Empty for boundary transitions (`synchronize`, `reset`, `setProfile`, `setPaused`, etc.) so
    /// already-held buttons never trigger recording gestures.
    public var committedButtonEdges: [ButtonEdge]

    public init(
        actions: [EngineEvent],
        continuousAxes: ContinuousAxesSnapshot,
        layer: LayerKey,
        leds: LEDStateReport,
        isPaused: Bool,
        nextDeadline: ContinuousClock.Instant?,
        committedButtonEdges: [ButtonEdge] = []
    ) {
        self.actions = actions
        self.continuousAxes = continuousAxes
        self.layer = layer
        self.leds = leds
        self.isPaused = isPaused
        self.nextDeadline = nextDeadline
        self.committedButtonEdges = committedButtonEdges
    }

    /// The active physical profile switch position.
    public var profileSwitchPosition: ProfileSwitchPosition { layer.position }

    /// The active debounced `Shift` mask.
    public var shiftMask: ShiftMask { layer.shiftMask }
}
