// Per-axis puck conditioning: discrete hysteresis, continuous deadzone + curve, Shift-transition suppression.
// Source of truth: ADR-0003 and `docs/profile-schema.md` (Sections 2.6 and 3.1).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

/// One of the three independent puck axes.
public enum PuckAxis: String, CaseIterable, Hashable, Sendable {
    /// Slide left (`< 0`) / right (`> 0`).
    case x
    /// Slide forward (`< 0`) / back (`> 0`).
    case y
    /// Twist counter-clockwise (`< 0`) / clockwise (`> 0`).
    case rz
}

/// The discrete state of one axis.
public enum AxisDirection: Int, Hashable, Sendable {
    case negative = -1
    case neutral = 0
    case positive = 1
}

/// A named discrete puck direction, matching the `discreteDirections` binding fields.
///
/// Sign convention verified in Stage 2: left = `X < 0`, right = `X > 0`, forward = `Y < 0`, back = `Y > 0`,
/// counter-clockwise = `Rz < 0`, clockwise = `Rz > 0`.
public enum PuckDirection: String, CaseIterable, Hashable, Sendable {
    case left
    case right
    case forward
    case back
    case counterClockwise
    case clockwise

    public var axis: PuckAxis {
        switch self {
        case .left, .right: .x
        case .forward, .back: .y
        case .counterClockwise, .clockwise: .rz
        }
    }

    /// `.negative` or `.positive` (never `.neutral`).
    public var direction: AxisDirection {
        switch self {
        case .left, .forward, .counterClockwise: .negative
        case .right, .back, .clockwise: .positive
        }
    }

    /// The named direction for `direction` on `axis`, or `nil` for `.neutral`.
    public init?(axis: PuckAxis, direction: AxisDirection) {
        switch (axis, direction) {
        case (_, .neutral): return nil
        case (.x, .negative): self = .left
        case (.x, .positive): self = .right
        case (.y, .negative): self = .forward
        case (.y, .positive): self = .back
        case (.rz, .negative): self = .counterClockwise
        case (.rz, .positive): self = .clockwise
        }
    }
}

/// The discrete result of one `AxisConditioner` call.
///
/// At most one release and one engage per axis. Apply `released` before `engaged`
/// (a direct crossover such as `-400 -> +400` releases `left` and engages `right`).
public struct AxisUpdate: Equatable, Sendable {
    /// Directions that stopped being engaged, in `PuckAxis` order.
    public var released: [PuckDirection]
    /// Directions that became engaged, in `PuckAxis` order.
    public var engaged: [PuckDirection]
    /// `true` when a suppression window ended during this call; continuous outputs may have changed
    /// without a new report, so re-read `continuousValue(of:curve:)`.
    public var suppressionLifted: Bool

    public init(released: [PuckDirection] = [], engaged: [PuckDirection] = [], suppressionLifted: Bool = false) {
        self.released = released
        self.engaged = engaged
        self.suppressionLifted = suppressionLifted
    }

    /// `true` when no direction changed and no suppression window ended.
    public var isEmpty: Bool { released.isEmpty && engaged.isEmpty && !suppressionLifted }
}

/// Conditions the raw `X`, `Y`, and `Rz` puck axes independently (ADR-0003).
///
/// - Discrete mode: hysteresis per axis. A direction engages at `|v| >= engage` and stays engaged while
///   `|v| > release` with the same sign (defaults `X`/`Y` 260/180, `Rz` 300/200).
/// - Continuous mode: `continuousValue(of:curve:)` is `0.0` inside the deadzone and rescales smoothly to
///   `-1.0...1.0` (negative side over `512 - deadzone`, positive side over `511 - deadzone`), then applies the curve.
/// - Shift-transition suppression (`shiftTransitionPuckSuppressionMs`, `0` = off): after
///   `beginShiftTransition(at:)`, deflections already held keep working (and may release), but nothing new
///   engages, including the opposite side of a crossover. When the window expires (`advance(to:)` at
///   `nextDeadline`), the latest raw sample is re-evaluated: a sustained deflection engages, a nudge that
///   already returned is absorbed.
///
/// The clock is always injected; this type never reads `ContinuousClock.now`. Instants that go backwards
/// are clamped to the latest instant seen.
public struct AxisConditioner: Sendable {
    private struct AxisState: Sendable {
        var raw = 0
        var direction = AxisDirection.neutral
        /// During a suppression window: the continuous side still allowed to output (`.neutral` = none).
        var continuousHold = AxisDirection.neutral
    }

