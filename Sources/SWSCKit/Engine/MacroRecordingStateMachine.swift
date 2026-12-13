// Pure, deterministic, clock-injected state machine for on-the-fly physical `REC` macro recording (Stage 6.1).
// Source of truth: `docs/architecture.md` (Section 7), `docs/profile-schema.md`,
// `docs/mssc-hardware-reference.md` (Sections 1 & 4.2), and ADR-0001.
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

import Foundation

/// The profile, layer, and button slot receiving an on-the-fly recorded macro.
public struct MacroRecordingTarget: Equatable, Hashable, Sendable {
    public var profileID: UUID
    public var layer: LayerKey
    public var button: MappableButton

    public init(profileID: UUID, layer: LayerKey, button: MappableButton) {
        self.profileID = profileID
        self.layer = layer
        self.button = button
    }
}

/// A real keyboard event captured by `GlobalKeyRecorder` while recording a macro.
public struct CapturedKeyEvent: Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case keyDown
        case keyUp
    }

    public var kind: Kind
    /// Hardware-layout-stable macOS virtual key code (`CGKeyCode`).
    public var keyCode: UInt16
    /// Active modifiers when the key event occurred.
    public var modifiers: [KeyModifier]
    /// `true` when macOS generated this `keyDown` by key auto-repeat while held.
    public var isAutoRepeat: Bool
    /// Monotonic timestamp when the event was captured.
    public var instant: ContinuousClock.Instant

    public init(
        kind: Kind,
        keyCode: UInt16,
        modifiers: [KeyModifier] = [],
        isAutoRepeat: Bool = false,
        instant: ContinuousClock.Instant
    ) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isAutoRepeat = isAutoRepeat
        self.instant = instant
    }
}

/// The current phase of on-the-fly `REC` macro recording.
public enum MacroRecordingPhase: Equatable, Hashable, Sendable {
    /// Not recording; normal controller mapping and LEDs apply.
    case idle
    /// Physical `REC` was pressed; waiting for the user to press `Button 1...6` (with optional `Shift` / switch).
    case awaitingTarget(profileID: UUID)
    /// Capturing global keyboard events for `target`.
    case recording(target: MacroRecordingTarget, stepCount: Int)

    /// `true` while either awaiting a target button or actively recording keystrokes.
    public var isActive: Bool {
        self != .idle
    }

    /// `true` while global keyboard events are being recorded.
    public var isRecordingKeystrokes: Bool {
        if case .recording = self { return true }
        return false
    }

    /// The target slot once chosen, or `nil` while `idle` or `awaitingTarget`.
    public var target: MacroRecordingTarget? {
        if case let .recording(target, _) = self { return target }
        return nil
    }
}

/// Why an on-the-fly macro recording session ended without saving.
public enum MacroRecordingCancelReason: Equatable, Hashable, Sendable {
    /// User pressed physical `REC` again while waiting for a target button.
    case userCancelledWithRec
    /// User pressed `Escape` during keystroke capture (when `cancelOnEscape` is enabled).
    case userCancelledWithEscape
    /// User cancelled from the OpenSWSC UI or Menu Bar.
    case userCancelled
    /// User pressed `REC` to finish, but no keystrokes were captured (existing binding preserved).
    case emptyRecording
    /// Inactivity timeout elapsed before choosing a target or completing the recording.
    case timeout
    /// The Strategic Commander disconnected.
    case deviceDisconnected
    /// macOS entered sleep.
    case systemSleep
    /// The active profile changed or was removed.
    case profileChanged
    /// Mapping was paused.
    case paused
    /// `AppSettings.recButtonMode` switched away from `.macroRecorder`.
    case recModeChanged
    /// Accessibility and/or Input Monitoring permission is missing.
    case permissionsMissing(missingInputMonitoring: Bool, missingAccessibility: Bool)
    /// The live `CGEventTap` could not be installed.
    case recorderStartFailed(String)
    /// Saving the recorded macro to `ProfileStore` failed.
    case saveFailed(String)
    /// The runtime stopped.
    case stopped
}

/// The outcome of a single input fed into `MacroRecordingStateMachine`.
public enum MacroRecordingTransition: Equatable, Sendable {
    /// No state transition occurred.
    case none
    /// Entered `awaitingTarget` for `profileID`.
    case enteredAwaitingTarget(profileID: UUID)
    /// Locked onto `target` and started recording keystrokes.
    case startedRecording(target: MacroRecordingTarget)
    /// Appended one or more steps (delay + key edge) to the active recording.
    case recordedStep(stepCount: Int)
    /// Completed recording and produced a balanced `MacroDefinition` to save into `target`.
    case committed(target: MacroRecordingTarget, macro: MacroDefinition)
    /// Aborted cleanly without modifying any existing binding.
    case cancelled(reason: MacroRecordingCancelReason)
}

