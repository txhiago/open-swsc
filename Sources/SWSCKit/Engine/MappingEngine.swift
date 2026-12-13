// Pure, clock-injected mapping engine and layer resolver (Stage 3.3).
// Source of truth: `docs/architecture.md` (Sections 3, 4, 5.1-5.3), `docs/profile-schema.md` (Sections 2-3),
// ADR-0001 (`REC` phasing), and ADR-0003 (Shift layers, signal conditioning, axis modes).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

// MARK: - Layer resolution

/// Resolves what a control does in a layer, honoring `Profile.fallbackToBaseLayer`.
public enum LayerResolver {
    /// The action of `button` in `layer`.
    ///
    /// An unbound entry (`.none` or missing) on a shifted layer falls back to the same switch position's
    /// base layer (`p<N>-s0`) when `fallbackToBaseLayer` is `true`. An explicit `.disabled` never falls back.
    public static func action(for button: MappableButton, in layer: LayerKey, profile: Profile) -> Action {
        let own = profile.layers[layer]?.buttons[button]?.action ?? .none
        guard own == .none, profile.fallbackToBaseLayer, layer.shiftMask != .base else { return own }
        return profile.layers[layer.baseLayer]?.buttons[button]?.action ?? .none
    }

    /// The axis configuration in effect for `layer`: the layer's `axesOverride`, else (shifted layer with
    /// `fallbackToBaseLayer`) the base layer's `axesOverride`, else `Profile.defaultAxes`.
    public static func axes(for layer: LayerKey, profile: Profile) -> AxisConfig {
        if let own = profile.layers[layer]?.axesOverride {
            return own
        }
        if profile.fallbackToBaseLayer, layer.shiftMask != .base,
            let base = profile.layers[layer.baseLayer]?.axesOverride
        {
            return base
        }
        return profile.defaultAxes
    }

    /// The action of a discrete puck direction in `layer` (`.none` unless its axis is in
    /// `discreteDirections` mode with that direction bound).
    public static func action(for direction: PuckDirection, in layer: LayerKey, profile: Profile) -> Action {
        let config = axes(for: layer, profile: profile)
        switch direction {
        case .left, .right, .forward, .back:
            guard case let .discreteDirections(left, right, forward, back) = config.xy else { return .none }
            let action =
                switch direction {
                case .left: left
                case .right: right
                case .forward: forward
                default: back
                }
            return action ?? .none
        case .counterClockwise, .clockwise:
            guard case let .discreteDirections(counterClockwise, clockwise) = config.rz else { return .none }
            return (direction == .counterClockwise ? counterClockwise : clockwise) ?? .none
        }
    }

    /// `true` when `action` produces output (not `.none` and not `.disabled`).
    public static func isBound(_ action: Action) -> Bool {
        action != .none && action != .disabled
    }
}

// MARK: - Active holds

/// An output held by the engine on behalf of one physical control.
public struct ActiveHold: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// From `keyHold`: released with `keyUp` of the same combo.
        case key(KeyCombo)
        /// From `mouseButtonHold`: released with `mouseUp` of the same button.
        case mouseButton(MouseButton)
        /// From a `.repeatWhileHeld` macro: released with `macroRelease(source:)`.
        case macro
    }

    /// The originating physical control (never the layer).
    public let source: EngineControlSource
    public let kind: Kind

    public init(source: EngineControlSource, kind: Kind) {
        self.source = source
        self.kind = kind
    }

    /// The event that ends this hold.
    public var releaseEvent: EngineEvent {
        switch kind {
        case let .key(combo): .keyUp(combo)
        case let .mouseButton(button): .mouseUp(button)
        case .macro: .macroRelease(source: source)
        }
    }
}

// MARK: - Mapping engine

