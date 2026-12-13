// `HardwareTuningEdits` clamps and `HardwareSettingsFormatting` labels. Every edited tuning must still pass
// `HardwareTuning.validate()`, so the Hardware & LEDs views can never save a schema-invalid value.

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

@Suite("HardwareTuningEdits")
struct HardwareTuningEditsTests {
    private let defaults = HardwareTuning.default

    @Test("The documented defaults are what the edits start from")
    func documentedDefaults() {
        #expect(defaults.xyDiscreteEngage == 260)
        #expect(defaults.xyDiscreteRelease == 180)
        #expect(defaults.rzDiscreteEngage == 300)
        #expect(defaults.rzDiscreteRelease == 200)
        #expect(defaults.xyContinuousDeadzone == 120)
        #expect(defaults.rzContinuousDeadzone == 220)
        #expect(defaults.shiftTransitionPuckSuppressionMs == 0)
        #expect(defaults.shiftDebounce == .shiftDefault)
        #expect(defaults.buttonDebounceOverrides.isEmpty)
    }

    @Test("clamp pins a value to a closed range")
    func clamp() {
        #expect(HardwareTuningEdits.clamp(-5, to: 0...10) == 0)
        #expect(HardwareTuningEdits.clamp(5, to: 0...10) == 5)
        #expect(HardwareTuningEdits.clamp(50, to: 0...10) == 10)
    }

    @Test("XY engage is clamped to 20...500 and pulls the release below it")
    func xyEngage() throws {
        let low = HardwareTuningEdits.settingXYDiscreteEngage(1, in: defaults)
        #expect(low.xyDiscreteEngage == 20)
        #expect(low.xyDiscreteRelease == 19)
        let high = HardwareTuningEdits.settingXYDiscreteEngage(9_999, in: defaults)
        #expect(high.xyDiscreteEngage == 500)
        #expect(high.xyDiscreteRelease == 180)
        let middle = HardwareTuningEdits.settingXYDiscreteEngage(150, in: defaults)
        #expect(middle.xyDiscreteEngage == 150)
        #expect(middle.xyDiscreteRelease == 149)
        for tuning in [low, high, middle] {
            try tuning.validate()
        }
    }

    @Test("XY release is clamped to 10...(engage - 1)")
    func xyRelease() throws {
        #expect(HardwareTuningEdits.settingXYDiscreteRelease(0, in: defaults).xyDiscreteRelease == 10)
        #expect(HardwareTuningEdits.settingXYDiscreteRelease(500, in: defaults).xyDiscreteRelease == 259)
        let edited = HardwareTuningEdits.settingXYDiscreteRelease(100, in: defaults)
        #expect(edited.xyDiscreteRelease == 100)
        #expect(edited.xyDiscreteEngage == 260)
        try edited.validate()
    }

    @Test("Rz engage is clamped to 20...500 and pulls the release below it")
    func rzEngage() throws {
        let low = HardwareTuningEdits.settingRZDiscreteEngage(0, in: defaults)
        #expect(low.rzDiscreteEngage == 20)
        #expect(low.rzDiscreteRelease == 19)
        let high = HardwareTuningEdits.settingRZDiscreteEngage(600, in: defaults)
        #expect(high.rzDiscreteEngage == 500)
        #expect(high.rzDiscreteRelease == 200)
        try low.validate()
        try high.validate()
    }

    @Test("Rz release is clamped to 10...(engage - 1)")
    func rzRelease() throws {
        #expect(HardwareTuningEdits.settingRZDiscreteRelease(-1, in: defaults).rzDiscreteRelease == 10)
        #expect(HardwareTuningEdits.settingRZDiscreteRelease(1_000, in: defaults).rzDiscreteRelease == 299)
        let edited = HardwareTuningEdits.settingRZDiscreteRelease(150, in: defaults)
        #expect(edited.rzDiscreteRelease == 150)
        try edited.validate()
    }