/// Pure, clock-injected state machine governing the classic Strategic Commander `REC` macro recording workflow.
///
/// ## Workflow
/// 1. `idle` -> `pressRec` -> `awaitingTarget`:
///    - Red `REC` LED (`slot 6`) fast-blinks (`2`); amber LEDs (`slots 0...5`) light solid (`1`) to indicate
///      eligible target slots (`Button 1...6`).
/// 2. `awaitingTarget` -> `pressButton(Button 1...6, in: layer)` -> `recording(target)`:
///    - Red `REC` LED (`slot 6`) shines solid (`1`); the chosen button's amber LED fast-blinks (`2`);
///      all other amber LEDs turn off (`0`).
/// 3. `recording` -> `recordKeyEvent`:
///    - Captures `keyDown`/`keyUp` pairs (filtering OS auto-repeats, orphan leading `keyUp`s, and macOS's
///      implicit `fn` flag on arrows/F-keys/navigation keys) with either real-time or fixed inter-step delays.
/// 4. `recording` -> `pressRec`:
///    - Balances any keys still held down, rejects empty recordings without overwriting the target binding,
///      and returns `.committed(target:macro:)` before returning to `idle`.
/// 5. Cancel / safety:
///    - `REC` during `awaitingTarget`, unmodified `Escape` during `recording` (when enabled), `advance(to:)`
///      past `nextDeadline`, or `cancel(reason:)` returns cleanly to `idle` without overwriting anything.
///
/// ## Hardware LED safety
/// Every LED mode comes from `LEDMode` (`0`, `1`, `2`), so the firmware-rejected value `3` (`kUSBHostReturnPipeStalled`)
/// can never be emitted.
public struct MacroRecordingStateMachine: Sendable {
    private struct HeldKey: Equatable, Sendable {
        let keyCode: UInt16
        let modifiers: [KeyModifier]
    }

    /// The 6 programmable buttons with amber hardware LEDs that can receive recorded macros (`Button 1...6`).
    public static let eligibleTargetButtons: [MappableButton] = LEDPolicyEvaluator.ledButtons

    /// macOS virtual key code for `Escape`.
    public static let escapeKeyCode: UInt16 = 53

    /// Keys for which macOS automatically sets `.maskSecondaryFn` even when the user is not holding `fn`.
    public static let implicitFunctionKeyCodes: Set<UInt16> = [
        123, 124, 125, 126,  // arrows
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,  // F1...F12
        105, 107, 113, 106, 64, 79, 80, 90,  // F13...F20
        114, 115, 116, 117, 119, 121,  // Help, Home, Page Up, Forward Delete, End, Page Down
    ]

    /// Maximum number of steps retained in a single on-the-fly recording (prevents runaway JSON growth).
    public static let defaultMaxSteps = 1_000

    /// Active recording configuration (delay mode, fixed delay, Escape cancel, timeout).
    public var settings: MacroRecordingSettings
    /// Maximum step budget for one recorded macro (at least 2 so one down/up pair always fits).
    public let maxSteps: Int
    /// Current state of the workflow.
    public private(set) var phase: MacroRecordingPhase = .idle
    /// Next inactivity timeout deadline while active, or `nil` while `idle`.
    public private(set) var nextDeadline: ContinuousClock.Instant?
    /// Steps captured so far during `.recording` (empty otherwise).
    public private(set) var recordedSteps: [MacroStep] = []

    private var heldKeys: [HeldKey] = []
    private var lastStepInstant: ContinuousClock.Instant?
    private var latestInstant: ContinuousClock.Instant?

    public init(settings: MacroRecordingSettings = .default, maxSteps: Int = defaultMaxSteps) {
        self.settings = settings
        self.maxSteps = max(maxSteps, 2)
    }

    /// `true` while awaiting a target button or actively recording keystrokes.
    public var isActive: Bool { phase.isActive }

    /// `true` when `button` is one of the 6 eligible target slots (`Button 1...6`).
    public static func isEligibleTarget(_ button: MappableButton) -> Bool {
        LEDPolicyEvaluator.slot(for: button) != nil
    }

    /// Default macro name generated for `target` (e.g. `"Recorded Button 2"`).
    public static func defaultMacroName(for target: MacroRecordingTarget) -> String {
        "Recorded \(target.button.physicalButton.displayName)"
    }

    // MARK: - LED Override