    private struct Thresholds {
        let engage: Int
        let release: Int
        let deadzone: Int
    }

    /// The raw axis range reported by the device.
    public static let rawRange: ClosedRange<Int> = -512...511

    /// The active tuning.
    public private(set) var tuning: HardwareTuning
    private var axes: [AxisState]
    private var windowStart: ContinuousClock.Instant?
    private var windowDeadline: ContinuousClock.Instant?
    private var latestInstant: ContinuousClock.Instant?

    public init(tuning: HardwareTuning = .default) {
        self.tuning = tuning
        self.axes = Array(repeating: AxisState(), count: PuckAxis.allCases.count)
    }

    // MARK: State

    /// The discrete state of `axis`.
    public func direction(of axis: PuckAxis) -> AxisDirection {
        axes[Self.index(of: axis)].direction
    }

    /// `true` when `direction` is engaged.
    public func isEngaged(_ direction: PuckDirection) -> Bool {
        self.direction(of: direction.axis) == direction.direction
    }

    /// Engaged directions, in `PuckAxis` order.
    public var engagedDirections: [PuckDirection] {
        PuckAxis.allCases.compactMap { PuckDirection(axis: $0, direction: direction(of: $0)) }
    }

    /// The latest raw value of `axis`, clamped to `-512...511`.
    public func rawValue(of axis: PuckAxis) -> Int {
        axes[Self.index(of: axis)].raw
    }

    /// `true` while a Shift-transition suppression window is open.
    public var isSuppressing: Bool { windowDeadline != nil }

    /// When the open suppression window expires, or `nil`. Schedule `advance(to:)` for it.
    public var nextDeadline: ContinuousClock.Instant? { windowDeadline }

    /// The conditioned continuous value of `axis` in `-1.0...1.0`, honoring the deadzone and suppression.
    public func continuousValue(of axis: PuckAxis, curve: ResponseCurve) -> Double {
        let state = axes[Self.index(of: axis)]
        let deadzone = thresholds(for: axis).deadzone
        if isSuppressing, Self.continuousSide(raw: state.raw, deadzone: deadzone) != state.continuousHold {
            return 0
        }
        return Self.continuousValue(raw: state.raw, deadzone: deadzone, curve: curve)
    }

    /// Pure continuous mapping: `0.0` for `|raw| <= deadzone`, else
    /// `sign * curve((|raw| - deadzone) / (limit - deadzone))` with `limit` = `512` (negative) or `511` (positive).
    public static func continuousValue(raw: Int, deadzone: Int, curve: ResponseCurve) -> Double {
        let value = min(max(raw, rawRange.lowerBound), rawRange.upperBound)
        let magnitude = abs(value)
        guard magnitude > deadzone else { return 0 }
        let limit = value < 0 ? -rawRange.lowerBound : rawRange.upperBound
        guard limit > deadzone else { return value < 0 ? -1 : 1 }
        let normalized = min(Double(magnitude - deadzone) / Double(limit - deadzone), 1)
        let shaped =
            switch curve {
            case .linear: normalized
            case .quadratic: normalized * normalized
            case .cubic: normalized * normalized * normalized
            }
        return value < 0 ? -shaped : shaped
    }

    // MARK: Input

    /// Feeds raw axis values sampled at `instant`. An expired suppression window is closed first.
    @discardableResult
    public mutating func process(x: Int, y: Int, rz: Int, at instant: ContinuousClock.Instant) -> AxisUpdate {
        let now = clamp(instant)
        let before = directions()
        let lifted = expireWindow(ifDueAt: now)
        for (axis, raw) in zip(PuckAxis.allCases, [x, y, rz]) {
            setRaw(raw, for: axis)
        }
        return makeUpdate(before: before, suppressionLifted: lifted)
    }

