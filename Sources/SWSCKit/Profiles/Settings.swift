// Hardware tuning, LED settings, and global app settings (schema v1).
// Source of truth: `docs/profile-schema.md` (Section 3).

import Foundation

/// Signal-conditioning parameters (thresholds, deadzones, debounce), global or per profile.
///
/// Defaults clear the coupling measured in Stage 2 (`docs/profile-schema.md` Section 3.1, ADR-0003).
public struct HardwareTuning: Codable, Hashable, Sendable {
    /// `X`/`Y` discrete engage threshold (`20...500`).
    public var xyDiscreteEngage: Int
    /// `X`/`Y` discrete release threshold (`10...(xyDiscreteEngage - 1)`).
    public var xyDiscreteRelease: Int
    /// `Rz` discrete engage threshold (`20...500`).
    public var rzDiscreteEngage: Int
    /// `Rz` discrete release threshold (`10...(rzDiscreteEngage - 1)`).
    public var rzDiscreteRelease: Int
    /// `X`/`Y` continuous-mode deadzone (`10...450`).
    public var xyContinuousDeadzone: Int
    /// `Rz` continuous-mode deadzone (`10...450`).
    public var rzContinuousDeadzone: Int
    /// Grace window after a `Shift` change that ignores new puck deflections (`0...300` ms, `0` = off).
    public var shiftTransitionPuckSuppressionMs: Int
    /// Default debounce for `Shift 1...3` (`0...150` ms each).
    public var shiftDebounce: DebounceConfig
    /// Per-button debounce overrides for any of the 12 physical buttons (`0...150` ms each).
    public var buttonDebounceOverrides: [PhysicalButton: DebounceConfig]

    public init(
        xyDiscreteEngage: Int = 260,
        xyDiscreteRelease: Int = 180,
        rzDiscreteEngage: Int = 300,
        rzDiscreteRelease: Int = 200,
        xyContinuousDeadzone: Int = 120,
        rzContinuousDeadzone: Int = 220,
        shiftTransitionPuckSuppressionMs: Int = 0,
        shiftDebounce: DebounceConfig = .shiftDefault,
        buttonDebounceOverrides: [PhysicalButton: DebounceConfig] = [:]
    ) {
        self.xyDiscreteEngage = xyDiscreteEngage
        self.xyDiscreteRelease = xyDiscreteRelease
        self.rzDiscreteEngage = rzDiscreteEngage
        self.rzDiscreteRelease = rzDiscreteRelease
        self.xyContinuousDeadzone = xyContinuousDeadzone
        self.rzContinuousDeadzone = rzContinuousDeadzone
        self.shiftTransitionPuckSuppressionMs = shiftTransitionPuckSuppressionMs
        self.shiftDebounce = shiftDebounce
        self.buttonDebounceOverrides = buttonDebounceOverrides
    }

    /// The documented defaults (`docs/profile-schema.md` Section 3.1).
    public static let `default` = HardwareTuning()

    /// The effective debounce for `button`: its override, else `shiftDebounce` for `Shift` buttons,
    /// else `DebounceConfig.none`.
    public func debounce(for button: PhysicalButton) -> DebounceConfig {
        if let override = buttonDebounceOverrides[button] {
            return override
        }
        return button.isShift ? shiftDebounce : .none
    }

    private enum CodingKeys: String, CodingKey {
        case xyDiscreteEngage, xyDiscreteRelease, rzDiscreteEngage, rzDiscreteRelease
        case xyContinuousDeadzone, rzContinuousDeadzone, shiftTransitionPuckSuppressionMs
        case shiftDebounce, buttonDebounceOverrides
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        xyDiscreteEngage = try container.decode(Int.self, forKey: .xyDiscreteEngage)
        xyDiscreteRelease = try container.decode(Int.self, forKey: .xyDiscreteRelease)
        rzDiscreteEngage = try container.decode(Int.self, forKey: .rzDiscreteEngage)
        rzDiscreteRelease = try container.decode(Int.self, forKey: .rzDiscreteRelease)
        xyContinuousDeadzone = try container.decode(Int.self, forKey: .xyContinuousDeadzone)
        rzContinuousDeadzone = try container.decode(Int.self, forKey: .rzContinuousDeadzone)
        shiftTransitionPuckSuppressionMs = try container.decode(Int.self, forKey: .shiftTransitionPuckSuppressionMs)
        shiftDebounce = try container.decode(DebounceConfig.self, forKey: .shiftDebounce)
        let overrides = try container.decode([String: DebounceConfig].self, forKey: .buttonDebounceOverrides)
        var buttonDebounceOverrides: [PhysicalButton: DebounceConfig] = [:]
        for (name, config) in overrides {
            guard let button = PhysicalButton(rawValue: name) else {
                throw ProfileStoreError.unknownButton(name)
            }
            buttonDebounceOverrides[button] = config
        }
        self.buttonDebounceOverrides = buttonDebounceOverrides
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(xyDiscreteEngage, forKey: .xyDiscreteEngage)
        try container.encode(xyDiscreteRelease, forKey: .xyDiscreteRelease)
        try container.encode(rzDiscreteEngage, forKey: .rzDiscreteEngage)
        try container.encode(rzDiscreteRelease, forKey: .rzDiscreteRelease)
        try container.encode(xyContinuousDeadzone, forKey: .xyContinuousDeadzone)
        try container.encode(rzContinuousDeadzone, forKey: .rzContinuousDeadzone)
        try container.encode(shiftTransitionPuckSuppressionMs, forKey: .shiftTransitionPuckSuppressionMs)
        try container.encode(shiftDebounce, forKey: .shiftDebounce)
        try container.encode(buttonDebounceOverrides, forKey: .buttonDebounceOverrides)
    }

