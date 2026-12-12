// Asymmetric, clock-injected per-button debouncer (Stage 3.2).
// Source of truth: ADR-0003 and `docs/profile-schema.md` (Section 3.1).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

/// A committed (debounced) edge of one physical button.
public struct ButtonEdge: Equatable, Sendable, CustomStringConvertible {
    public enum Kind: String, Equatable, Sendable {
        case pressed
        case released
    }

    public let button: PhysicalButton
    public let kind: Kind
    /// When the edge was committed: the sample instant for immediate edges, the debounce deadline for delayed ones.
    public let instant: ContinuousClock.Instant

    public init(button: PhysicalButton, kind: Kind, instant: ContinuousClock.Instant) {
        self.button = button
        self.kind = kind
        self.instant = instant
    }

    public var description: String { "\(button.rawValue) \(kind.rawValue)" }
}

/// The debounced result of one `ButtonDebouncer` call, shaped for the mapping engine.
///
/// `edges` is chronological (ties broken by HID Button order), so a button can legitimately appear twice,
/// e.g. a delayed press that commits and is then released by the same call. Apply `edges` in order.
public struct ButtonUpdate: Equatable, Sendable {
    /// Committed edges, oldest first.
    public let edges: [ButtonEdge]
    /// Debounced button mask before this call (bit `n - 1` = HID Button `n`).
    public let previousMask: UInt16
    /// Debounced button mask after this call.
    public let debouncedMask: UInt16
    /// Debounced `Shift` mask before this call.
    public let previousShiftMask: ShiftMask
    /// Debounced `Shift` mask after this call.
    public let shiftMask: ShiftMask

    public init(
        edges: [ButtonEdge],
        previousMask: UInt16,
        debouncedMask: UInt16,
        previousShiftMask: ShiftMask,
        shiftMask: ShiftMask
    ) {
        self.edges = edges
        self.previousMask = previousMask
        self.debouncedMask = debouncedMask
        self.previousShiftMask = previousShiftMask
        self.shiftMask = shiftMask
    }

    /// `true` when nothing was committed.
    public var isEmpty: Bool { edges.isEmpty }

    /// Buttons with a committed press edge, in edge order.
    public var pressed: [PhysicalButton] { edges.filter { $0.kind == .pressed }.map(\.button) }

    /// Buttons with a committed release edge, in edge order.
    public var released: [PhysicalButton] { edges.filter { $0.kind == .released }.map(\.button) }

    /// `true` when the debounced `Shift` mask differs before and after this call.
    public var shiftMaskChanged: Bool { previousShiftMask != shiftMask }

    /// The instant of the last committed `Shift` edge, or `nil` when no `Shift` button changed.
    ///
    /// Non-`nil` even when a `Shift` press and release both committed in one call (net mask unchanged),
    /// so `AxisConditioner.beginShiftTransition(at:)` still sees the transition.
    public var lastShiftEdgeInstant: ContinuousClock.Instant? {
        edges.last { $0.button.isShift }?.instant
    }
}

/// Asymmetric per-button debouncer for the report-on-change Strategic Commander (ADR-0003).
///
/// - Leading edge (press): committed after `pressMs` of continuous raw press; `0` commits instantly.
///   A raw release before the deadline rejects the press bounce.
/// - Trailing edge (release): committed after `releaseMs` of continuous raw release; `0` commits instantly.
///   A raw re-press before the deadline absorbs the release bounce.
///
/// The device sends no reports at rest, so pending edges are committed by `advance(to:)` at `nextDeadline`.
/// The clock is always injected; this type never reads `ContinuousClock.now`. Instants that go backwards
/// are clamped to the latest instant seen.
public struct ButtonDebouncer: Sendable {
    private struct Slot: Sendable {
        var stable = false
        var raw = false
        /// Instant of the raw change that is waiting to be committed.
        var pendingSince: ContinuousClock.Instant?
        var deadline: ContinuousClock.Instant?
    }

    private static let buttons = PhysicalButton.allCases

    /// The tuning whose per-button `DebounceConfig` is applied.
    public private(set) var tuning: HardwareTuning
    private var configs: [DebounceConfig]
    private var slots: [Slot]
    private var latestInstant: ContinuousClock.Instant?

    public init(tuning: HardwareTuning = .default) {
        self.tuning = tuning
        self.configs = Self.buttons.map(tuning.debounce(for:))
        self.slots = Array(repeating: Slot(), count: Self.buttons.count)
    }

    // MARK: State

    /// The debounced mask (bit `n - 1` = HID Button `n`).
    public var debouncedMask: UInt16 {
        var mask: UInt16 = 0
        for (index, button) in Self.buttons.enumerated() where slots[index].stable {
            mask |= button.buttonMaskBit
        }
        return mask
    }

    /// The debounced `Shift` mask (drives layer selection).
    public var shiftMask: ShiftMask {
        var mask: ShiftMask = []
        for (index, button) in Self.buttons.enumerated() where slots[index].stable {
            if let bit = button.shiftMaskBit {
                mask.insert(bit)
            }
        }
        return mask
    }

    /// Debounced pressed buttons, in HID Button order.
    public var pressedButtons: [PhysicalButton] {
        Self.buttons.enumerated().filter { slots[$0.offset].stable }.map(\.element)
    }

    /// `true` when `button` is pressed after debouncing.
    public func isPressed(_ button: PhysicalButton) -> Bool {
        slots[Self.index(of: button)].stable
    }

