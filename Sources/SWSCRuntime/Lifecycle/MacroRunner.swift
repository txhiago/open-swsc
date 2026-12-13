// Cancellable macro playback (Stage 4.4).
// Source of truth: `docs/architecture.md` (Sections 3, 4, 5.1), `docs/profile-schema.md` (Sections 2.5, 3.2),
// and ADR-0001. This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, or SwiftUI.

import Foundation
import SWSCKit

// MARK: - Scheduling

/// An async sleep used by `TaskMacroScheduler` (for example `Task.sleep(for:)`).
public typealias MacroSleep = @MainActor (Duration) async throws -> Void

/// A pending piece of scheduled work that can be cancelled synchronously.
@MainActor
public protocol MacroScheduledWork: AnyObject {
    /// Prevents the work from running. Idempotent; a no-op after the work ran.
    func cancel()
}

/// Runs main-actor work after a delay. Injected into `MacroRunner` so tests drive macro timelines
/// on a virtual clock, instantly and deterministically.
@MainActor
public protocol MacroScheduling: AnyObject {
    /// Schedules `action` to run once on the main actor after `delay`.
    ///
    /// The caller keeps the returned work alive while it is pending; `cancel()` guarantees `action`
    /// never runs.
    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) -> any MacroScheduledWork
}

/// The production scheduler: one main-actor `Task` per delay, awaiting an injectable sleep.
@MainActor
public final class TaskMacroScheduler: MacroScheduling {
    private final class Work: MacroScheduledWork {
        var task: Task<Void, Never>?
        private(set) var isCancelled = false

        func cancel() {
            isCancelled = true
            task?.cancel()
            task = nil
        }
    }

    private let sleep: MacroSleep

    /// - Parameter sleep: The async sleep to await; defaults to `Task.sleep(for:)`, which throws on
    ///   cancellation so cancelled delays end immediately.
    public init(sleep: @escaping MacroSleep = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    public func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) -> any MacroScheduledWork {
        let work = Work()
        let sleep = self.sleep
        work.task = Task { @MainActor [weak work] in
            do {
                try await sleep(delay)
            } catch {
                // A cancelled sleep ends the work; any other sleep failure still runs the action
                // so a macro can never hang half-played.
                if Task.isCancelled { return }
            }
            guard let work, !work.isCancelled else { return }
            work.task = nil
            action()
        }
        return work
    }
}

// MARK: - Public vocabulary

/// The control that triggered a macro. Each source runs at most one macro at a time.
public enum MacroSource: Hashable, Sendable {
    /// A programmable button (drives `blinkOnActiveMacro` LED feedback).
    case button(MappableButton)
    /// Any other discrete control, by a stable name, e.g. a puck direction (`"left"`, `"clockwise"`).
    case control(String)

    /// The programmable button behind this source, or `nil` for other controls.
    public var button: MappableButton? {
        if case let .button(button) = self { return button }
        return nil
    }
}

/// What `MacroRunner.trigger(_:source:)` did.
public enum MacroTriggerResult: Hashable, Sendable {
    /// The macro started and is still running (it has a pending delay or repeats).
    case started
    /// The macro played to completion synchronously (no positive delay, `playOnce`).
    case completed
    /// The trigger stopped this source's running `toggleRepeat` macro; nothing new started.
    case toggledOff
    /// `ignoreWhileRunning`: another macro is running, so this trigger was dropped.
    case ignored
    /// Accessibility access is missing, so macOS would drop every event; nothing started.
    case accessibilityNotTrusted
}

// MARK: - MacroRunner

/// Plays `MacroDefinition`s through `EventSynthesizing` with precise delays and safe cancellation.
///
/// - Steps run in order. Steps up to the first positive `delay` run synchronously inside
///   `trigger(_:source:)`; each positive delay is a cancellable scheduled continuation.
/// - Playback modes: `.playOnce` plays once; `.repeatWhileHeld` repeats until `release(source:)`;
///   `.toggleRepeat` repeats until the same source triggers again. A repeat iteration without any
///   positive delay waits `zeroDelayRepeatInterval` before the next one (no busy spin). A repeating
///   macro with no steps stays active (for LED feedback) without doing anything until it is stopped.
/// - Overlap: the new macro's `overlapPolicy` decides what happens when any macro is running:
///   `.cancelPrevious` stops every running macro first, `.ignoreWhileRunning` drops the trigger.
///   A trigger from the source of a running `.toggleRepeat` macro always toggles it off instead.
/// - Scoped safety: the runner records each `(keyCode, modifiers)` a macro holds through `keyDown`
///   steps. When that macro ends for any reason (completion, release, toggle-off, overlap, explicit
///   cancel, or an Accessibility failure), only its remaining holds are released with `keyUp`, newest
///   first, synchronously. It never calls `releaseAll()`, so holds of regular buttons survive. A macro
///   holds each `(keyCode, modifier set)` at most once (a repeated `keyDown` is skipped), and a `keyUp`
///   for a key the macro does not hold is skipped, so a macro can never release another control's key.
/// - A step whose outcome is `.accessibilityNotTrusted` ends the macro immediately.
@MainActor
public final class MacroRunner {
    private struct HeldKey: Equatable {
        let keyCode: UInt16
        let modifiers: [KeyModifier]