    /// Validates Section 4 invariants 2 and 3.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try Validate.range(xyDiscreteEngage, ProfileSchema.discreteEngageRange, path.appending("xyDiscreteEngage"))
        try Validate.range(
            xyDiscreteRelease,
            ProfileSchema.discreteReleaseRange(engage: xyDiscreteEngage),
            path.appending("xyDiscreteRelease")
        )
        try Validate.range(rzDiscreteEngage, ProfileSchema.discreteEngageRange, path.appending("rzDiscreteEngage"))
        try Validate.range(
            rzDiscreteRelease,
            ProfileSchema.discreteReleaseRange(engage: rzDiscreteEngage),
            path.appending("rzDiscreteRelease")
        )
        try Validate.range(
            xyContinuousDeadzone, ProfileSchema.continuousDeadzoneRange, path.appending("xyContinuousDeadzone")
        )
        try Validate.range(
            rzContinuousDeadzone, ProfileSchema.continuousDeadzoneRange, path.appending("rzContinuousDeadzone")
        )
        try Validate.range(
            shiftTransitionPuckSuppressionMs,
            ProfileSchema.shiftTransitionSuppressionRange,
            path.appending("shiftTransitionPuckSuppressionMs")
        )
        try shiftDebounce.validate(at: path.appending("shiftDebounce"))
        for button in PhysicalButton.allCases {
            if let config = buttonDebounceOverrides[button] {
                try config.validate(at: path.appending("buttonDebounceOverrides").appending(button.rawValue))
            }
        }
    }
}

extension DebounceConfig {
    /// Validates that `pressMs` and `releaseMs` are in `0...150`.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try Validate.range(pressMs, ProfileSchema.debounceMillisecondsRange, path.appending("pressMs"))
        try Validate.range(releaseMs, ProfileSchema.debounceMillisecondsRange, path.appending("releaseMs"))
    }
}

/// How the amber button LEDs reflect the active layer.
public enum LEDPolicy: String, CaseIterable, Codable, Hashable, Sendable {
    /// Amber LEDs `1...6` light solid when the button is bound in the active layer (default).
    case mappedIndicators
    case alwaysOff
    case alwaysSolid
}

/// LED behavior and hardware blink cadence.
public struct LEDSettings: Codable, Hashable, Sendable {
    public var policy: LEDPolicy
    /// Blink the originating button's amber LED while its macro plays.
    public var blinkOnActiveMacro: Bool
    /// Blink On phase in milliseconds (`14...3468`).
    public var blinkOnMilliseconds: Int
    /// Blink Off phase in milliseconds (`14...3468`).
    public var blinkOffMilliseconds: Int
    /// Turn every LED off on app quit and system sleep.
    public var turnOffLEDsOnQuitOrSleep: Bool

    public init(
        policy: LEDPolicy = .mappedIndicators,
        blinkOnActiveMacro: Bool = true,
        blinkOnMilliseconds: Int = 400,
        blinkOffMilliseconds: Int = 400,
        turnOffLEDsOnQuitOrSleep: Bool = true
    ) {
        self.policy = policy
        self.blinkOnActiveMacro = blinkOnActiveMacro
        self.blinkOnMilliseconds = blinkOnMilliseconds
        self.blinkOffMilliseconds = blinkOffMilliseconds
        self.turnOffLEDsOnQuitOrSleep = turnOffLEDsOnQuitOrSleep
    }

    /// The documented defaults (`docs/profile-schema.md` Section 3.2).
    public static let `default` = LEDSettings()

    /// Quantizes a blink phase duration to hardware units (~13.6 ms each), clamped to `1...255`.
    /// Never returns `0` (the HID Null State).
    public static func blinkTimingUnits(milliseconds: Int) -> UInt8 {
        let units = Int((Double(milliseconds) / HardwareConstants.blinkTimingUnitMilliseconds).rounded())
        return UInt8(min(max(units, 1), 255))
    }

