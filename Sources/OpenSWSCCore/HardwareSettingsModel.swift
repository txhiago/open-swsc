// Pure helpers, schema-invariant clamping, and display formatting for the Hardware & LEDs views.
// Lives in `OpenSWSCCore` (no SwiftUI/AppKit), so every clamp and label is unit-tested offline.

import Foundation
import SWSCKit
import SWSCRuntime

/// Whether the Hardware Tuning tab edits global defaults or a specific profile's override.
public enum HardwareTuningScope: Hashable, Sendable {
    case global
    case profile(UUID)
}

/// Pure, schema-valid mutations on `HardwareTuning` so sliders and steppers never produce invalid states.
public enum HardwareTuningEdits {
    /// Clamps `xyDiscreteEngage` to `ProfileSchema.discreteEngageRange` and keeps `xyDiscreteRelease < engage`.
    public static func settingXYDiscreteEngage(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        let engage = clamp(value, to: ProfileSchema.discreteEngageRange)
        copy.xyDiscreteEngage = engage
        copy.xyDiscreteRelease = clamp(copy.xyDiscreteRelease, to: ProfileSchema.discreteReleaseRange(engage: engage))
        return copy
    }

    /// Clamps `xyDiscreteRelease` to `10...(xyDiscreteEngage - 1)`.
    public static func settingXYDiscreteRelease(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.xyDiscreteRelease = clamp(value, to: ProfileSchema.discreteReleaseRange(engage: copy.xyDiscreteEngage))
        return copy
    }

    /// Clamps `rzDiscreteEngage` to `ProfileSchema.discreteEngageRange` and keeps `rzDiscreteRelease < engage`.
    public static func settingRZDiscreteEngage(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        let engage = clamp(value, to: ProfileSchema.discreteEngageRange)
        copy.rzDiscreteEngage = engage
        copy.rzDiscreteRelease = clamp(copy.rzDiscreteRelease, to: ProfileSchema.discreteReleaseRange(engage: engage))
        return copy
    }

    /// Clamps `rzDiscreteRelease` to `10...(rzDiscreteEngage - 1)`.
    public static func settingRZDiscreteRelease(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.rzDiscreteRelease = clamp(value, to: ProfileSchema.discreteReleaseRange(engage: copy.rzDiscreteEngage))
        return copy
    }

    /// Clamps `xyContinuousDeadzone` to `ProfileSchema.continuousDeadzoneRange`.
    public static func settingXYContinuousDeadzone(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.xyContinuousDeadzone = clamp(value, to: ProfileSchema.continuousDeadzoneRange)
        return copy
    }

    /// Clamps `rzContinuousDeadzone` to `ProfileSchema.continuousDeadzoneRange`.
    public static func settingRZContinuousDeadzone(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.rzContinuousDeadzone = clamp(value, to: ProfileSchema.continuousDeadzoneRange)
        return copy
    }

    /// Clamps `shiftTransitionPuckSuppressionMs` to `ProfileSchema.shiftTransitionSuppressionRange`.
    public static func settingShiftSuppressionMs(_ value: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.shiftTransitionPuckSuppressionMs = clamp(value, to: ProfileSchema.shiftTransitionSuppressionRange)
        return copy
    }

    /// Clamps global `shiftDebounce` fields to `ProfileSchema.debounceMillisecondsRange`.
    public static func settingShiftDebounce(pressMs: Int, releaseMs: Int, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.shiftDebounce = DebounceConfig(
            pressMs: clamp(pressMs, to: ProfileSchema.debounceMillisecondsRange),
            releaseMs: clamp(releaseMs, to: ProfileSchema.debounceMillisecondsRange)
        )
        return copy
    }

    /// Sets or updates a clamped per-button debounce override.
    public static func settingButtonOverride(
        _ config: DebounceConfig,
        for button: PhysicalButton,
        in tuning: HardwareTuning
    ) -> HardwareTuning {
        var copy = tuning
        copy.buttonDebounceOverrides[button] = DebounceConfig(
            pressMs: clamp(config.pressMs, to: ProfileSchema.debounceMillisecondsRange),
            releaseMs: clamp(config.releaseMs, to: ProfileSchema.debounceMillisecondsRange)
        )
        return copy
    }

