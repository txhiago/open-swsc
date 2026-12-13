// Coordinates the pure `MacroRecordingStateMachine`, `GlobalKeyRecording`, and inactivity timeout
// for Stage 6 on-the-fly physical `REC` macro recording.
// Source of truth: `docs/architecture.md` (Section 7) and ADR-0001.
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, or SwiftUI.

import Foundation
import SWSCKit

/// Outcome of persisting a newly recorded macro into its target profile slot.
public enum MacroCommitResult: Equatable, Hashable, Sendable {
    /// The macro was saved cleanly and is ready for immediate playback.
    case saved
    /// Persistence failed with a user-facing reason.
    case failed(String)
}

/// The outcome of the most recent on-the-fly macro recording attempt, surfaced in the UI.
public enum MacroRecordingNotice: Equatable, Hashable, Sendable {
    /// A recorded macro was saved into `target`.
    case saved(target: MacroRecordingTarget, macroName: String, stepCount: Int)
    /// Recording ended or was refused without modifying any existing binding.
    case cancelled(reason: MacroRecordingCancelReason)
}

/// Immutable snapshot of on-the-fly `REC` macro recording, embedded in `RuntimeSnapshot`.
public struct MacroRecordingSnapshot: Equatable, Hashable, Sendable {
    /// Current recording phase (`.idle`, `.awaitingTarget`, or `.recording`).
    public var phase: MacroRecordingPhase
    /// Outcome of the most recent completed, cancelled, or blocked recording attempt.
    public var lastNotice: MacroRecordingNotice?

    public init(phase: MacroRecordingPhase = .idle, lastNotice: MacroRecordingNotice? = nil) {
        self.phase = phase
        self.lastNotice = lastNotice
    }

    /// Idle with no notice.
    public static let idle = MacroRecordingSnapshot()

    /// `true` while awaiting a target button or actively recording keystrokes.
    public var isActive: Bool { phase.isActive }

    /// `true` while global keyboard events are being captured.
    public var isRecordingKeystrokes: Bool { phase.isRecordingKeystrokes }

    /// The chosen target slot while recording keystrokes, else `nil`.
    public var target: MacroRecordingTarget? { phase.target }
}

/// Coordinates `MacroRecordingStateMachine` with `GlobalKeyRecording` and a shared `MacroScheduling`
/// timeout timer on the main actor.
@MainActor
public final class MacroRecordingCoordinator {
    /// Latest observable recording state and notice.
    public private(set) var snapshot: MacroRecordingSnapshot = .idle
    /// Called whenever `snapshot` changes (phase change, captured step count, saved, cancelled, or notice dismissed).
    public var onStateChange: (@MainActor (MacroRecordingSnapshot) -> Void)?
    /// Called to persist a newly recorded macro into `target` (`ProfileStore` in the app, or in-memory in tests).
    public var onCommitMacro: (@MainActor (MacroRecordingTarget, MacroDefinition) -> MacroCommitResult)?

    private var stateMachine: MacroRecordingStateMachine
    private let recorder: any GlobalKeyRecording
    private let scheduler: any MacroScheduling
    private let now: @MainActor () -> ContinuousClock.Instant

    private var timeoutWork: (any MacroScheduledWork)?
    private var timeoutGeneration = 0

    public init(
        settings: MacroRecordingSettings = .default,
        recorder: any GlobalKeyRecording = LiveGlobalKeyRecorder(),
        scheduler: any MacroScheduling = TaskMacroScheduler(),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.stateMachine = MacroRecordingStateMachine(settings: settings)
        self.recorder = recorder
        self.scheduler = scheduler
        self.now = now
        wireRecorder()
    }

    // MARK: - State

    /// Current recording settings.
    public var settings: MacroRecordingSettings { stateMachine.settings }

    /// `true` while awaiting a target button or recording keystrokes.
    public var isActive: Bool { stateMachine.isActive }

    /// The LED override while recording is active (`awaitingTarget` or `recording`), or `nil` while `idle`.
    /// Never emits firmware-rejected slot value `3`.
    public var ledOverride: LEDStateReport? { stateMachine.ledOverride }

