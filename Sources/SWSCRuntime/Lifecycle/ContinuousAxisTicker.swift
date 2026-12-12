// Demand-only continuous mouse and scroll output (Stage 4.5).
// Source of truth: `docs/architecture.md` (Sections 3 and 4, "Demand-Only Continuous Axis Ticker").
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, or SwiftUI.

import Foundation
import SWSCKit

/// Turns `ContinuousAxesSnapshot` velocities into relative cursor moves and pixel scrolls at ~60 Hz.
///
/// - **Demand only.** A tick is scheduled only while the computed output rate is non-zero (so `speed == 0`, a
///   zero base rate, or opposite `xyScroll` and `rzScroll` velocities that cancel out stay idle too). When the
///   rate returns to zero, or on `stop()`, the pending tick is cancelled immediately, so an idle controller
///   costs no CPU.
/// - **Rates.** At full deflection (`|velocity| == 1`) and `speed == 1`, the cursor moves
///   `baseMousePointsPerSecond` points per second and the view scrolls `baseScrollPixelsPerSecond` pixels
///   per second. Each tick uses the real elapsed time since the previous tick (capped at
///   `maximumTickElapsed`, so a stalled main thread never produces a jump).
/// - **Sub-unit remainders.** Only whole points and pixels are posted. The fractional rest is kept per
///   axis and added to the next tick, so light deflections still move smoothly. An axis's remainder is
///   cleared when its rate returns to `0` or reverses sign, and every remainder is cleared on `stop()`.
/// - **Directions.** Mouse: `velocityX > 0` moves right, `velocityY > 0` (puck back toward the user) moves
///   down. Scroll (`ScrollUnit.pixel`): `velocityY < 0` (puck forward) scrolls up (`deltaY > 0`),
///   `velocityX > 0` scrolls right. `xyScroll` and `rzScroll` are summed when both are active.
/// - **Accessibility.** When a move or scroll returns `.accessibilityNotTrusted`, `onAccessibilityNotTrusted`
///   is called (the coordinator then runs its safety cleanup, which usually stops the ticker). When the
///   callback calls `update(_:)` or `stop()`, the rest of that tick is dropped, so it never posts with the
///   velocities from before the callback.
///
/// Mouse button holds are not the ticker's job: `MappingEngine` emits `mouseDown`/`mouseUp` for a
/// continuous `holdMouseButton`, and `EventSynthesizing.moveMouse` posts drag events while it is held.
@MainActor
public final class ContinuousAxisTicker {
    /// Timing and rate parameters.
    public struct Configuration: Equatable, Sendable {
        /// The time between ticks (~60 Hz by default); clamped to at least `minimumTickInterval`.
        public var tickInterval: Duration
        /// Cursor speed at full deflection and `speed == 1`, in points per second.
        public var baseMousePointsPerSecond: Double
        /// Scroll speed at full deflection and `speed == 1`, in pixels per second.
        public var baseScrollPixelsPerSecond: Double

        public init(
            tickInterval: Duration = ContinuousAxisTicker.defaultTickInterval,
            baseMousePointsPerSecond: Double = 900,
            baseScrollPixelsPerSecond: Double = 900
        ) {
            self.tickInterval = max(tickInterval, ContinuousAxisTicker.minimumTickInterval)
            self.baseMousePointsPerSecond = baseMousePointsPerSecond.isFinite ? max(baseMousePointsPerSecond, 0) : 0
            self.baseScrollPixelsPerSecond = baseScrollPixelsPerSecond.isFinite ? max(baseScrollPixelsPerSecond, 0) : 0
        }

        /// ~60 Hz, 900 points per second, 900 pixels per second.
        public static let `default` = Configuration()
    }

    /// One tick every 1/60 s.
    public nonisolated static let defaultTickInterval: Duration = .nanoseconds(16_666_667)
    /// The shortest accepted tick interval.
    public nonisolated static let minimumTickInterval: Duration = .milliseconds(1)

    /// The active configuration.
    public let configuration: Configuration
    /// The longest elapsed time one tick accounts for (`max(100 ms, 2 * tickInterval)`).
    public let maximumTickElapsed: Duration
    /// The velocities currently applied (`.idle` after `stop()`).
    public private(set) var axes: ContinuousAxesSnapshot = .idle
    /// Called when a move or scroll returned `.accessibilityNotTrusted`.
    public var onAccessibilityNotTrusted: (@MainActor () -> Void)?

    private let synthesizer: any EventSynthesizing
    private let scheduler: any MacroScheduling
    private let now: @MainActor () -> ContinuousClock.Instant

    private var pendingTick: (any MacroScheduledWork)?
    /// Bumped whenever the pending tick is cancelled, so a tick that already started never reschedules.
    private var generation = 0
    /// Bumped by every `update(_:)`, so a tick whose callback applied new velocities stops using its old rates.
    private var revision = 0
    private var lastTick: ContinuousClock.Instant?
    private var remainder = Remainder()

    /// Sub-unit rests, in output units (points or pixels).
    private struct Remainder: Equatable {
        var mouseX = 0.0
        var mouseY = 0.0
        var scrollX = 0.0
        var scrollY = 0.0
    }

    /// Output rates in output units per second, already mapped to `EventSynthesizing` directions.
    private struct Rates: Equatable {
        var mouseX = 0.0
        var mouseY = 0.0
        var scrollX = 0.0
        var scrollY = 0.0

        /// `true` when any output would ever be posted.
        var isMoving: Bool { mouseX != 0 || mouseY != 0 || scrollX != 0 || scrollY != 0 }
    }