        func matches(_ keyCode: UInt16, _ modifiers: [KeyModifier]) -> Bool {
            self.keyCode == keyCode && Set(self.modifiers) == Set(modifiers)
        }
    }

    private final class Run {
        let source: MacroSource
        let macro: MacroDefinition
        var nextStep = 0
        var iterationHadDelay = false
        var heldKeys: [HeldKey] = []
        var pendingWork: (any MacroScheduledWork)?

        init(source: MacroSource, macro: MacroDefinition) {
            self.source = source
            self.macro = macro
        }
    }

    private let synthesizer: any EventSynthesizing
    private let scheduler: any MacroScheduling
    /// The pause between repeat iterations that contain no positive delay (at least 1 ms).
    public let zeroDelayRepeatInterval: Duration
    private var runs: [MacroSource: Run] = [:]

    /// Called with the new `activeButtons` whenever they change (macro started, finished, or cancelled),
    /// so the coordinator can update `blinkOnActiveMacro` LEDs immediately. Called once per change,
    /// after the runner state is consistent.
    public var onActiveButtonsChange: (@MainActor (Set<MappableButton>) -> Void)?

    /// - Parameters:
    ///   - synthesizer: The output for every macro step.
    ///   - scheduler: Runs delayed continuations; defaults to `TaskMacroScheduler` (`Task.sleep(for:)`).
    ///   - zeroDelayRepeatInterval: The pause between repeat iterations without positive delays
    ///     (default 10 ms; clamped to at least 1 ms).
    public init(
        synthesizer: any EventSynthesizing,
        scheduler: any MacroScheduling = TaskMacroScheduler(),
        zeroDelayRepeatInterval: Duration = .milliseconds(10)
    ) {
        self.synthesizer = synthesizer
        self.scheduler = scheduler
        self.zeroDelayRepeatInterval = max(zeroDelayRepeatInterval, .milliseconds(1))
    }

    // MARK: State

    /// `true` while any macro is running.
    public var isRunning: Bool { !runs.isEmpty }

    /// Sources with a running macro.
    public var activeSources: Set<MacroSource> { Set(runs.keys) }

    /// Programmable buttons with a running macro (for `LEDSettings.blinkOnActiveMacro`).
    public var activeButtons: Set<MappableButton> { Set(runs.keys.compactMap(\.button)) }

    /// `true` while `source` has a running macro.
    public func isRunning(source: MacroSource) -> Bool { runs[source] != nil }

    /// The macro running for `source`, if any.
    public func activeMacro(for source: MacroSource) -> MacroDefinition? { runs[source]?.macro }

    // MARK: Control

    /// Starts `macro` for `source`, honoring toggle-off, Accessibility, and the overlap policy.
    @discardableResult
    public func trigger(_ macro: MacroDefinition, source: MacroSource) -> MacroTriggerResult {
        notifyingActiveButtons {
            if let running = runs[source], running.macro.playbackMode == .toggleRepeat {
                end(running)
                return .toggledOff
            }
            if synthesizer.refreshAccessibilityStatus() == .notTrusted {
                return .accessibilityNotTrusted
            }
            if !runs.isEmpty {
                switch macro.overlapPolicy {
                case .ignoreWhileRunning:
                    return .ignored
                case .cancelPrevious:
                    endAllRuns()
                }
            }
            let run = Run(source: source, macro: macro)
            runs[source] = run
            drive(run)
            return runs[source] === run ? .started : .completed
        }
    }

    /// Reports that `source` was released: stops its `.repeatWhileHeld` macro immediately.
    ///
    /// `.playOnce` and `.toggleRepeat` macros keep running. Returns `true` when a macro stopped.
    @discardableResult
    public func release(source: MacroSource) -> Bool {
        notifyingActiveButtons {
            guard let run = runs[source], run.macro.playbackMode == .repeatWhileHeld else { return false }
            end(run)
            return true
        }
    }

