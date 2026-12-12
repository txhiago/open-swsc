// The observable runtime state for the menu bar and visualizer (Stage 4.5).
// Source of truth: `docs/architecture.md` (Sections 3 and 4).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, or SwiftUI.

import Foundation
import SWSCKit

/// Raw puck values from the latest Input Report (`-512...511` per axis).
public struct RawPuckValues: Equatable, Hashable, Sendable {
    public var x: Int
    public var y: Int
    public var rz: Int

    public init(x: Int = 0, y: Int = 0, rz: Int = 0) {
        self.x = x
        self.y = y
        self.rz = rz
    }

    /// The puck at rest.
    public static let zero = RawPuckValues()
}

/// Conditioned puck values in `-1.0...1.0` per axis: continuous deadzone removed, linear curve, and `0`
/// while `Shift`-transition suppression holds a new deflection back. Invert flags are not applied.
public struct ConditionedPuckValues: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var rz: Double

    public init(x: Double = 0, y: Double = 0, rz: Double = 0) {
        self.x = x
        self.y = y
        self.rz = rz
    }

    /// No deflection.
    public static let zero = ConditionedPuckValues()
}

/// An immutable picture of `RuntimeCoordinator`, published through `onSnapshotChange` whenever it changes.
public struct RuntimeSnapshot: Equatable, Sendable {
    // MARK: Lifecycle

    /// `true` between `RuntimeCoordinator.start()` and `stop()`.
    public var isRunning: Bool
    /// The controller connection state.
    public var connectionState: DeviceSessionState
    /// The `HIDOpenMode` used for opening the controller.
    public var openMode: HIDOpenMode
    /// `true` between the system's will-sleep and did-wake notifications.
    public var isSuspendedForSleep: Bool
    /// `true` while mapping is paused by the user.
    public var isPaused: Bool

    // MARK: Live input

    /// Raw puck values (`.zero` while disconnected, suspended, or stopped).
    public var rawPuck: RawPuckValues
    /// Conditioned puck values (`.zero` while disconnected, suspended, or stopped).
    public var conditionedPuck: ConditionedPuckValues
    /// Debounced pressed buttons.
    public var pressedButtons: Set<PhysicalButton>
    /// Engaged discrete puck directions.
    public var engagedDirections: Set<PuckDirection>
    /// The continuous axis velocities of the active layer.
    public var continuousAxes: ContinuousAxesSnapshot

    // MARK: Layer and profile

    /// The last valid physical profile switch position.
    public var profileSwitchPosition: ProfileSwitchPosition
    /// The debounced `Shift` mask.
    public var shiftMask: ShiftMask
    /// The active layer (`profileSwitchPosition` + `shiftMask`).
    public var activeLayer: LayerKey
    /// The active profile, or `nil` when there are no profiles.
    public var activeProfile: Profile?
    /// Why `activeProfile` was selected.
    public var profileResolutionReason: ProfileResolutionReason
    /// The profile pinned by the user (automatic switching is off while it exists).
    public var manualPinnedProfileID: UUID?
    /// The frontmost application, as last reported.
    public var frontmostApp: ActiveApplicationInfo?

    // MARK: Macros and LEDs

    /// Buttons whose macro is playing.
    public var activeMacroButtons: Set<MappableButton>
    /// The LED state OpenSWSC wants on the controller.
    public var desiredLEDs: LEDStateReport
    /// The LED state last written on the current connection, or `nil` (not written yet, disconnected, or
    /// reset by sleep).
    public var appliedLEDs: LEDStateReport?
    /// The blink cadence OpenSWSC wants on the controller.
    public var desiredBlinkTiming: BlinkTimingReport
    /// The blink cadence last written on the current connection, or `nil`.
    public var appliedBlinkTiming: BlinkTimingReport?
    /// `true` while a temporary hardware LED blink test is running.
    public var isBlinkTestActive: Bool
    /// On-the-fly physical `REC` macro recording state and latest status notice (Stage 6.1).
    public var macroRecording: MacroRecordingSnapshot

    // MARK: Permissions and problems

    /// Input Monitoring and Accessibility, as last checked by `PermissionsMonitor`.
    public var permissions: PermissionsSnapshot
    /// Accessibility as last seen by the event synthesizer (updated on every synthesis request).
    public var accessibilitySynthesisStatus: AccessibilityStatus
    /// The last non-fatal session warning, if any.
    public var lastWarning: DeviceSessionWarning?
    /// The connection failure while `connectionState` is `.error`, else `nil`.
    public var lastTransportError: DeviceSessionError?