    /// The per-slot LED modes (`0...5` amber buttons, `6` red `REC`) while active, or `nil` when `idle`.
    ///
    /// Only firmware-accepted `LEDMode` values (`0`, `1`, `2`) are ever produced.
    public var ledModes: [LEDMode]? {
        switch phase {
        case .idle:
            return nil
        case .awaitingTarget:
            var modes = Array(repeating: LEDMode.solid, count: HardwareConstants.ledSlotCount)
            modes[HardwareConstants.recLEDSlot] = .fastBlink
            return modes
        case let .recording(target, _):
            var modes = Array(repeating: LEDMode.off, count: HardwareConstants.ledSlotCount)
            if let slot = LEDPolicyEvaluator.slot(for: target.button) {
                modes[slot] = .fastBlink
            }
            modes[HardwareConstants.recLEDSlot] = .solid
            return modes
        }
    }

    /// The hardware Feature Report ID `1` override while active, or `nil` when `idle`.
    public var ledOverride: LEDStateReport? {
        ledModes.map(LEDPolicyEvaluator.report(from:))
    }

    // MARK: - Transitions

    /// Handles a debounced press of the physical `REC` button.
    @discardableResult
    public mutating func pressRec(
        activeProfileID: UUID?,
        at instant: ContinuousClock.Instant
    ) -> MacroRecordingTransition {
        let now = clamp(instant)
        switch phase {
        case .idle:
            guard let activeProfileID else { return .none }
            clearCaptureBuffers()
            phase = .awaitingTarget(profileID: activeProfileID)
            nextDeadline = now + .seconds(settings.timeoutSeconds)
            return .enteredAwaitingTarget(profileID: activeProfileID)

        case .awaitingTarget:
            resetToIdle()
            return .cancelled(reason: .userCancelledWithRec)

        case let .recording(target, _):
            // Balance any keys still physically held when the user presses `REC` to finish.
            for held in heldKeys.reversed() {
                recordedSteps.append(.keyUp(keyCode: held.keyCode, modifiers: held.modifiers))
            }
            let finalSteps = recordedSteps
            resetToIdle()
            guard !finalSteps.isEmpty else {
                return .cancelled(reason: .emptyRecording)
            }
            let macro = MacroDefinition(
                name: Self.defaultMacroName(for: target),
                playbackMode: .playOnce,
                overlapPolicy: .cancelPrevious,
                steps: finalSteps
            )
            return .committed(target: target, macro: macro)
        }
    }

    /// Handles a debounced press of a programmable controller button while active.
    ///
    /// - In `awaitingTarget`: `REC` cancels, `Button 1...6` selects `(profileID, layer, button)` and begins
    ///   recording, and other buttons (`Zoom +/-`) are ignored.
    /// - In `recording`: `REC` finishes/commits, and all other controller buttons are suppressed.
    /// - In `idle`: no-op (use `pressRec(activeProfileID:at:)` for `REC`).
    @discardableResult
    public mutating func pressButton(
        _ button: MappableButton,
        in layer: LayerKey,
        at instant: ContinuousClock.Instant
    ) -> MacroRecordingTransition {
        let now = clamp(instant)
        switch phase {
        case .idle:
            return .none

        case let .awaitingTarget(profileID):
            if button == .rec {
                return pressRec(activeProfileID: profileID, at: now)
            }
            guard Self.isEligibleTarget(button) else { return .none }
            let target = MacroRecordingTarget(profileID: profileID, layer: layer, button: button)
            clearCaptureBuffers()
            phase = .recording(target: target, stepCount: 0)
            nextDeadline = now + .seconds(settings.timeoutSeconds)
            return .startedRecording(target: target)

        case .recording:
            if button == .rec {
                return pressRec(activeProfileID: nil, at: now)
            }
            return .none
        }
    }

