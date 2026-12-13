import Testing

@testable import SWSCKit

/// Frames captured verbatim with `swsc-probe` from a real Strategic Commander
/// (USB `045e:0033`, version `0x0051`, macOS 27.2.1 on Apple Silicon).
///
/// Unlike the synthetic fixtures in `Fixtures.swift`, every byte vector below was printed by the
/// physical device. See `docs/mssc-hardware-reference.md`, Section 6, for how they were recorded.
/// Unless noted otherwise, the profile switch was in physical position `1` (raw value `3`).
enum CapturedFrames {
    /// Puck at rest, no buttons, profile switch in physical position `1`.
    static let center: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30]

    /// Feature Report ID `1` read back with `GetReport` (all LEDs off).
    static let ledAllOff: [UInt8] = [0x01, 0x00, 0x00]
    /// Feature Report ID `1` written to slot `0` (Button 1) with value `1`: `kIOReturnSuccess`, LED on.
    static let ledSlot0On: [UInt8] = [0x01, 0x01, 0x00]
    /// Feature Report ID `1` written to slot `0` with value `2`: `kIOReturnSuccess`, LED fast blink.
    static let ledSlot0FastBlink: [UInt8] = [0x01, 0x02, 0x00]
    /// Feature Report ID `1` written to slot `0` with value `3`: rejected with
    /// `kUSBHostReturnPipeStalled` (`0xe0005000`); the previous LED state was kept.
    static let ledSlot0Rejected: [UInt8] = [0x01, 0x03, 0x00]

    /// Feature Report ID `2` read back with `GetReport` after `blink --on 100 --off 100`.
    static let blink100By100: [UInt8] = [0x02, 0x64, 0x64]
}

@Suite("Captured hardware frames: Input Report ID 1")
struct CapturedInputReportTests {
    struct AxisFrame: Sendable, CustomTestStringConvertible {
        let name: String
        let bytes: [UInt8]
        let x: Int16
        let y: Int16
        let rz: Int16
        var testDescription: String { name }
    }

    static let axisFrames: [AxisFrame] = [
        AxisFrame(name: "X left", bytes: [0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x30], x: -512, y: 0, rz: 0),
        AxisFrame(name: "X right", bytes: [0x01, 0xFF, 0x01, 0x00, 0x00, 0x00, 0x30], x: 511, y: 0, rz: 0),
        AxisFrame(name: "Y forward", bytes: [0x01, 0x00, 0x00, 0x08, 0x00, 0x00, 0x30], x: 0, y: -512, rz: 0),
        AxisFrame(name: "Y back", bytes: [0x01, 0x00, 0xFC, 0x07, 0x00, 0x00, 0x30], x: 0, y: 511, rz: 0),
        AxisFrame(
            name: "Rz counter-clockwise", bytes: [0x01, 0x00, 0x00, 0x00, 0x20, 0x00, 0x30], x: 0, y: 0, rz: -512),
        AxisFrame(name: "Rz clockwise", bytes: [0x01, 0x00, 0x00, 0xF0, 0x1F, 0x00, 0x30], x: 0, y: 0, rz: 511),
    ]

    struct ButtonFrame: Sendable, CustomTestStringConvertible {
        let button: Int
        let control: String
        let bytes: [UInt8]
        /// Incidental puck movement captured in the same frame.
        var x: Int16 = 0
        var testDescription: String { "HID Button \(button) (\(control))" }
    }