    /// The Feature Report ID `2` for this cadence.
    public var blinkTimingReport: BlinkTimingReport {
        let onTime = Self.blinkTimingUnits(milliseconds: blinkOnMilliseconds)
        let offTime = Self.blinkTimingUnits(milliseconds: blinkOffMilliseconds)
        do {
            return try BlinkTimingReport(onTime: onTime, offTime: offTime)
        } catch {
            // Unreachable: quantized units are always within `HardwareConstants.blinkTimingRange`.
            preconditionFailure("Quantized blink timing out of range: \(error)")
        }
    }

    private enum CodingKeys: String, CodingKey {
        case policy, blinkOnActiveMacro, blinkOnMilliseconds, blinkOffMilliseconds, turnOffLEDsOnQuitOrSleep
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        policy = try container.decode(LEDPolicy.self, forKey: .policy)
        blinkOnActiveMacro = try container.decode(Bool.self, forKey: .blinkOnActiveMacro)
        blinkOnMilliseconds = try container.decode(Int.self, forKey: .blinkOnMilliseconds)
        blinkOffMilliseconds = try container.decode(Int.self, forKey: .blinkOffMilliseconds)
        turnOffLEDsOnQuitOrSleep = try container.decode(Bool.self, forKey: .turnOffLEDsOnQuitOrSleep)
        try validate(at: decoder.validationPath)
    }

    /// Validates Section 4 invariant 4.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try Validate.range(
            blinkOnMilliseconds, ProfileSchema.blinkMillisecondsRange, path.appending("blinkOnMilliseconds"))
        try Validate.range(
            blinkOffMilliseconds, ProfileSchema.blinkMillisecondsRange, path.appending("blinkOffMilliseconds")
        )
    }
}

/// What the physical `REC` button does (ADR-0001).
public enum RecButtonMode: String, CaseIterable, Codable, Hashable, Sendable {
    /// `REC` is a regular programmable button (MVP v1.0 mode).
    case regularButton
    /// `REC` starts on-the-fly macro recording (Stage 6 default).
    case macroRecorder
}

/// How delays between captured keystrokes are recorded during on-the-fly `REC` macro recording (Stage 6).
public enum MacroRecordingDelayMode: String, CaseIterable, Codable, Hashable, Sendable {
    /// Records the actual elapsed time between key events (clamped to `ProfileSchema.macroDelayMillisecondsRange`).
    case realTime
    /// Inserts `MacroRecordingSettings.fixedDelayMilliseconds` between key events (`0` omits delay steps).
    case fixed
}

/// Settings for on-the-fly macro recording triggered by the physical `REC` button (Stage 6).
public struct MacroRecordingSettings: Codable, Hashable, Sendable {
    /// Whether recorded macros preserve real-time keystroke timing or use a fixed delay.
    public var delayMode: MacroRecordingDelayMode
    /// Delay inserted between key events in `.fixed` mode (`0...5_000` ms, default `30`).
    public var fixedDelayMilliseconds: Int
    /// Pressing `Escape` (without modifiers) while recording cancels cleanly without saving (default `true`).
    public var cancelOnEscape: Bool
    /// Inactivity timeout in seconds before awaiting-target or recording cancels automatically (`5...300`, default `30`).
    public var timeoutSeconds: Int

    public init(
        delayMode: MacroRecordingDelayMode = .realTime,
        fixedDelayMilliseconds: Int = 30,
        cancelOnEscape: Bool = true,
        timeoutSeconds: Int = 30
    ) {
        self.delayMode = delayMode
        self.fixedDelayMilliseconds = fixedDelayMilliseconds
        self.cancelOnEscape = cancelOnEscape
        self.timeoutSeconds = timeoutSeconds
    }

    /// The documented defaults for Stage 6 on-the-fly recording.
    public static let `default` = MacroRecordingSettings()

    private enum CodingKeys: String, CodingKey {
        case delayMode, fixedDelayMilliseconds, cancelOnEscape, timeoutSeconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        delayMode = try container.decode(MacroRecordingDelayMode.self, forKey: .delayMode)
        fixedDelayMilliseconds = try container.decode(Int.self, forKey: .fixedDelayMilliseconds)
        cancelOnEscape = try container.decode(Bool.self, forKey: .cancelOnEscape)
        timeoutSeconds = try container.decode(Int.self, forKey: .timeoutSeconds)
        try validate(at: decoder.validationPath)
    }

    /// Validates `fixedDelayMilliseconds` (`0...5_000`) and `timeoutSeconds` (`5...300`).
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try Validate.range(
            fixedDelayMilliseconds,
            ProfileSchema.macroRecordingFixedDelayRange,
            path.appending("fixedDelayMilliseconds")
        )
        try Validate.range(
            timeoutSeconds,
            ProfileSchema.macroRecordingTimeoutSecondsRange,
            path.appending("timeoutSeconds")
        )
    }
}