    /// Records a keyboard event captured while in `.recording`.
    @discardableResult
    public mutating func recordKeyEvent(_ event: CapturedKeyEvent) -> MacroRecordingTransition {
        guard case let .recording(target, _) = phase else { return .none }
        let now = clamp(event.instant)
        let modifiers = Self.cleanedModifiers(event.modifiers, for: event.keyCode)

        if settings.cancelOnEscape,
            event.kind == .keyDown,
            !event.isAutoRepeat,
            event.keyCode == Self.escapeKeyCode,
            modifiers.isEmpty
        {
            resetToIdle()
            return .cancelled(reason: .userCancelledWithEscape)
        }

        switch event.kind {
        case .keyDown:
            guard !event.isAutoRepeat else { return .none }
            guard !heldKeys.contains(where: { $0.keyCode == event.keyCode }) else { return .none }
            let delayMs = delayMillisecondsBeforeNextStep(at: now)
            let delaySteps = delayMs > 0 ? 1 : 0
            // Always reserve space for matching `keyUp` steps of every held key plus this new key.
            let requiredTail = delaySteps + 1 + heldKeys.count + 1
            guard recordedSteps.count + requiredTail <= maxSteps else { return .none }

            if delayMs > 0 {
                recordedSteps.append(.delay(milliseconds: delayMs))
            }
            recordedSteps.append(.keyDown(keyCode: event.keyCode, modifiers: modifiers))
            heldKeys.append(HeldKey(keyCode: event.keyCode, modifiers: modifiers))
            lastStepInstant = now
            nextDeadline = now + .seconds(settings.timeoutSeconds)
            phase = .recording(target: target, stepCount: recordedSteps.count)
            return .recordedStep(stepCount: recordedSteps.count)

        case .keyUp:
            guard let index = heldKeys.firstIndex(where: { $0.keyCode == event.keyCode }) else {
                // Ignore releases for keys that were already held before recording started.
                return .none
            }
            let held = heldKeys.remove(at: index)
            let delayMs = delayMillisecondsBeforeNextStep(at: now)
            if delayMs > 0, recordedSteps.count + 1 + 1 + heldKeys.count <= maxSteps {
                recordedSteps.append(.delay(milliseconds: delayMs))
            }
            recordedSteps.append(.keyUp(keyCode: held.keyCode, modifiers: held.modifiers))
            lastStepInstant = now
            nextDeadline = now + .seconds(settings.timeoutSeconds)
            phase = .recording(target: target, stepCount: recordedSteps.count)
            return .recordedStep(stepCount: recordedSteps.count)
        }
    }

    /// Checks whether the inactivity timeout has elapsed by `instant`.
    @discardableResult
    public mutating func advance(to instant: ContinuousClock.Instant) -> MacroRecordingTransition {
        let now = clamp(instant)
        guard phase.isActive, let deadline = nextDeadline, now >= deadline else { return .none }
        resetToIdle()
        return .cancelled(reason: .timeout)
    }

    /// Cancels an active session cleanly without overwriting any existing binding. No-op while `idle`.
    @discardableResult
    public mutating func cancel(reason: MacroRecordingCancelReason) -> MacroRecordingTransition {
        guard phase.isActive else { return .none }
        resetToIdle()
        return .cancelled(reason: reason)
    }

    // MARK: - Helpers

    /// Canonicalizes modifier ordering, deduplicates, and strips macOS's implicit `.function` flag on
    /// arrow/F-key/navigation keys.
    public static func cleanedModifiers(_ modifiers: [KeyModifier], for keyCode: UInt16) -> [KeyModifier] {
        var set = Set(modifiers)
        if implicitFunctionKeyCodes.contains(keyCode) {
            set.remove(.function)
        }
        return KeyModifier.allCases.filter(set.contains)
    }

    /// Converts a `Duration` to milliseconds rounded to the nearest millisecond, clamped to
    /// `ProfileSchema.macroDelayMillisecondsRange` (`0...60_000`).
    static func clampedMilliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        if seconds < 0 || (seconds == 0 && attoseconds <= 0) {
            return 0
        }
        let maxSeconds = Int64(ProfileSchema.macroDelayMillisecondsRange.upperBound / 1_000)
        if seconds > maxSeconds {
            return ProfileSchema.macroDelayMillisecondsRange.upperBound
        }
        let roundedMillis = seconds * 1_000 + (attoseconds + 500_000_000_000_000) / 1_000_000_000_000_000
        return min(
            max(Int(roundedMillis), ProfileSchema.macroDelayMillisecondsRange.lowerBound),
            ProfileSchema.macroDelayMillisecondsRange.upperBound
        )
    }

    private func delayMillisecondsBeforeNextStep(at now: ContinuousClock.Instant) -> Int {
        guard !recordedSteps.isEmpty, let previous = lastStepInstant else { return 0 }
        switch settings.delayMode {
        case .realTime:
            return Self.clampedMilliseconds(now - previous)
        case .fixed:
            return min(
                max(settings.fixedDelayMilliseconds, ProfileSchema.macroRecordingFixedDelayRange.lowerBound),
                ProfileSchema.macroRecordingFixedDelayRange.upperBound
            )
        }
    }

    private mutating func clamp(_ instant: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let clamped = latestInstant.map { max($0, instant) } ?? instant
        latestInstant = clamped
        return clamped
    }

    private mutating func clearCaptureBuffers() {
        recordedSteps.removeAll()
        heldKeys.removeAll()
        lastStepInstant = nil
    }

    private mutating func resetToIdle() {
        phase = .idle
        nextDeadline = nil
        clearCaptureBuffers()
    }
}