    static let buttonFrames: [ButtonFrame] = [
        ButtonFrame(button: 1, control: "Button 1", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x01, 0x30]),
        ButtonFrame(button: 2, control: "Button 2", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x02, 0x30]),
        ButtonFrame(button: 3, control: "Button 3", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x04, 0x30]),
        ButtonFrame(button: 4, control: "Button 4", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x08, 0x30]),
        ButtonFrame(button: 5, control: "Button 5", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x10, 0x30]),
        ButtonFrame(button: 6, control: "Button 6", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x20, 0x30]),
        ButtonFrame(button: 7, control: "Zoom +", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x40, 0x30]),
        ButtonFrame(button: 8, control: "Zoom -", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x80, 0x30]),
        ButtonFrame(button: 9, control: "Shift 1", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x31]),
        ButtonFrame(button: 10, control: "Shift 2", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x32]),
        // The thumb nudged the puck to X = -242 while pressing Shift 3.
        ButtonFrame(button: 11, control: "Shift 3", bytes: [0x01, 0x0E, 0x03, 0x00, 0x00, 0x00, 0x34], x: -242),
        ButtonFrame(button: 12, control: "REC", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x38]),
    ]

    struct ProfileFrame: Sendable, CustomTestStringConvertible {
        let physicalPosition: UInt8
        let rawValue: UInt8
        let bytes: [UInt8]
        var testDescription: String { "switch position \(physicalPosition) -> raw \(rawValue)" }
    }

    static let profileFrames: [ProfileFrame] = [
        ProfileFrame(physicalPosition: 1, rawValue: 3, bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30]),
        ProfileFrame(physicalPosition: 2, rawValue: 2, bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20]),
        ProfileFrame(physicalPosition: 3, rawValue: 1, bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10]),
    ]

    @Test func restingCenter() throws {
        let report = try InputReport(bytes: CapturedFrames.center)
        #expect(report.x == 0)
        #expect(report.y == 0)
        #expect(report.rz == 0)
        #expect(report.buttonMask == 0)
        #expect(report.profileSwitch == 3)
        #expect(report.physicalProfilePosition == 1)
        #expect(report.rawBytes == CapturedFrames.center)
        #expect(InputReportFixture.bytes(profile: 3) == CapturedFrames.center)
    }

    @Test(arguments: axisFrames)
    func axisExtremes(_ frame: AxisFrame) throws {
        let report = try InputReport(bytes: frame.bytes)
        #expect(report.x == frame.x)
        #expect(report.y == frame.y)
        #expect(report.rz == frame.rz)
        #expect(report.buttonMask == 0)
        #expect(report.physicalProfilePosition == 1)
        // The synthetic fixture encoder must reproduce the real frame byte for byte.
        #expect(
            InputReportFixture.bytes(x: Int(frame.x), y: Int(frame.y), rz: Int(frame.rz), profile: 3) == frame.bytes)
    }

    @Test(arguments: buttonFrames)
    func buttons(_ frame: ButtonFrame) throws {
        let report = try InputReport(bytes: frame.bytes)
        let mask = UInt16(1) << UInt16(frame.button - 1)
        #expect(report.buttonMask == mask)
        #expect(report.pressedButtons == [frame.button])
        #expect(HardwareConstants.buttonNames[frame.button - 1] == frame.control)
        #expect(report.x == frame.x)
        #expect(report.y == 0)
        #expect(report.rz == 0)
        #expect(report.profileSwitch == 3)
        #expect(report.physicalProfilePosition == 1)
        #expect(InputReportFixture.bytes(x: Int(frame.x), buttonMask: mask, profile: 3) == frame.bytes)
    }

    @Test(arguments: profileFrames)
    func profileSwitchIsInvertedOnTheWire(_ frame: ProfileFrame) throws {
        let report = try InputReport(bytes: frame.bytes)
        #expect(report.profileSwitch == frame.rawValue)
        #expect(report.hasValidProfileSwitch)
        #expect(report.physicalProfilePosition == frame.physicalPosition)
        #expect(report.summary().hasSuffix("profile: \(frame.rawValue) (switch \(frame.physicalPosition))"))
        #expect(InputReportFixture.bytes(profile: frame.rawValue) == frame.bytes)
    }

    @Test func nullProfileValueHasNoPhysicalPosition() throws {
        let report = try InputReport(bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(report.physicalProfilePosition == nil)
        #expect(report.summary().hasSuffix("profile: 0 (unexpected)"))
    }
}