    /// Stops the macro of `source` in any mode, aborting its pending delay and releasing its held keys.
    /// Returns `true` when a macro stopped.
    @discardableResult
    public func cancel(source: MacroSource) -> Bool {
        notifyingActiveButtons {
            guard let run = runs[source] else { return false }
            end(run)
            return true
        }
    }

    /// Stops every macro synchronously (disconnect, profile switch, pause, sleep, quit), aborting
    /// pending delays and releasing every macro-held key before returning. Idempotent.
    public func cancelAll() {
        notifyingActiveButtons {
            endAllRuns()
        }
    }

    // MARK: Playback

    /// Executes steps synchronously until a positive delay is scheduled, the macro ends, or a repeating
    /// macro without steps goes idle.
    private func drive(_ run: Run) {
        let steps = run.macro.steps
        while runs[run.source] === run {
            if run.nextStep >= steps.count {
                if run.macro.playbackMode == .playOnce {
                    end(run)
                    return
                }
                if steps.isEmpty {
                    // Nothing to repeat: stay active until released, toggled off, or cancelled.
                    return
                }
                run.nextStep = 0
                let hadDelay = run.iterationHadDelay
                run.iterationHadDelay = false
                if !hadDelay {
                    suspend(run, for: zeroDelayRepeatInterval)
                    return
                }
                continue
            }

            let step = steps[run.nextStep]
            run.nextStep += 1
            if case let .delay(milliseconds) = step {
                if milliseconds > 0 {
                    run.iterationHadDelay = true
                    suspend(run, for: .milliseconds(milliseconds))
                    return
                }
                continue
            }
            if perform(step, in: run) == .accessibilityNotTrusted {
                end(run)
                return
            }
        }
    }

    private func perform(_ step: MacroStep, in run: Run) -> SynthesisOutcome {
        switch step {
        case let .keyDown(keyCode, modifiers):
            guard !run.heldKeys.contains(where: { $0.matches(keyCode, modifiers) }) else { return .noChange }
            let outcome = synthesizer.keyDown(keyCode, modifiers: modifiers)
            if outcome != .accessibilityNotTrusted {
                run.heldKeys.append(HeldKey(keyCode: keyCode, modifiers: modifiers))
            }
            return outcome
        case let .keyUp(keyCode, modifiers):
            guard
                let index = run.heldKeys.firstIndex(where: { $0.matches(keyCode, modifiers) })
                    ?? run.heldKeys.firstIndex(where: { $0.keyCode == keyCode })
            else { return .noChange }
            let held = run.heldKeys.remove(at: index)
            return synthesizer.keyUp(held.keyCode, modifiers: held.modifiers)
        case let .keyTap(combo):
            return synthesizer.keyTap(combo)
        case let .mouseClick(button, clickCount):
            return synthesizer.mouseClick(button, clickCount: clickCount)
        case .delay:
            return .noChange
        }
    }

    private func suspend(_ run: Run, for delay: Duration) {
        run.pendingWork = scheduler.schedule(after: delay) { [weak self, weak run] in
            guard let self, let run, self.runs[run.source] === run else { return }
            run.pendingWork = nil
            self.notifyingActiveButtons {
                self.drive(run)
            }
        }
    }

    // MARK: Ending

    /// Ends `run`: forgets it, cancels its pending delay, and releases its held keys newest first.
    private func end(_ run: Run) {
        guard runs[run.source] === run else { return }
        runs[run.source] = nil
        run.pendingWork?.cancel()
        run.pendingWork = nil
        let held = run.heldKeys
        run.heldKeys.removeAll()
        for key in held.reversed() {
            synthesizer.keyUp(key.keyCode, modifiers: key.modifiers)
        }
    }

    /// Ends every run in a deterministic order (buttons in `MappableButton` order, then other controls by name).
    private func endAllRuns() {
        let ordered = runs.values.sorted { Self.sortKey($0.source) < Self.sortKey($1.source) }
        for run in ordered {
            end(run)
        }
    }

    private static func sortKey(_ source: MacroSource) -> String {
        switch source {
        case let .button(button):
            let index = MappableButton.allCases.firstIndex(of: button) ?? 0
            return "0-" + String(format: "%02d", index)
        case let .control(name):
            return "1-" + name
        }
    }

    private func notifyingActiveButtons<Result>(_ body: () -> Result) -> Result {
        let before = activeButtons
        let result = body()
        let after = activeButtons
        if after != before {
            onActiveButtonsChange?(after)
        }
        return result
    }
}