/// Translates debounced controller state and the active `Profile` into ordered `EngineEvent`s, continuous
/// axis state, and the desired LED report.
///
/// Pipeline per Input Report: profile switch -> `ButtonDebouncer` -> `AxisConditioner` -> layer
/// (`ProfileSwitchPosition` + debounced `ShiftMask`) -> actions -> continuous axes -> `LEDPolicyEvaluator`.
///
/// **Ownership (`docs/architecture.md` Section 5.2).** A press resolves its action once, in the layer active
/// at that press. Holdable results (`keyHold`, `mouseButtonHold`, `.repeatWhileHeld` macros) are owned by the
/// originating physical control; its release emits the exact matching release and never re-resolves the
/// layer. `Shift` changes only change the layer used by later presses, the axes, and the LEDs.
///
/// **Boundary transitions** (physical profile switch move, profile change, `setPaused(true)`,
/// `RecButtonMode` change, `synchronize(with:at:)`, and `reset()`) emit, in order: the release of every
/// active hold (most recent first), `mouseUp` of a held continuous `holdMouseButton`, and `cancelAllMacros`
/// (omitted while already paused). Controls physically down at a boundary stay inert until released: they
/// never fire a press edge they did not cleanly make afterwards. Continuous axes are levels and resume from
/// the current deflection (re-engaging `holdMouseButton` when still deflected).
///
/// **HID Null State.** A report whose profile switch is `0` keeps the last valid position (`.position1` until
/// one is seen) and keeps every hold.
///
/// **Time.** The clock is always injected. Call `advance(to:)` at `nextDeadline` to commit pending `Shift`
/// releases and lift puck suppression without a new report.
///
/// **Connect and reconnect.** Call `synchronize(with:at:)` with the `GetReport` state so controls already
/// held when the device appears are adopted without firing; `process(report:at:)` fires every new edge.
public struct MappingEngine: Sendable {
    /// The active profile, or `nil` (no outputs, LEDs off).
    public private(set) var profile: Profile?
    /// `AppSettings.globalTuning`, used unless the profile has a `tuningOverride`.
    public private(set) var globalTuning: HardwareTuning
    /// What the `REC` button does.
    public private(set) var recButtonMode: RecButtonMode
    /// Whether mapping is paused (no outputs, LEDs off; controller state is still tracked).
    public private(set) var isPaused: Bool
    /// Whether normal output synthesis is suppressed (e.g. during Stage 6 on-the-fly `REC` recording).
    /// Controller state, debouncing, and `activeLayer` continue updating so recording sees debounced edges.
    public private(set) var isOutputSuppressed: Bool = false
    /// The last valid physical profile switch position.
    public private(set) var profileSwitchPosition: ProfileSwitchPosition = .position1
    /// Active holds, oldest first.
    public private(set) var activeHolds: [ActiveHold] = []
    /// The continuous axis state after the latest call.
    public private(set) var continuousAxes: ContinuousAxesSnapshot = .idle
    /// Buttons whose macro is playing (from `MacroRunner.activeButtons`); drives `blinkOnActiveMacro`.
    /// Cleared at every boundary transition, which cancels all macros.
    public var activeMacroButtons: Set<MappableButton> = []
    /// The red `REC` LED mode (`.off` in MVP v1.0; Stage 6 recording drives it).
    public var recLEDMode: LEDMode = .off

    private var debouncer: ButtonDebouncer
    private var conditioner: AxisConditioner
    private var evaluator: LEDPolicyEvaluator
    /// The raw button mask of the latest report.
    private var lastRawMask: UInt16 = 0
    /// Buttons that were down at a boundary and stay inert until fully released.
    private var inertButtons: Set<MappableButton> = []

    public init(
        profile: Profile? = nil,
        globalTuning: HardwareTuning = .default,
        ledSettings: LEDSettings = .default,
        recButtonMode: RecButtonMode = .regularButton,
        isPaused: Bool = false
    ) {
        self.profile = profile
        self.globalTuning = globalTuning
        self.recButtonMode = recButtonMode
        self.isPaused = isPaused
        let tuning = profile?.effectiveTuning(global: globalTuning) ?? globalTuning
        self.debouncer = ButtonDebouncer(tuning: tuning)
        self.conditioner = AxisConditioner(tuning: tuning)
        self.evaluator = LEDPolicyEvaluator(settings: ledSettings)
    }

    // MARK: State

    /// The tuning in effect (`profile.tuningOverride ?? globalTuning`).
    public var tuning: HardwareTuning {
        profile?.effectiveTuning(global: globalTuning) ?? globalTuning
    }

    /// The LED settings in effect.
    public var ledSettings: LEDSettings { evaluator.settings }