    /// Removes a per-button debounce override, returning `button` to its inherited default.
    public static func removingButtonOverride(for button: PhysicalButton, in tuning: HardwareTuning) -> HardwareTuning {
        var copy = tuning
        copy.buttonDebounceOverrides.removeValue(forKey: button)
        return copy
    }

    /// Default initial debounce values when a user adds a per-button override.
    public static func suggestedOverride(for button: PhysicalButton, in tuning: HardwareTuning) -> DebounceConfig {
        if button.isShift {
            return tuning.shiftDebounce
        }
        return DebounceConfig(pressMs: 0, releaseMs: 20)
    }

    public static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Formatting helpers for blink timing (`~13.6 ms/unit`), LED reports, device metadata, and warnings.
public enum HardwareSettingsFormatting {
    /// Clamps a blink phase duration to `ProfileSchema.blinkMillisecondsRange` (`14...3468 ms`).
    public static func clampedBlinkMilliseconds(_ value: Int) -> Int {
        HardwareTuningEdits.clamp(value, to: ProfileSchema.blinkMillisecondsRange)
    }

    /// Quantized hardware unit (`1...255`, never `0`) and approximate milliseconds (`~13.6 ms/unit`).
    public static func quantizedBlinkPhase(milliseconds: Int) -> (units: UInt8, approximateMs: Int) {
        let clamped = clampedBlinkMilliseconds(milliseconds)
        let units = LEDSettings.blinkTimingUnits(milliseconds: clamped)
        let approx = Int((Double(units) * HardwareConstants.blinkTimingUnitMilliseconds).rounded())
        return (units, approx)
    }

    /// Example: `"~408 ms (unit 30)"`.
    public static func blinkPhaseLabel(milliseconds: Int) -> String {
        let (units, approx) = quantizedBlinkPhase(milliseconds: milliseconds)
        return "~\(approx) ms (unit \(units))"
    }

    /// Example: `"~816 ms cycle (~1.2 Hz)"`.
    public static func blinkCycleSummary(onMilliseconds: Int, offMilliseconds: Int) -> String {
        let on = quantizedBlinkPhase(milliseconds: onMilliseconds)
        let off = quantizedBlinkPhase(milliseconds: offMilliseconds)
        let totalMs = Double(Int(on.units) + Int(off.units)) * HardwareConstants.blinkTimingUnitMilliseconds
        let totalRounded = Int(totalMs.rounded())
        let hz = totalMs > 0 ? 1000.0 / totalMs : 0
        return String(format: "~%d ms cycle (~%.2f Hz)", totalRounded, hz)
    }

    /// Human-readable label for an `LEDPolicy`.
    public static func policyTitle(_ policy: LEDPolicy) -> String {
        switch policy {
        case .mappedIndicators: "Mapped indicators"
        case .alwaysOff: "Always off"
        case .alwaysSolid: "Always solid"
        }
    }

    public static func policyDescription(_ policy: LEDPolicy) -> String {
        switch policy {
        case .mappedIndicators:
            "Amber LEDs 1–6 light solid when bound on the active layer (classic behavior)."
        case .alwaysOff:
            "Keep amber button LEDs off during normal operation."
        case .alwaysSolid:
            "Keep all six amber button LEDs lit solid whenever the controller is active."
        }
    }

    public static func openModeTitle(_ mode: HIDOpenMode) -> String {
        switch mode {
        case .shared: "Shared (Recommended)"
        case .seize: "Exclusive (Seize)"
        }
    }

    public static func openModeDescription(_ mode: HIDOpenMode) -> String {
        switch mode {
        case .shared:
            "Uses \(mode.ioKitOptionName). Coexists cleanly with macOS and avoids exclusive-access conflicts."
        case .seize:
            "Uses \(mode.ioKitOptionName). Claims exclusive HID access if another game or utility interferes with raw reports."
        }
    }