    /// Feeds the axes of a parsed Input Report received at `instant`.
    @discardableResult
    public mutating func process(_ report: InputReport, at instant: ContinuousClock.Instant) -> AxisUpdate {
        process(x: Int(report.x), y: Int(report.y), rz: Int(report.rz), at: instant)
    }

    /// Feeds a report after the debounced buttons of the same report: starts suppression first when
    /// `buttons` committed a `Shift` edge, so a thumb nudge in the same frame is suppressed.
    @discardableResult
    public mutating func process(
        _ report: InputReport,
        after buttons: ButtonUpdate,
        at instant: ContinuousClock.Instant
    ) -> AxisUpdate {
        let before = directions()
        let observed = observe(buttons)
        let processed = process(report, at: instant)
        return makeUpdate(before: before, suppressionLifted: observed.suppressionLifted || processed.suppressionLifted)
    }

    /// Starts suppression when `buttons` committed a `Shift` edge (no-op otherwise or when disabled).
    @discardableResult
    public mutating func observe(_ buttons: ButtonUpdate) -> AxisUpdate {
        guard let instant = buttons.lastShiftEdgeInstant else { return AxisUpdate() }
        return beginShiftTransition(at: instant)
    }

    /// Opens (or restarts) the suppression window at `instant` after a debounced `Shift` change.
    ///
    /// No-op when `shiftTransitionPuckSuppressionMs` is `0`. An expired window is closed first.
    /// Restarting an open window never re-allows a deflection that the current window already suppresses.
    @discardableResult
    public mutating func beginShiftTransition(at instant: ContinuousClock.Instant) -> AxisUpdate {
        let now = clamp(instant)
        let before = directions()
        let lifted = expireWindow(ifDueAt: now)
        let duration = tuning.shiftTransitionPuckSuppressionMs
        if duration > 0 {
            if !isSuppressing {
                for axis in PuckAxis.allCases {
                    let index = Self.index(of: axis)
                    axes[index].continuousHold = Self.continuousSide(
                        raw: axes[index].raw,
                        deadzone: thresholds(for: axis).deadzone
                    )
                }
            }
            windowStart = now
            windowDeadline = now + .milliseconds(duration)
        }
        return makeUpdate(before: before, suppressionLifted: lifted)
    }

    /// Closes the suppression window if it expired by `instant` and re-evaluates the latest raw sample.
    @discardableResult
    public mutating func advance(to instant: ContinuousClock.Instant) -> AxisUpdate {
        let now = clamp(instant)
        let before = directions()
        let lifted = expireWindow(ifDueAt: now)
        return makeUpdate(before: before, suppressionLifted: lifted)
    }

    /// Applies new tuning at `instant` and re-evaluates every axis against its latest raw sample.
    ///
    /// An open window is rescheduled to `windowStart + newDuration`; it closes now when that is not in the
    /// future or when suppression is turned off.
    @discardableResult
    public mutating func update(tuning newTuning: HardwareTuning, at instant: ContinuousClock.Instant) -> AxisUpdate {
        let now = clamp(instant)
        let before = directions()
        var lifted = expireWindow(ifDueAt: now)
        tuning = newTuning
        if let start = windowStart {
            let deadline = start + .milliseconds(newTuning.shiftTransitionPuckSuppressionMs)
            if newTuning.shiftTransitionPuckSuppressionMs <= 0 || deadline <= now {
                closeWindow()
                lifted = true
            } else {
                windowDeadline = deadline
            }
        }
        for axis in PuckAxis.allCases {
            let index = Self.index(of: axis)
            if isSuppressing,
                Self.continuousSide(raw: axes[index].raw, deadzone: thresholds(for: axis).deadzone)
                    != axes[index].continuousHold
            {
                axes[index].continuousHold = .neutral
            }
            reevaluate(axis)
        }
        return makeUpdate(before: before, suppressionLifted: lifted)
    }