    public init(
        isRunning: Bool = false,
        connectionState: DeviceSessionState = .stopped,
        openMode: HIDOpenMode = .shared,
        isSuspendedForSleep: Bool = false,
        isPaused: Bool = false,
        rawPuck: RawPuckValues = .zero,
        conditionedPuck: ConditionedPuckValues = .zero,
        pressedButtons: Set<PhysicalButton> = [],
        engagedDirections: Set<PuckDirection> = [],
        continuousAxes: ContinuousAxesSnapshot = .idle,
        profileSwitchPosition: ProfileSwitchPosition = .position1,
        shiftMask: ShiftMask = .base,
        activeLayer: LayerKey = LayerKey(position: .position1),
        activeProfile: Profile? = nil,
        profileResolutionReason: ProfileResolutionReason = .noProfiles,
        manualPinnedProfileID: UUID? = nil,
        frontmostApp: ActiveApplicationInfo? = nil,
        activeMacroButtons: Set<MappableButton> = [],
        desiredLEDs: LEDStateReport = .allOff,
        appliedLEDs: LEDStateReport? = nil,
        desiredBlinkTiming: BlinkTimingReport = LEDSettings.default.blinkTimingReport,
        appliedBlinkTiming: BlinkTimingReport? = nil,
        isBlinkTestActive: Bool = false,
        macroRecording: MacroRecordingSnapshot = .idle,
        permissions: PermissionsSnapshot = .unknown,
        accessibilitySynthesisStatus: AccessibilityStatus = .unknown,
        lastWarning: DeviceSessionWarning? = nil,
        lastTransportError: DeviceSessionError? = nil
    ) {
        self.isRunning = isRunning
        self.connectionState = connectionState
        self.openMode = openMode
        self.isSuspendedForSleep = isSuspendedForSleep
        self.isPaused = isPaused
        self.rawPuck = rawPuck
        self.conditionedPuck = conditionedPuck
        self.pressedButtons = pressedButtons
        self.engagedDirections = engagedDirections
        self.continuousAxes = continuousAxes
        self.profileSwitchPosition = profileSwitchPosition
        self.shiftMask = shiftMask
        self.activeLayer = activeLayer
        self.activeProfile = activeProfile
        self.profileResolutionReason = profileResolutionReason
        self.manualPinnedProfileID = manualPinnedProfileID
        self.frontmostApp = frontmostApp
        self.activeMacroButtons = activeMacroButtons
        self.desiredLEDs = desiredLEDs
        self.appliedLEDs = appliedLEDs
        self.desiredBlinkTiming = desiredBlinkTiming
        self.appliedBlinkTiming = appliedBlinkTiming
        self.isBlinkTestActive = isBlinkTestActive
        self.macroRecording = macroRecording
        self.permissions = permissions
        self.accessibilitySynthesisStatus = accessibilitySynthesisStatus
        self.lastWarning = lastWarning
        self.lastTransportError = lastTransportError
    }

    /// The initial state before `start()`.
    public static let initial = RuntimeSnapshot()

    /// `true` while a controller is open.
    public var isConnected: Bool { connectionState.isConnected }

    /// The open controller, if any.
    public var connectedDevice: HIDDeviceInfo? {
        if case let .connected(info) = connectionState { return info }
        return nil
    }

    /// `true` while event synthesis is blocked by missing Accessibility access (from the permission check
    /// or a refused synthesis request).
    public var isAccessibilityBlocked: Bool {
        permissions.accessibility == .notTrusted || accessibilitySynthesisStatus == .notTrusted
    }

    /// Actionable guidance for the user, most important first: the connection failure, then each missing
    /// permission. Empty when everything works.
    public var guidance: [String] {
        var lines: [String] = []
        if let lastTransportError {
            lines.append(lastTransportError.message + " " + lastTransportError.guidance)
        }
        if let inputMonitoring = PermissionsMonitor.inputMonitoringGuidance(for: permissions.inputMonitoring) {
            lines.append(inputMonitoring)
        }
        if isAccessibilityBlocked, let accessibility = PermissionsMonitor.accessibilityGuidance(for: .notTrusted) {
            lines.append(accessibility)
        }
        return lines
    }
}