    public static func responseCurveTitle(_ curve: ResponseCurve) -> String {
        switch curve {
        case .linear: "Linear"
        case .quadratic: "Quadratic"
        case .cubic: "Cubic"
        }
    }

    public static func responseCurveDescription(_ curve: ResponseCurve) -> String {
        switch curve {
        case .linear: "Direct 1:1 scaling outside the deadzone."
        case .quadratic: "Softer precision near center, accelerating smoothly toward the stops."
        case .cubic: "Finest micro-control near center with rapid acceleration at full deflection."
        }
    }

    /// Human-readable summary of all 7 slots of an `LEDStateReport`.
    public static func describeLEDs(_ report: LEDStateReport) -> String {
        func slotName(_ raw: UInt8) -> String {
            switch raw {
            case 0: "Off"
            case 1: "On"
            case 2: "Blink"
            default: "Raw \(raw)"
            }
        }
        let buttons = (0..<6).map { "B\($0 + 1): \(slotName(report.slotValues[$0]))" }.joined(separator: ", ")
        let rec = "REC: \(slotName(report.slotValues[6]))"
        return "\(buttons) · \(rec)"
    }

    /// Human-readable description of a `DeviceSessionWarning`.
    public static func describeWarning(_ warning: DeviceSessionWarning) -> String {
        switch warning {
        case let .initialStateUnavailable(error):
            "Initial controller state read failed (\(error)). Waiting for the next input change."
        case let .initialStateUndecodable(error):
            "Initial controller state report could not be decoded (\(error))."
        case let .reportWriteFailed(reportID, code):
            "Feature Report ID \(reportID) write failed (\(code)). OpenSWSC will retry on the next change."
        case let .ledStateRejected(report):
            "Blocked an invalid LED state report (\(report.slotValuesDescription))."
        case let .blinkTimingRejected(report):
            "Blocked an invalid blink timing report (on=\(report.onTime), off=\(report.offTime))."
        case let .inputReportDropped(outcome):
            "Dropped an invalid input report event (\(outcome))."
        }
    }

    /// Structured metadata rows for a connected `HIDDeviceInfo`.
    public static func deviceMetadataRows(_ info: HIDDeviceInfo) -> [(label: String, value: String)] {
        func hexPair(_ vid: Int?, _ pid: Int?) -> String {
            let v = vid.map { $0 >= 0 ? HexFormatting.prefixed(UInt64($0), minimumDigits: 4) : String($0) } ?? "n/a"
            let p = pid.map { $0 >= 0 ? HexFormatting.prefixed(UInt64($0), minimumDigits: 4) : String($0) } ?? "n/a"
            return "\(v) : \(p)"
        }
        func hex(_ value: Int?, digits: Int = 4) -> String {
            guard let value else { return "n/a" }
            guard value >= 0 else { return String(value) }
            return HexFormatting.prefixed(UInt64(value), minimumDigits: digits)
        }
        var rows: [(String, String)] = [
            ("Product", info.product ?? "Microsoft SideWinder Strategic Commander"),
            ("Manufacturer", info.manufacturer ?? "n/a"),
            ("Vendor : Product ID", hexPair(info.vendorID, info.productID)),
            ("Transport", info.transport ?? "n/a"),
            ("Firmware Version", hex(info.versionNumber)),
            ("Location ID", hex(info.locationID, digits: 8)),
        ]
        if let serial = info.serialNumber, !serial.isEmpty {
            rows.append(("Serial Number", serial))
        }
        if let inputSize = info.maxInputReportSize, let featureSize = info.maxFeatureReportSize {
            rows.append(("Max Report Sizes", "Input \(inputSize) B · Feature \(featureSize) B"))
        }
        if let interval = info.reportIntervalMicroseconds {
            let hz = interval > 0 ? String(format: " (%.0f Hz)", 1_000_000.0 / Double(interval)) : ""
            rows.append(("Report Interval", "\(interval) µs\(hz)"))
        }
        if let eventSystem = info.openedByEventSystem {
            rows.append(("Opened by Event System", eventSystem ? "Yes" : "No"))
        }
        return rows
    }
}