    /// The earliest pending commit, or `nil` when nothing is pending. Schedule `advance(to:)` for it.
    public var nextDeadline: ContinuousClock.Instant? {
        slots.compactMap(\.deadline).min()
    }

    /// The effective debounce applied to `button`.
    public func debounce(for button: PhysicalButton) -> DebounceConfig {
        configs[Self.index(of: button)]
    }

    // MARK: Input

    /// Feeds a raw button mask sampled at `instant`. Pending edges due by `instant` commit first.
    @discardableResult
    public mutating func process(mask: UInt16, at instant: ContinuousClock.Instant) -> ButtonUpdate {
        let now = clamp(instant)
        let before = snapshot()
        var edges = commitDue(upTo: now)
        for (index, button) in Self.buttons.enumerated() {
            let raw = mask & button.buttonMaskBit != 0
            if let edge = apply(raw: raw, toSlotAt: index, at: now) {
                edges.append(edge)
            }
        }
        return makeUpdate(edges: edges, before: before)
    }

    /// Feeds the button state of a parsed Input Report received at `instant`.
    @discardableResult
    public mutating func process(_ report: InputReport, at instant: ContinuousClock.Instant) -> ButtonUpdate {
        process(mask: report.buttonMask, at: instant)
    }

    /// Commits every pending edge whose deadline is at or before `instant`.
    @discardableResult
    public mutating func advance(to instant: ContinuousClock.Instant) -> ButtonUpdate {
        let now = clamp(instant)
        let before = snapshot()
        let edges = commitDue(upTo: now)
        return makeUpdate(edges: edges, before: before)
    }

    /// Applies new tuning at `instant` without leaving stale deadlines.
    ///
    /// Edges already due under the old tuning commit first. Each remaining pending edge is rescheduled to
    /// `pendingSince + newDelay`; if that is not in the future it commits at `instant`.
    @discardableResult
    public mutating func update(tuning newTuning: HardwareTuning, at instant: ContinuousClock.Instant) -> ButtonUpdate {
        let now = clamp(instant)
        let before = snapshot()
        var edges = commitDue(upTo: now)
        tuning = newTuning
        configs = Self.buttons.map(newTuning.debounce(for:))
        for index in slots.indices {
            guard let since = slots[index].pendingSince else { continue }
            let deadline = since + .milliseconds(delay(forSlotAt: index))
            if deadline <= now {
                edges.append(commit(slotAt: index, at: now))
            } else {
                slots[index].deadline = deadline
            }
        }
        return makeUpdate(edges: edges, before: before)
    }

    /// Forgets all raw, debounced, and pending state (everything released, no deadlines) and keeps the tuning.
    ///
    /// No edges are reported; the caller is responsible for releasing any outputs it still holds.
    public mutating func reset() {
        slots = Array(repeating: Slot(), count: Self.buttons.count)
        latestInstant = nil
    }

    // MARK: Internals

    private static func index(of button: PhysicalButton) -> Int {
        // `PhysicalButton` case order is HID Button order 1...12.
        button.hidButtonNumber - 1
    }

    private mutating func clamp(_ instant: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let now = latestInstant.map { max($0, instant) } ?? instant
        latestInstant = now
        return now
    }

    private func snapshot() -> (mask: UInt16, shift: ShiftMask) {
        (debouncedMask, shiftMask)
    }

    private func makeUpdate(edges: [ButtonEdge], before: (mask: UInt16, shift: ShiftMask)) -> ButtonUpdate {
        ButtonUpdate(
            edges: edges,
            previousMask: before.mask,
            debouncedMask: debouncedMask,
            previousShiftMask: before.shift,
            shiftMask: shiftMask
        )
    }

    /// The delay for the edge pending in slot `index` (press or release, from its raw state).
    private func delay(forSlotAt index: Int) -> Int {
        slots[index].raw ? configs[index].pressMs : configs[index].releaseMs
    }

    private mutating func commitDue(upTo now: ContinuousClock.Instant) -> [ButtonEdge] {
        let due = slots.indices
            .compactMap { index in slots[index].deadline.map { (index: index, deadline: $0) } }
            .filter { $0.deadline <= now }
            .sorted { ($0.deadline, $0.index) < ($1.deadline, $1.index) }
        return due.map { commit(slotAt: $0.index, at: $0.deadline) }
    }

    /// Commits the pending raw state of slot `index`. Invariant: a pending slot always has `raw != stable`.
    private mutating func commit(slotAt index: Int, at instant: ContinuousClock.Instant) -> ButtonEdge {
        slots[index].stable = slots[index].raw
        slots[index].pendingSince = nil
        slots[index].deadline = nil
        return ButtonEdge(
            button: Self.buttons[index],
            kind: slots[index].stable ? .pressed : .released,
            instant: instant
        )
    }

    private mutating func apply(raw: Bool, toSlotAt index: Int, at now: ContinuousClock.Instant) -> ButtonEdge? {
        guard slots[index].raw != raw else { return nil }
        slots[index].raw = raw
        if raw == slots[index].stable {
            // Bounce: the raw state returned before the pending edge committed.
            slots[index].pendingSince = nil
            slots[index].deadline = nil
            return nil
        }
        let delayMs = delay(forSlotAt: index)
        if delayMs <= 0 {
            return commit(slotAt: index, at: now)
        }
        slots[index].pendingSince = now
        slots[index].deadline = now + .milliseconds(delayMs)
        return nil
    }
}