    @Test("Continuous deadzones are clamped to 10...450")
    func deadzones() throws {
        #expect(HardwareTuningEdits.settingXYContinuousDeadzone(0, in: defaults).xyContinuousDeadzone == 10)
        #expect(HardwareTuningEdits.settingXYContinuousDeadzone(999, in: defaults).xyContinuousDeadzone == 450)
        #expect(HardwareTuningEdits.settingXYContinuousDeadzone(77, in: defaults).xyContinuousDeadzone == 77)
        #expect(HardwareTuningEdits.settingRZContinuousDeadzone(0, in: defaults).rzContinuousDeadzone == 10)
        #expect(HardwareTuningEdits.settingRZContinuousDeadzone(999, in: defaults).rzContinuousDeadzone == 450)
        #expect(HardwareTuningEdits.settingRZContinuousDeadzone(300, in: defaults).rzContinuousDeadzone == 300)
        try HardwareTuningEdits.settingRZContinuousDeadzone(999, in: defaults).validate()
    }

    @Test("Shift suppression is clamped to 0...300 ms")
    func shiftSuppression() throws {
        #expect(HardwareTuningEdits.settingShiftSuppressionMs(-10, in: defaults).shiftTransitionPuckSuppressionMs == 0)
        #expect(
            HardwareTuningEdits.settingShiftSuppressionMs(301, in: defaults).shiftTransitionPuckSuppressionMs == 300)
        #expect(HardwareTuningEdits.settingShiftSuppressionMs(45, in: defaults).shiftTransitionPuckSuppressionMs == 45)
        try HardwareTuningEdits.settingShiftSuppressionMs(301, in: defaults).validate()
    }

    @Test("Shift debounce fields are clamped to 0...150 ms")
    func shiftDebounce() throws {
        let edited = HardwareTuningEdits.settingShiftDebounce(pressMs: -1, releaseMs: 200, in: defaults)
        #expect(edited.shiftDebounce == DebounceConfig(pressMs: 0, releaseMs: 150))
        let kept = HardwareTuningEdits.settingShiftDebounce(pressMs: 12, releaseMs: 34, in: defaults)
        #expect(kept.shiftDebounce == DebounceConfig(pressMs: 12, releaseMs: 34))
        try edited.validate()
    }

    @Test("Per-button overrides are clamped, replaced, and removed")
    func buttonOverrides() throws {
        let added = HardwareTuningEdits.settingButtonOverride(
            DebounceConfig(pressMs: 500, releaseMs: -3), for: .button2, in: defaults)
        #expect(added.buttonDebounceOverrides == [.button2: DebounceConfig(pressMs: 150, releaseMs: 0)])
        try added.validate()

        let replaced = HardwareTuningEdits.settingButtonOverride(
            DebounceConfig(pressMs: 5, releaseMs: 25), for: .button2, in: added)
        #expect(replaced.buttonDebounceOverrides[.button2] == DebounceConfig(pressMs: 5, releaseMs: 25))

        let removed = HardwareTuningEdits.removingButtonOverride(for: .button2, in: replaced)
        #expect(removed.buttonDebounceOverrides.isEmpty)
        #expect(HardwareTuningEdits.removingButtonOverride(for: .rec, in: defaults) == defaults)
    }

    @Test("Suggested overrides start from the Shift debounce for Shift buttons, else 0/20 ms")
    func suggestedOverride() {
        var tuning = defaults
        tuning.shiftDebounce = DebounceConfig(pressMs: 7, releaseMs: 40)
        for shift in [PhysicalButton.shift1, .shift2, .shift3] {
            #expect(HardwareTuningEdits.suggestedOverride(for: shift, in: tuning) == tuning.shiftDebounce)
        }
        #expect(
            HardwareTuningEdits.suggestedOverride(for: .button1, in: tuning)
                == DebounceConfig(pressMs: 0, releaseMs: 20)
        )
        #expect(
            HardwareTuningEdits.suggestedOverride(for: .rec, in: tuning) == DebounceConfig(pressMs: 0, releaseMs: 20))
    }

    @Test("The tuning scope distinguishes global from a profile override")
    func scope() {
        #expect(HardwareTuningScope.global != .profile(CoreFixtures.alphaID))
        #expect(HardwareTuningScope.profile(CoreFixtures.alphaID) == .profile(CoreFixtures.alphaID))
        #expect(Set([HardwareTuningScope.global, .global, .profile(CoreFixtures.betaID)]).count == 2)
    }
}