    /// The debounced `Shift` mask.
    public var shiftMask: ShiftMask { debouncer.shiftMask }

    /// The active layer.
    public var activeLayer: LayerKey { LayerKey(position: profileSwitchPosition, shiftMask: shiftMask) }

    /// Debounced pressed buttons, in HID Button order (for the visualizer).
    public var pressedButtons: [PhysicalButton] { debouncer.pressedButtons }

    /// Engaged discrete puck directions, in `PuckAxis` order (for the visualizer).
    public var engagedDirections: [PuckDirection] { conditioner.engagedDirections }

    /// The conditioned continuous value of `axis` in `-1.0...1.0` (for the visualizer): deadzone removed,
    /// `curve` applied, and `0` while `Shift`-transition suppression holds a new deflection back. Invert
    /// flags are not applied. Pure read; does not change any state.
    public func conditionedAxisValue(for axis: PuckAxis, curve: ResponseCurve = .linear) -> Double {
        conditioner.continuousValue(of: axis, curve: curve)
    }

    /// The earliest pending debounce or suppression deadline. Schedule `advance(to:)` for it.
    public var nextDeadline: ContinuousClock.Instant? {
        [debouncer.nextDeadline, conditioner.nextDeadline].compactMap { $0 }.min()
    }

    /// The hold owned by `source`, or `nil`.
    public func hold(for source: EngineControlSource) -> ActiveHold? {
        activeHolds.first { $0.source == source }
    }

    /// What `button` would do if pressed now (`.none` without a profile).
    public func resolvedAction(for button: MappableButton) -> Action {
        profile.map { LayerResolver.action(for: button, in: activeLayer, profile: $0) } ?? .none
    }

    /// The axis configuration of the active layer, or `nil` without a profile.
    public var resolvedAxes: AxisConfig? {
        profile.map { LayerResolver.axes(for: activeLayer, profile: $0) }
    }

    /// The desired LED report with the stored `activeMacroButtons` and `recLEDMode`.
    public var leds: LEDStateReport {
        evaluateLEDs(activeMacroButtons: activeMacroButtons, recLEDMode: recLEDMode)
    }

    /// The desired LED report for the active layer with explicit macro and `REC` indicators, so the
    /// runtime can recompute LEDs when `MacroRunner.activeButtons` changes without a new report.
    public func evaluateLEDs(activeMacroButtons: Set<MappableButton>, recLEDMode: LEDMode = .off) -> LEDStateReport {
        evaluator.evaluate(
            profile: profile,
            layer: activeLayer,
            isPaused: isPaused,
            activeMacroButtons: activeMacroButtons,
            recLEDMode: recLEDMode
        )
    }

    // MARK: Input

    /// Processes an Input Report received at `instant`.
    @discardableResult
    public mutating func process(report: InputReport, at instant: ContinuousClock.Instant) -> EngineOutput {
        var actions: [EngineEvent] = []
        if let position = report.physicalProfileSwitchPosition, position != profileSwitchPosition {
            actions += boundaryReleases()
            profileSwitchPosition = position
        }
        let buttons = debouncer.process(report, at: instant)
        lastRawMask = report.buttonMask
        let axes = conditioner.process(report, after: buttons, at: instant)
        let dispatch = !isOutputSuppressed
        let (buttonEvents, committedEdges) = apply(buttons, dispatchPresses: dispatch)
        actions += buttonEvents
        actions += apply(axes, dispatchEngagements: dispatch)
        pruneInertButtons()
        actions += updateContinuousAxes()
        return makeOutput(actions, committedButtonEdges: committedEdges)
    }

    /// Commits pending debounce edges and suppression expiries due by `instant` (no report needed).
    @discardableResult
    public mutating func advance(to instant: ContinuousClock.Instant) -> EngineOutput {
        let buttons = debouncer.advance(to: instant)
        var actions: [EngineEvent] = []
        let observed = conditioner.observe(buttons)
        let advanced = conditioner.advance(to: instant)
        let dispatch = !isOutputSuppressed
        let (buttonEvents, committedEdges) = apply(buttons, dispatchPresses: dispatch)
        actions += buttonEvents
        actions += apply(observed, dispatchEngagements: dispatch)
        actions += apply(advanced, dispatchEngagements: dispatch)
        pruneInertButtons()
        actions += updateContinuousAxes()
        return makeOutput(actions, committedButtonEdges: committedEdges)
    }