    /// `true` while the inactivity timeout timer is armed.
    var isTimeoutArmed: Bool { timeoutWork != nil }

    // MARK: - Settings

    /// Applies updated recording settings live.
    public func updateSettings(_ newSettings: MacroRecordingSettings) {
        stateMachine.settings = newSettings
    }

    // MARK: - Controller gestures

    /// Handles a debounced press of the physical `REC` button.
    ///
    /// - When `idle`: verifies Input Monitoring and Accessibility permissions and an active profile before
    ///   entering `awaitingTarget`. Refuses with `.permissionsMissing` notice if either permission is missing.
    /// - When `awaitingTarget`: cancels cleanly without changing any binding.
    /// - When `recording`: stops global keyboard capture, commits the macro via `onCommitMacro`, and returns to `idle`.
    @discardableResult
    public func handleRecPress(
        activeProfileID: UUID?,
        permissions: PermissionsSnapshot,
        synthesizerAccessibility: AccessibilityStatus,
        at instant: ContinuousClock.Instant
    ) -> Bool {
        if !stateMachine.isActive {
            let missingInputMonitoring = permissions.inputMonitoring != .granted
            let missingAccessibility =
                permissions.accessibility != .trusted
                || synthesizerAccessibility == .notTrusted
            if missingInputMonitoring || missingAccessibility {
                publish(
                    phase: .idle,
                    lastNotice: .cancelled(
                        reason: .permissionsMissing(
                            missingInputMonitoring: missingInputMonitoring,
                            missingAccessibility: missingAccessibility
                        ))
                )
                return false
            }
            guard let activeProfileID else { return false }
            let transition = stateMachine.pressRec(activeProfileID: activeProfileID, at: instant)
            return apply(transition, clearNoticeOnStart: true)
        }

        let transition = stateMachine.pressRec(activeProfileID: activeProfileID, at: instant)
        return apply(transition, clearNoticeOnStart: false)
    }

    /// Handles a debounced press of a programmable controller button while recording is active.
    ///
    /// In `awaitingTarget`, pressing `Button 1...6` locks `(profileID, layer, button)` and starts `GlobalKeyRecording`.
    /// Pressing `REC` cancels (`awaitingTarget`) or finishes (`recording`). Other buttons are ignored.
    @discardableResult
    public func handleButtonPress(
        _ button: MappableButton,
        in layer: LayerKey,
        at instant: ContinuousClock.Instant
    ) -> Bool {
        guard stateMachine.isActive else { return false }
        let transition = stateMachine.pressButton(button, in: layer, at: instant)
        return apply(transition, clearNoticeOnStart: false)
    }

    /// Cancels an active session cleanly without overwriting any existing binding. No-op when `idle`.
    public func cancel(reason: MacroRecordingCancelReason) {
        recorder.stop()
        cancelTimeout()
        let transition = stateMachine.cancel(reason: reason)
        if case let .cancelled(cancelReason) = transition {
            publish(phase: .idle, lastNotice: .cancelled(reason: cancelReason))
        }
    }

    /// Clears `snapshot.lastNotice` (e.g. when the user dismisses the status banner).
    public func dismissNotice() {
        guard snapshot.lastNotice != nil else { return }
        publish(phase: stateMachine.phase, lastNotice: nil)
    }

    // MARK: - Formatting helpers