@Suite("HardwareSettingsFormatting")
struct HardwareSettingsFormattingTests {
    @Test("Blink phases are clamped to 14...3468 ms and quantized to ~13.6 ms units")
    func blinkPhases() {
        #expect(HardwareSettingsFormatting.clampedBlinkMilliseconds(0) == 14)
        #expect(HardwareSettingsFormatting.clampedBlinkMilliseconds(400) == 400)
        #expect(HardwareSettingsFormatting.clampedBlinkMilliseconds(10_000) == 3468)

        let minimum = HardwareSettingsFormatting.quantizedBlinkPhase(milliseconds: 0)
        #expect(minimum.units == 1)
        #expect(minimum.approximateMs == 14)
        let maximum = HardwareSettingsFormatting.quantizedBlinkPhase(milliseconds: 99_999)
        #expect(maximum.units == 255)
        #expect(maximum.approximateMs == 3468)
        let typical = HardwareSettingsFormatting.quantizedBlinkPhase(milliseconds: 408)
        #expect(typical.units == 30)
        #expect(typical.approximateMs == 408)

        #expect(HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: 408) == "~408 ms (unit 30)")
        #expect(HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: 1) == "~14 ms (unit 1)")
    }

    @Test("The blink cycle summary adds both phases")
    func blinkCycle() {
        #expect(
            HardwareSettingsFormatting.blinkCycleSummary(onMilliseconds: 408, offMilliseconds: 408)
                == "~816 ms cycle (~1.23 Hz)"
        )
        #expect(
            HardwareSettingsFormatting.blinkCycleSummary(onMilliseconds: 0, offMilliseconds: 0)
                == "~27 ms cycle (~36.76 Hz)"
        )
    }

    @Test("LED policies, open modes, and response curves have titles and descriptions")
    func titlesAndDescriptions() {
        #expect(
            [LEDPolicy.mappedIndicators, .alwaysOff, .alwaysSolid].map(HardwareSettingsFormatting.policyTitle)
                == ["Mapped indicators", "Always off", "Always solid"]
        )
        #expect(HardwareSettingsFormatting.policyDescription(.mappedIndicators).hasPrefix("Amber LEDs 1–6 light solid"))
        #expect(HardwareSettingsFormatting.policyDescription(.alwaysOff).hasPrefix("Keep amber button LEDs off"))
        #expect(HardwareSettingsFormatting.policyDescription(.alwaysSolid).hasPrefix("Keep all six amber button LEDs"))

        #expect(HardwareSettingsFormatting.openModeTitle(.shared) == "Shared (Recommended)")
        #expect(HardwareSettingsFormatting.openModeTitle(.seize) == "Exclusive (Seize)")
        #expect(HardwareSettingsFormatting.openModeDescription(.shared).hasPrefix("Uses kIOHIDOptionsTypeNone."))
        #expect(HardwareSettingsFormatting.openModeDescription(.seize).hasPrefix("Uses kIOHIDOptionsTypeSeizeDevice."))

        #expect(
            [ResponseCurve.linear, .quadratic, .cubic].map(HardwareSettingsFormatting.responseCurveTitle)
                == ["Linear", "Quadratic", "Cubic"]
        )
        let curveDescriptions = [ResponseCurve.linear, .quadratic, .cubic].map(
            HardwareSettingsFormatting.responseCurveDescription)
        #expect(Set(curveDescriptions).count == 3)
        #expect(curveDescriptions[0] == "Direct 1:1 scaling outside the deadzone.")
    }

    @Test("LED reports list every slot, including raw firmware values")
    func describeLEDs() {
        #expect(
            HardwareSettingsFormatting.describeLEDs(.allOff)
                == "B1: Off, B2: Off, B3: Off, B4: Off, B5: Off, B6: Off · REC: Off"
        )
        // Slot 0 = 3 (a firmware-rejected value the probe may send), slot 1 = on, slot 2 = blink, REC = blink.
        let report = LEDStateReport(payload: 0b10_0000_0010_0111)
        #expect(
            HardwareSettingsFormatting.describeLEDs(report)
                == "B1: Raw 3, B2: On, B3: Blink, B4: Off, B5: Off, B6: Off · REC: Blink"
        )
    }

    @Test("Every device session warning has a readable description")
    func describeWarnings() throws {
        let report = LEDPolicyEvaluator.report(from: [.solid])
        let timing = try BlinkTimingReport(onTime: 3, offTime: 4)
        let cases: [(DeviceSessionWarning, String)] = [
            (.initialStateUnavailable(.connectionClosed), "Initial controller state read failed ("),
            (
                .initialStateUndecodable(.invalidLength(expected: 7, actual: 1)),
                "Initial controller state report could not be decoded ("
            ),
            (
                .reportWriteFailed(reportID: 2, code: .pipeStalled),
                "Feature Report ID 2 write failed (\(IOReturnCode.pipeStalled))"
            ),
            (.ledStateRejected(report), "Blocked an invalid LED state report (\(report.slotValuesDescription))."),
            (.blinkTimingRejected(timing), "Blocked an invalid blink timing report (on=3, off=4)."),
            (.inputReportDropped(.transportError(.pipeStalled)), "Dropped an invalid input report event ("),
        ]
        for (warning, prefix) in cases {
            #expect(HardwareSettingsFormatting.describeWarning(warning).hasPrefix(prefix))
        }
    }

    @Test("Device metadata rows show defaults and hex IDs, then optional rows when known")
    func deviceMetadata() {
        let minimal = HardwareSettingsFormatting.deviceMetadataRows(HIDDeviceInfo())
        #expect(
            minimal.map(\.label) == [
                "Product", "Manufacturer", "Vendor : Product ID", "Transport", "Firmware Version", "Location ID",
            ])
        #expect(
            minimal.map(\.value) == [
                "Microsoft SideWinder Strategic Commander", "n/a", "n/a : n/a", "n/a", "n/a", "n/a",
            ])

        let full = HardwareSettingsFormatting.deviceMetadataRows(
            HIDDeviceInfo(
                vendorID: 0x045E,
                productID: 0x0033,
                versionNumber: 0x0100,
                manufacturer: "Microsoft",
                product: "SideWinder Strategic Commander",
                serialNumber: "SN1",
                transport: "USB",
                locationID: 0x0014_0001,
                maxInputReportSize: 7,
                maxFeatureReportSize: 3,
                reportIntervalMicroseconds: 8_000,
                openedByEventSystem: true
            )
        )
        let rows = Dictionary(uniqueKeysWithValues: full.map { ($0.label, $0.value) })
        #expect(full.count == 10)
        #expect(rows["Product"] == "SideWinder Strategic Commander")
        #expect(rows["Manufacturer"] == "Microsoft")
        #expect(rows["Vendor : Product ID"] == "0x045e : 0x0033")
        #expect(rows["Transport"] == "USB")
        #expect(rows["Firmware Version"] == "0x0100")
        #expect(rows["Location ID"] == "0x00140001")
        #expect(rows["Serial Number"] == "SN1")
        #expect(rows["Max Report Sizes"] == "Input 7 B · Feature 3 B")
        #expect(rows["Report Interval"] == "8000 µs (125 Hz)")
        #expect(rows["Opened by Event System"] == "Yes")

        let odd = HardwareSettingsFormatting.deviceMetadataRows(
            HIDDeviceInfo(
                vendorID: -1,
                productID: 0x33,
                versionNumber: -2,
                serialNumber: "",
                locationID: -3,
                maxInputReportSize: 7,
                reportIntervalMicroseconds: 0,
                openedByEventSystem: false
            )
        )
        let oddRows = Dictionary(uniqueKeysWithValues: odd.map { ($0.label, $0.value) })
        #expect(oddRows["Vendor : Product ID"] == "-1 : 0x0033")
        #expect(oddRows["Firmware Version"] == "-2")
        #expect(oddRows["Location ID"] == "-3")
        #expect(oddRows["Serial Number"] == nil)
        #expect(oddRows["Max Report Sizes"] == nil)
        #expect(oddRows["Report Interval"] == "0 µs")
        #expect(oddRows["Opened by Event System"] == "No")
    }
}