    /// Adopts `report` as the current controller state after connecting or reconnecting (boundary).
    ///
    /// Held controls, the `Shift` mask, and the profile switch position are adopted without firing; held
    /// buttons stay inert until released. Continuous axes follow the adopted deflection.
    @discardableResult
    public mutating func synchronize(with report: InputReport, at instant: ContinuousClock.Instant) -> EngineOutput {
        var actions = boundaryReleases()
        debouncer.reset()
        conditioner.reset()
        inertButtons = []
        if let position = report.physicalProfileSwitchPosition {
            profileSwitchPosition = position
        }
        let buttons = debouncer.process(report, at: instant)
        lastRawMask = report.buttonMask
        conditioner.process(report, after: buttons, at: instant)
        markDownButtonsInert()
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    // MARK: Configuration

    /// Activates `profile` (and optionally new global tuning) at `instant`.
    ///
    /// A different profile is a boundary transition. A tuning-only change (same profile) keeps every hold and
    /// applies the new debounce and thresholds; edges it commits are handled normally. No-op when nothing
    /// changed.
    @discardableResult
    public mutating func setProfile(
        _ newProfile: Profile?,
        globalTuning newGlobalTuning: HardwareTuning? = nil,
        at instant: ContinuousClock.Instant
    ) -> EngineOutput {
        let global = newGlobalTuning ?? globalTuning
        let profileChanged = newProfile != profile
        guard profileChanged || global != globalTuning else { return makeOutput([]) }
        var actions: [EngineEvent] = []
        if profileChanged {
            actions += boundaryReleases()
        }
        profile = newProfile
        globalTuning = global
        actions += applyTuning(at: instant, dispatch: !profileChanged)
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    /// Updates `AppSettings.globalTuning` without changing the profile.
    @discardableResult
    public mutating func setGlobalTuning(_ tuning: HardwareTuning, at instant: ContinuousClock.Instant) -> EngineOutput
    {
        setProfile(profile, globalTuning: tuning, at: instant)
    }

    /// Pauses (boundary transition) or resumes mapping. No-op when unchanged.
    ///
    /// Controls held across a resume stay inert until released.
    @discardableResult
    public mutating func setPaused(_ paused: Bool) -> EngineOutput {
        guard paused != isPaused else { return makeOutput([]) }
        var actions: [EngineEvent] = []
        if paused {
            actions += boundaryReleases()
            isPaused = true
        } else {
            isPaused = false
            markDownButtonsInert()
        }
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    /// Suppresses (boundary transition) or restores normal output dispatch without pausing LEDs or tracking.
    ///
    /// Used during Stage 6 on-the-fly `REC` recording so debounced `Shift` and target button presses still
    /// flow through `committedButtonEdges` while all regular button and axis synthesis stays silent.
    /// Controls still down when suppression lifts stay inert until released.
    @discardableResult
    public mutating func setOutputSuppressed(_ suppressed: Bool) -> EngineOutput {
        guard suppressed != isOutputSuppressed else { return makeOutput([]) }
        var actions: [EngineEvent] = []
        if suppressed {
            actions += boundaryReleases()
            isOutputSuppressed = true
        } else {
            isOutputSuppressed = false
            markDownButtonsInert()
        }
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    /// Changes what `REC` does (boundary transition when it changes). `.macroRecorder` reserves `REC` for
    /// Stage 6, so its presses dispatch nothing here.
    @discardableResult
    public mutating func setRecButtonMode(_ mode: RecButtonMode) -> EngineOutput {
        guard mode != recButtonMode else { return makeOutput([]) }
        var actions = boundaryReleases()
        recButtonMode = mode
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    /// Changes the LED policy (no outputs besides the new LED state).
    @discardableResult
    public mutating func setLEDSettings(_ settings: LEDSettings) -> EngineOutput {
        evaluator.settings = settings
        return makeOutput([])
    }

    /// Releases everything (boundary transition) and forgets all controller state, keeping the profile,
    /// settings, pause state, and last profile switch position. Use on disconnect and sleep; follow with
    /// `synchronize(with:at:)` when the device is back.
    @discardableResult
    public mutating func reset() -> EngineOutput {
        var actions = boundaryReleases()
        debouncer.reset()
        conditioner.reset()
        lastRawMask = 0
        inertButtons = []
        actions += updateContinuousAxes()
        return makeOutput(actions)
    }

    // MARK: Internals

    private func makeOutput(_ actions: [EngineEvent], committedButtonEdges: [ButtonEdge] = []) -> EngineOutput {
        EngineOutput(
            actions: actions,
            continuousAxes: continuousAxes,
            layer: activeLayer,
            leds: leds,
            isPaused: isPaused,
            nextDeadline: nextDeadline,
            committedButtonEdges: committedButtonEdges
        )
    }

    /// Releases every hold (most recent first) and a held continuous mouse button, cancels macros, and
    /// makes every button that is down inert.
    private mutating func boundaryReleases() -> [EngineEvent] {
        var events = activeHolds.reversed().map(\.releaseEvent)
        activeHolds.removeAll()
        if let held = continuousAxes.heldMouseButton {
            events.append(.mouseUp(held))
            continuousAxes.heldMouseButton = nil
        }
        if !isPaused {
            events.append(.cancelAllMacros)
        }
        activeMacroButtons.removeAll()
        markDownButtonsInert()
        return events
    }

    /// Every mappable button that is raw-down or debounced-down stays inert until fully released.
    private mutating func markDownButtonsInert() {
        for button in MappableButton.allCases
        where lastRawMask & button.physicalButton.buttonMaskBit != 0 || debouncer.isPressed(button.physicalButton) {
            inertButtons.insert(button)
        }
    }

    /// Drops inert buttons that are now fully released (raw up and no release pending).
    private mutating func pruneInertButtons() {
        inertButtons = inertButtons.filter { button in
            lastRawMask & button.physicalButton.buttonMaskBit != 0 || debouncer.isPressed(button.physicalButton)
        }
    }

    /// Applies new effective tuning to the debouncer and conditioner.
    private mutating func applyTuning(at instant: ContinuousClock.Instant, dispatch: Bool) -> [EngineEvent] {
        let tuning = tuning
        let shouldDispatch = dispatch && !isOutputSuppressed
        var events: [EngineEvent] = []
        if debouncer.tuning != tuning {
            let buttons = debouncer.update(tuning: tuning, at: instant)
            let observed = conditioner.observe(buttons)
            events += apply(buttons, dispatchPresses: shouldDispatch).events
            events += apply(observed, dispatchEngagements: shouldDispatch)
        }
        if conditioner.tuning != tuning {
            events += apply(conditioner.update(tuning: tuning, at: instant), dispatchEngagements: shouldDispatch)
        }
        pruneInertButtons()
        return events
    }

    /// Applies committed button edges in chronological order, tracking the `Shift` mask edge by edge so each
    /// press resolves in the layer active at that instant. Returns the emitted actions and non-inert edges.
    private mutating func apply(
        _ update: ButtonUpdate,
        dispatchPresses: Bool
    ) -> (events: [EngineEvent], committedEdges: [ButtonEdge]) {
        var shift = update.previousShiftMask
        var events: [EngineEvent] = []
        var committedEdges: [ButtonEdge] = []
        for edge in update.edges {
            if let bit = edge.button.shiftMaskBit {
                if edge.kind == .pressed {
                    shift.insert(bit)
                } else {
                    shift.remove(bit)
                }
                committedEdges.append(edge)
                continue
            }
            guard let button = edge.button.mappableButton else { continue }
            let source = EngineControlSource.button(button)
            switch edge.kind {
            case .released:
                inertButtons.remove(button)
                events += release(source)
                committedEdges.append(edge)
            case .pressed:
                guard !inertButtons.contains(button) else { continue }
                committedEdges.append(edge)
                guard dispatchPresses, let profile else { continue }
                if button == .rec, recButtonMode == .macroRecorder { continue }
                let layer = LayerKey(position: profileSwitchPosition, shiftMask: shift)
                events += press(source, action: LayerResolver.action(for: button, in: layer, profile: profile))
            }
        }
        return (events, committedEdges)
    }

    /// Applies discrete puck changes: releases first, then engagements in the active layer.
    private mutating func apply(_ update: AxisUpdate, dispatchEngagements: Bool) -> [EngineEvent] {
        var events: [EngineEvent] = []
        for direction in update.released {
            events += release(.axisDirection(direction))
        }
        guard dispatchEngagements, let profile else { return events }
        for direction in update.engaged {
            let action = LayerResolver.action(for: direction, in: activeLayer, profile: profile)
            events += press(.axisDirection(direction), action: action)
        }
        return events
    }

    private mutating func press(_ source: EngineControlSource, action: Action) -> [EngineEvent] {
        guard !isPaused, !isOutputSuppressed, profile != nil else { return [] }
        // Defensive: a control never owns two holds.
        var events = release(source)
        switch action {
        case .none, .disabled:
            break
        case let .keyHold(combo):
            events.append(.keyDown(combo))
            activeHolds.append(ActiveHold(source: source, kind: .key(combo)))
        case let .keyTap(combo):
            events.append(.keyTap(combo))
        case let .mouseButtonHold(button):
            events.append(.mouseDown(button))
            activeHolds.append(ActiveHold(source: source, kind: .mouseButton(button)))
        case let .mouseClick(button, clickCount):
            events.append(.mouseClick(button: button, clickCount: clickCount))
        case let .scrollStep(deltaX, deltaY):
            events.append(.scrollStep(deltaX: deltaX, deltaY: deltaY))
        case let .macro(macro):
            events.append(.macroTrigger(macro, source: source))
            if macro.playbackMode == .repeatWhileHeld {
                activeHolds.append(ActiveHold(source: source, kind: .macro))
            }
        }
        return events
    }

    private mutating func release(_ source: EngineControlSource) -> [EngineEvent] {
        guard let index = activeHolds.firstIndex(where: { $0.source == source }) else { return [] }
        return [activeHolds.remove(at: index).releaseEvent]
    }

    /// Recomputes continuous outputs for the active layer and emits `holdMouseButton` transitions.
    private mutating func updateContinuousAxes() -> [EngineEvent] {
        var next = ContinuousAxesSnapshot()
        if !isPaused, !isOutputSuppressed, let profile {
            let axes = LayerResolver.axes(for: activeLayer, profile: profile)
            switch axes.xy {
            case let .continuousScroll(speed, invertX, invertY, curve):
                next.xyScroll = ContinuousScrollOutput(
                    velocityX: velocity(of: .x, curve: curve, invert: invertX),
                    velocityY: velocity(of: .y, curve: curve, invert: invertY),
                    speed: speed
                )
            case let .continuousMouse(speed, invertX, invertY, curve, holdMouseButton):
                next.mouse = ContinuousMouseOutput(
                    velocityX: velocity(of: .x, curve: curve, invert: invertX),
                    velocityY: velocity(of: .y, curve: curve, invert: invertY),
                    speed: speed,
                    holdMouseButton: holdMouseButton
                )
            case .disabled, .discreteDirections:
                break
            }
            if case let .continuousScroll(axis, speed, invert, curve) = axes.rz {
                let value = velocity(of: .rz, curve: curve, invert: invert)
                next.rzScroll =
                    switch axis {
                    case .vertical: ContinuousScrollOutput(velocityX: 0, velocityY: value, speed: speed)
                    case .horizontal: ContinuousScrollOutput(velocityX: value, velocityY: 0, speed: speed)
                    }
            }
        }
        let desired = next.mouse.flatMap { $0.isActive ? $0.holdMouseButton : nil }
        var events: [EngineEvent] = []
        if let held = continuousAxes.heldMouseButton, held != desired {
            events.append(.mouseUp(held))
        }
        if let desired, desired != continuousAxes.heldMouseButton {
            events.append(.mouseDown(desired))
        }
        next.heldMouseButton = desired
        continuousAxes = next
        return events
    }

    private func velocity(of axis: PuckAxis, curve: ResponseCurve, invert: Bool) -> Double {
        let value = conditioner.continuousValue(of: axis, curve: curve)
        guard value != 0 else { return 0 }
        return invert ? -value : value
    }
}