    /// - Parameters:
    ///   - synthesizer: The output for moves and scrolls.
    ///   - scheduler: Schedules each tick (share the coordinator's scheduler so tests use one virtual clock).
    ///   - configuration: Tick interval and base rates.
    ///   - now: The clock used to measure the time between ticks.
    public init(
        synthesizer: any EventSynthesizing,
        scheduler: any MacroScheduling = TaskMacroScheduler(),
        configuration: Configuration = .default,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.synthesizer = synthesizer
        self.scheduler = scheduler
        self.configuration = configuration
        self.maximumTickElapsed = max(.milliseconds(100), configuration.tickInterval * 2)
        self.now = now
    }

    /// `true` while a tick is scheduled.
    public var isRunning: Bool { pendingTick != nil }

    /// Applies new velocities: starts ticking when the output rate becomes non-zero, stops immediately when
    /// it returns to zero, and clears the remainder of every axis whose rate returned to `0` or reversed sign.
    public func update(_ newAxes: ContinuousAxesSnapshot) {
        let oldRates = rates(for: axes)
        let newRates = rates(for: newAxes)
        axes = newAxes
        revision &+= 1
        clearRemainders(from: oldRates, to: newRates)
        guard newRates.isMoving else {
            cancelPendingTick()
            remainder = Remainder()
            lastTick = nil
            return
        }
        guard pendingTick == nil else { return }
        lastTick = now()
        scheduleTick()
    }

    /// Cancels the pending tick and forgets the velocities and every remainder. Idempotent.
    public func stop() {
        cancelPendingTick()
        axes = .idle
        remainder = Remainder()
        lastTick = nil
    }

    // MARK: Ticking

    private func scheduleTick() {
        let generation = generation
        pendingTick = scheduler.schedule(after: configuration.tickInterval) { [weak self] in
            guard let self, self.generation == generation else { return }
            self.pendingTick = nil
            self.tick()
        }
    }

    private func cancelPendingTick() {
        generation &+= 1
        pendingTick?.cancel()
        pendingTick = nil
    }

    private func tick() {
        let rates = rates(for: axes)
        guard rates.isMoving else { return }
        let instant = now()
        let elapsed = min(max(instant - (lastTick ?? instant), .zero), maximumTickElapsed)
        lastTick = instant
        let seconds = Self.seconds(elapsed)
        let generation = generation
        let revision = revision

        let moveX = Self.take(rates.mouseX * seconds, into: &remainder.mouseX)
        let moveY = Self.take(rates.mouseY * seconds, into: &remainder.mouseY)
        if moveX != 0 || moveY != 0 {
            if synthesizer.moveMouse(deltaX: Double(moveX), deltaY: Double(moveY)) == .accessibilityNotTrusted {
                onAccessibilityNotTrusted?()
            }
        }
        // The callback may have stopped the ticker or applied new velocities (which scheduled their own tick).
        guard self.generation == generation, self.revision == revision else { return }

        let scrollX = Self.take(rates.scrollX * seconds, into: &remainder.scrollX)
        let scrollY = Self.take(rates.scrollY * seconds, into: &remainder.scrollY)
        if scrollX != 0 || scrollY != 0 {
            if synthesizer.scroll(deltaX: scrollX, deltaY: scrollY, unit: .pixel) == .accessibilityNotTrusted {
                onAccessibilityNotTrusted?()
            }
        }
        guard self.generation == generation, self.revision == revision, pendingTick == nil else { return }
        scheduleTick()
    }

    // MARK: Math

    private func rates(for axes: ContinuousAxesSnapshot) -> Rates {
        var rates = Rates()
        if let mouse = axes.mouse {
            let scale = mouse.speed * configuration.baseMousePointsPerSecond
            rates.mouseX = Self.finite(mouse.velocityX * scale)
            rates.mouseY = Self.finite(mouse.velocityY * scale)
        }
        var scrollX = 0.0
        var scrollY = 0.0
        for source in [axes.xyScroll, axes.rzScroll].compactMap({ $0 }) {
            let scale = source.speed * configuration.baseScrollPixelsPerSecond
            scrollX += source.velocityX * scale
            // Puck forward (`velocityY < 0`) scrolls up (`deltaY > 0`).
            scrollY -= source.velocityY * scale
        }
        rates.scrollX = Self.finite(scrollX)
        rates.scrollY = Self.finite(scrollY)
        return rates
    }

    private func clearRemainders(from old: Rates, to new: Rates) {
        if Self.mustClear(old.mouseX, new.mouseX) { remainder.mouseX = 0 }
        if Self.mustClear(old.mouseY, new.mouseY) { remainder.mouseY = 0 }
        if Self.mustClear(old.scrollX, new.scrollX) { remainder.scrollX = 0 }
        if Self.mustClear(old.scrollY, new.scrollY) { remainder.scrollY = 0 }
    }

    /// `true` when the rate returned to `0` or reversed sign.
    private static func mustClear(_ old: Double, _ new: Double) -> Bool {
        new == 0 || (old < 0) != (new < 0)
    }

    /// Adds `amount` to `rest`, returns the whole units, and keeps the fraction in `rest`.
    private static func take(_ amount: Double, into rest: inout Double) -> Int {
        let total = rest + amount
        // A tiny tolerance keeps values such as `0.9999999999` from losing a unit to rounding error.
        let tolerance = 1e-9
        let whole = (total + (total < 0 ? -tolerance : tolerance)).rounded(.towardZero)
        guard whole.isFinite, abs(whole) < Double(Int32.max) else {
            rest = 0
            return 0
        }
        rest = total - whole
        if abs(rest) < tolerance { rest = 0 }
        return Int(whole)
    }

    private static func finite(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