    /// Returns every axis to neutral with raw `0` and closes any window; keeps the tuning.
    ///
    /// No releases are reported; the caller is responsible for releasing any outputs it still holds.
    public mutating func reset() {
        axes = Array(repeating: AxisState(), count: PuckAxis.allCases.count)
        closeWindow()
        latestInstant = nil
    }

    // MARK: Internals

    private static func index(of axis: PuckAxis) -> Int {
        switch axis {
        case .x: 0
        case .y: 1
        case .rz: 2
        }
    }

    private func thresholds(for axis: PuckAxis) -> Thresholds {
        switch axis {
        case .x, .y:
            Thresholds(
                engage: tuning.xyDiscreteEngage,
                release: tuning.xyDiscreteRelease,
                deadzone: tuning.xyContinuousDeadzone
            )
        case .rz:
            Thresholds(
                engage: tuning.rzDiscreteEngage,
                release: tuning.rzDiscreteRelease,
                deadzone: tuning.rzContinuousDeadzone
            )
        }
    }

    /// The side of `raw` outside the deadzone, or `.neutral` inside it.
    private static func continuousSide(raw: Int, deadzone: Int) -> AxisDirection {
        if raw > deadzone { return .positive }
        if raw < -deadzone { return .negative }
        return .neutral
    }

    /// Discrete hysteresis step. Held directions stay while `|v| > release` on their side; new engagements
    /// (from neutral or across a crossover) need `|v| >= engage` and `allowEngage`.
    private static func nextDirection(
        from current: AxisDirection,
        value: Int,
        engage: Int,
        release: Int,
        allowEngage: Bool
    ) -> AxisDirection {
        switch current {
        case .negative where value < -release: return .negative
        case .positive where value > release: return .positive
        default: break
        }
        guard allowEngage else { return .neutral }
        if value <= -engage { return .negative }
        if value >= engage { return .positive }
        return .neutral
    }

    private mutating func clamp(_ instant: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let now = latestInstant.map { max($0, instant) } ?? instant
        latestInstant = now
        return now
    }

    private func directions() -> [AxisDirection] {
        axes.map(\.direction)
    }

    private func makeUpdate(before: [AxisDirection], suppressionLifted: Bool) -> AxisUpdate {
        var update = AxisUpdate(suppressionLifted: suppressionLifted)
        for (axis, (old, new)) in zip(PuckAxis.allCases, zip(before, directions())) where old != new {
            if let released = PuckDirection(axis: axis, direction: old) {
                update.released.append(released)
            }
            if let engaged = PuckDirection(axis: axis, direction: new) {
                update.engaged.append(engaged)
            }
        }
        return update
    }

    private mutating func setRaw(_ raw: Int, for axis: PuckAxis) {
        let index = Self.index(of: axis)
        let value = min(max(raw, Self.rawRange.lowerBound), Self.rawRange.upperBound)
        axes[index].raw = value
        if isSuppressing,
            Self.continuousSide(raw: value, deadzone: thresholds(for: axis).deadzone) != axes[index].continuousHold
        {
            // The held continuous deflection returned or flipped sides: it stays suppressed until expiry.
            axes[index].continuousHold = .neutral
        }
        reevaluate(axis)
    }

    private mutating func reevaluate(_ axis: PuckAxis) {
        let index = Self.index(of: axis)
        let limits = thresholds(for: axis)
        axes[index].direction = Self.nextDirection(
            from: axes[index].direction,
            value: axes[index].raw,
            engage: limits.engage,
            release: limits.release,
            allowEngage: !isSuppressing
        )
    }

    /// Closes the window if due at `now` and re-evaluates every axis; returns `true` when it closed.
    private mutating func expireWindow(ifDueAt now: ContinuousClock.Instant) -> Bool {
        guard let deadline = windowDeadline, deadline <= now else { return false }
        closeWindow()
        for axis in PuckAxis.allCases {
            reevaluate(axis)
        }
        return true
    }

    private mutating func closeWindow() {
        windowStart = nil
        windowDeadline = nil
        for index in axes.indices {
            axes[index].continuousHold = .neutral
        }
    }
}