    /// Human-readable description of a cancellation or block reason, for banners and diagnostics.
    public nonisolated static func describeCancelReason(_ reason: MacroRecordingCancelReason) -> String {
        switch reason {
        case .userCancelledWithRec:
            return "Macro recording cancelled with REC."
        case .userCancelledWithEscape:
            return "Macro recording cancelled with Escape."
        case .userCancelled:
            return "Macro recording cancelled."
        case .emptyRecording:
            return "No keystrokes were recorded; the existing binding was kept."
        case .timeout:
            return "Macro recording timed out after inactivity."
        case .deviceDisconnected:
            return "Macro recording cancelled because the controller disconnected."
        case .systemSleep:
            return "Macro recording cancelled because the Mac went to sleep."
        case .profileChanged:
            return "Macro recording cancelled because the active profile changed."
        case .paused:
            return "Macro recording cancelled because mapping was paused."
        case .recModeChanged:
            return "Macro recording cancelled because REC button mode changed."
        case let .permissionsMissing(missingInputMonitoring, missingAccessibility):
            switch (missingInputMonitoring, missingAccessibility) {
            case (true, true):
                return "On-the-fly macro recording needs Input Monitoring and Accessibility permissions."
            case (true, false):
                return "On-the-fly macro recording needs Input Monitoring permission to capture keystrokes."
            case (false, true):
                return "On-the-fly macro recording needs Accessibility permission to capture and play keystrokes."
            case (false, false):
                return "On-the-fly macro recording needs macOS privacy permissions."
            }
        case let .recorderStartFailed(message):
            return message
        case let .saveFailed(message):
            return "Recorded macro could not be saved: \(message)"
        case .stopped:
            return "Macro recording stopped."
        }
    }

    // MARK: - Private

    private func wireRecorder() {
        recorder.onKeyEvent = { [weak self] event in
            self?.handleCapturedKeyEvent(event)
        }
    }

    private func handleCapturedKeyEvent(_ event: CapturedKeyEvent) {
        guard stateMachine.phase.isRecordingKeystrokes else { return }
        let transition = stateMachine.recordKeyEvent(event)
        _ = apply(transition, clearNoticeOnStart: false)
    }

    @discardableResult
    private func apply(_ transition: MacroRecordingTransition, clearNoticeOnStart: Bool) -> Bool {
        switch transition {
        case .none:
            return false

        case .enteredAwaitingTarget:
            armTimeout()
            publish(phase: stateMachine.phase, lastNotice: clearNoticeOnStart ? nil : snapshot.lastNotice)
            return true

        case .startedRecording:
            do {
                try recorder.start()
            } catch {
                recorder.stop()
                cancelTimeout()
                _ = stateMachine.cancel(reason: .recorderStartFailed(error.description))
                publish(phase: .idle, lastNotice: .cancelled(reason: .recorderStartFailed(error.description)))
                return false
            }
            armTimeout()
            publish(phase: stateMachine.phase, lastNotice: nil)
            return true

        case .recordedStep:
            armTimeout()
            publish(phase: stateMachine.phase, lastNotice: nil)
            return true

        case let .committed(target, macro):
            recorder.stop()
            cancelTimeout()
            let commitResult = onCommitMacro?(target, macro) ?? .saved
            switch commitResult {
            case .saved:
                publish(
                    phase: .idle,
                    lastNotice: .saved(target: target, macroName: macro.name, stepCount: macro.steps.count)
                )
                return true
            case let .failed(message):
                publish(phase: .idle, lastNotice: .cancelled(reason: .saveFailed(message)))
                return false
            }

        case let .cancelled(reason):
            recorder.stop()
            cancelTimeout()
            publish(phase: .idle, lastNotice: .cancelled(reason: reason))
            return true
        }
    }

    private func armTimeout() {
        cancelTimeout()
        guard stateMachine.isActive, let deadline = stateMachine.nextDeadline else { return }
        let generation = timeoutGeneration
        let delay = max(deadline - now(), .zero)
        let work = scheduler.schedule(after: delay) { [weak self] in
            guard let self, self.timeoutGeneration == generation else { return }
            self.timeoutWork = nil
            let transition = self.stateMachine.advance(to: self.now())
            _ = self.apply(transition, clearNoticeOnStart: false)
        }
        if timeoutGeneration == generation {
            timeoutWork = work
        }
    }

    private func cancelTimeout() {
        timeoutGeneration &+= 1
        timeoutWork?.cancel()
        timeoutWork = nil
    }

    private func publish(phase: MacroRecordingPhase, lastNotice: MacroRecordingNotice?) {
        let next = MacroRecordingSnapshot(phase: phase, lastNotice: lastNotice)
        guard next != snapshot else { return }
        snapshot = next
        onStateChange?(next)
    }
}