@Suite("Captured hardware frames: Feature Reports")
struct CapturedFeatureReportTests {
    @Test func ledAllOff() throws {
        let report = try LEDStateReport(bytes: CapturedFrames.ledAllOff)
        #expect(report == .allOff)
        #expect(LEDStateReport.allOff.bytes == CapturedFrames.ledAllOff)
        #expect(!report.containsFirmwareRejectedValue)
        #expect(report.slotValuesDescription == "slot values (0-5 buttons 1-6, 6 REC): 0 0 0 0 0 0 0")
    }

    @Test(
        arguments: [(UInt8(1), CapturedFrames.ledSlot0On), (UInt8(2), CapturedFrames.ledSlot0FastBlink)]
            as [(UInt8, [UInt8])])
    func acceptedButton1Values(_ value: UInt8, _ bytes: [UInt8]) throws {
        let encoded = try LEDStateReport().settingValue(value, at: 0)
        #expect(encoded.bytes == bytes)
        let decoded = try LEDStateReport(bytes: bytes)
        #expect(decoded.slotValues == [value, 0, 0, 0, 0, 0, 0])
        #expect(HardwareConstants.ledFirmwareValueRange.contains(value))
        #expect(!decoded.containsFirmwareRejectedValue)
    }

    @Test func value3IsEncodableButRejectedByFirmware() throws {
        let encoded = try LEDStateReport().settingValue(3, at: 0)
        #expect(encoded.bytes == CapturedFrames.ledSlot0Rejected)
        #expect(encoded.containsFirmwareRejectedValue)
        #expect(try LEDStateReport(bytes: CapturedFrames.ledSlot0Rejected).slotValues == [3, 0, 0, 0, 0, 0, 0])
        #expect(!HardwareConstants.ledFirmwareValueRange.contains(3))
    }

    @Test func blinkTiming100By100() throws {
        let report = try BlinkTimingReport(bytes: CapturedFrames.blink100By100)
        #expect(report.onTime == 100)
        #expect(report.offTime == 100)
        #expect(try BlinkTimingReport(onTime: 100, offTime: 100).bytes == CapturedFrames.blink100By100)
        // Measured: ~1358 ms per phase at 100 units (~13.6 ms/unit).
        #expect(abs(report.approximateOnMilliseconds - 1358) < 5)
        #expect(abs(report.approximateOffMilliseconds - 1358) < 5)
        #expect(report.timingDescription == "on time 100 (~1360 ms), off time 100 (~1360 ms)")
    }

    @Test func blinkTimingRangeSpan() throws {
        #expect(try BlinkTimingReport(onTime: 1, offTime: 255).approximateOnMilliseconds == 13.6)
        #expect(abs(try BlinkTimingReport(onTime: 1, offTime: 255).approximateOffMilliseconds - 3468) < 0.001)
    }

    @Test func pipeStalledIsRecognized() throws {
        let stalled = IOReturnCode(rawValue: Int32(bitPattern: 0xE000_5000))
        #expect(stalled == .pipeStalled)
        #expect(stalled.name == "kUSBHostReturnPipeStalled")
        #expect(stalled.description == "kUSBHostReturnPipeStalled (0xe0005000)")
        #expect(ProbeExitCode(code: .pipeStalled) == .ioError)

        let guidance = try #require(HIDTransportError.guidance(for: .pipeStalled))
        #expect(guidance.contains("USB STALL"))
        #expect(guidance.contains("LED slot value 3"))

        let error = HIDTransportError.reportTransferFailed(
            operation: "SetReport", kind: .feature, reportID: 1, code: .pipeStalled
        )
        #expect(error.description.contains("kUSBHostReturnPipeStalled (0xe0005000)"))
        #expect(error.description.contains("USB STALL"))
    }
}