extension HIDOpenMode: Codable {}

/// Global app settings stored in `settings.json`.
public struct AppSettings: Codable, Hashable, Sendable {
    /// Must equal `ProfileSchema.currentVersion`.
    public var schemaVersion: Int
    public var defaultProfileID: UUID?
    public var hidOpenMode: HIDOpenMode
    public var recButtonMode: RecButtonMode
    public var showAdvancedMultiShiftLayers: Bool
    public var ignoreSelfAppForAutoSwitch: Bool
    public var launchAtLogin: Bool
    /// Inherited by profiles without a `tuningOverride`.
    public var globalTuning: HardwareTuning
    public var ledSettings: LEDSettings
    /// Settings for Stage 6 on-the-fly `REC` macro recording (optional in legacy schema v1 files).
    public var macroRecordingSettings: MacroRecordingSettings

    public init(
        schemaVersion: Int = ProfileSchema.currentVersion,
        defaultProfileID: UUID? = nil,
        hidOpenMode: HIDOpenMode = .shared,
        recButtonMode: RecButtonMode = .macroRecorder,
        showAdvancedMultiShiftLayers: Bool = false,
        ignoreSelfAppForAutoSwitch: Bool = true,
        launchAtLogin: Bool = false,
        globalTuning: HardwareTuning = .default,
        ledSettings: LEDSettings = .default,
        macroRecordingSettings: MacroRecordingSettings = .default
    ) {
        self.schemaVersion = schemaVersion
        self.defaultProfileID = defaultProfileID
        self.hidOpenMode = hidOpenMode
        self.recButtonMode = recButtonMode
        self.showAdvancedMultiShiftLayers = showAdvancedMultiShiftLayers
        self.ignoreSelfAppForAutoSwitch = ignoreSelfAppForAutoSwitch
        self.launchAtLogin = launchAtLogin
        self.globalTuning = globalTuning
        self.ledSettings = ledSettings
        self.macroRecordingSettings = macroRecordingSettings
    }

    /// The documented defaults (`docs/profile-schema.md` Section 3.3).
    public static let `default` = AppSettings()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, defaultProfileID, hidOpenMode, recButtonMode, showAdvancedMultiShiftLayers
        case ignoreSelfAppForAutoSwitch, launchAtLogin, globalTuning, ledSettings, macroRecordingSettings
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Check the version first so files from a newer build fail with a typed error.
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        try ProfileSchema.checkVersion(schemaVersion)
        defaultProfileID = try container.decodeIfPresent(UUID.self, forKey: .defaultProfileID)
        hidOpenMode = try container.decode(HIDOpenMode.self, forKey: .hidOpenMode)
        recButtonMode = try container.decode(RecButtonMode.self, forKey: .recButtonMode)
        showAdvancedMultiShiftLayers = try container.decode(Bool.self, forKey: .showAdvancedMultiShiftLayers)
        ignoreSelfAppForAutoSwitch = try container.decode(Bool.self, forKey: .ignoreSelfAppForAutoSwitch)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        globalTuning = try container.decode(HardwareTuning.self, forKey: .globalTuning)
        ledSettings = try container.decode(LEDSettings.self, forKey: .ledSettings)
        // Backwards compatible with MVP v1.0 `settings.json` files that predate Stage 6.
        macroRecordingSettings =
            try container.decodeIfPresent(
                MacroRecordingSettings.self, forKey: .macroRecordingSettings
            ) ?? .default
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(defaultProfileID, forKey: .defaultProfileID)
        try container.encode(hidOpenMode, forKey: .hidOpenMode)
        try container.encode(recButtonMode, forKey: .recButtonMode)
        try container.encode(showAdvancedMultiShiftLayers, forKey: .showAdvancedMultiShiftLayers)
        try container.encode(ignoreSelfAppForAutoSwitch, forKey: .ignoreSelfAppForAutoSwitch)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(globalTuning, forKey: .globalTuning)
        try container.encode(ledSettings, forKey: .ledSettings)
        try container.encode(macroRecordingSettings, forKey: .macroRecordingSettings)
    }

    /// Validates every Section 4 invariant that applies to settings.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try ProfileSchema.checkVersion(schemaVersion)
        try globalTuning.validate(at: path.appending("globalTuning"))
        try ledSettings.validate(at: path.appending("ledSettings"))
        try macroRecordingSettings.validate(at: path.appending("macroRecordingSettings"))
    }
}

extension ProfileSchema {
    /// Throws `ProfileStoreError.unsupportedSchemaVersion` unless `version == currentVersion`.
    public static func checkVersion(_ version: Int) throws(ProfileStoreError) {
        guard version == currentVersion else {
            throw .unsupportedSchemaVersion(found: version, supported: currentVersion)
        }
    }
}
