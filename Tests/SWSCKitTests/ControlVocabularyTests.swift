import Foundation
import Testing

@testable import SWSCKit

@Suite("Control vocabulary: PhysicalButton & MappableButton")
struct PhysicalButtonTests {
    @Test func hidButtonNumbersFollowHardwareOrder() {
        #expect(PhysicalButton.allCases.map(\.hidButtonNumber) == Array(1...12))
        #expect(
            PhysicalButton.allCases.map(\.rawValue) == [
                "button1", "button2", "button3", "button4", "button5", "button6",
                "zoomIn", "zoomOut", "shift1", "shift2", "shift3", "rec",
            ])
        #expect(PhysicalButton.zoomIn.hidButtonNumber == 7)
        #expect(PhysicalButton.zoomOut.hidButtonNumber == 8)
        #expect(PhysicalButton.shift1.hidButtonNumber == 9)
        #expect(PhysicalButton.shift2.hidButtonNumber == 10)
        #expect(PhysicalButton.shift3.hidButtonNumber == 11)
        #expect(PhysicalButton.rec.hidButtonNumber == 12)
    }

    @Test func initFromHIDButtonNumber() {
        for button in PhysicalButton.allCases {
            #expect(PhysicalButton(hidButtonNumber: button.hidButtonNumber) == button)
        }
        #expect(PhysicalButton(hidButtonNumber: 0) == nil)
        #expect(PhysicalButton(hidButtonNumber: 13) == nil)
        #expect(PhysicalButton(hidButtonNumber: -1) == nil)
    }

    @Test func shiftButtons() {
        #expect(PhysicalButton.allCases.filter(\.isShift) == [.shift1, .shift2, .shift3])
        #expect(PhysicalButton.shift1.shiftMaskBit == .shift1)
        #expect(PhysicalButton.shift2.shiftMaskBit == .shift2)
        #expect(PhysicalButton.shift3.shiftMaskBit == .shift3)
        #expect(PhysicalButton.rec.shiftMaskBit == nil)
    }

    @Test func mappableButtonsAreTheNineNonModifiers() {
        #expect(MappableButton.allCases.count == 9)
        #expect(
            MappableButton.allCases.map(\.rawValue) == [
                "button1", "button2", "button3", "button4", "button5", "button6", "zoomIn", "zoomOut", "rec",
            ])
        for button in MappableButton.allCases {
            #expect(button.physicalButton.rawValue == button.rawValue)
            #expect(MappableButton(button.physicalButton) == button)
            #expect(button.physicalButton.mappableButton == button)
            #expect(button.hidButtonNumber == button.physicalButton.hidButtonNumber)
        }
        #expect(MappableButton(.shift1) == nil)
        #expect(MappableButton(.shift2) == nil)
        #expect(MappableButton(.shift3) == nil)
    }

    /// Every captured Stage 2 button frame decodes to exactly its documented `PhysicalButton`.
    @Test(arguments: CapturedInputReportTests.buttonFrames)
    func capturedButtonFrames(_ frame: CapturedInputReportTests.ButtonFrame) throws {
        let report = try InputReport(bytes: frame.bytes)
        let button = try #require(PhysicalButton(hidButtonNumber: frame.button))
        #expect(report.pressedPhysicalButtons == [button])
        #expect(report.isPressed(button))
        #expect(button.displayName == frame.control)
        #expect(button.buttonMaskBit == report.buttonMask)
        for other in PhysicalButton.allCases where other != button {
            #expect(!report.isPressed(other))
        }
        #expect(report.shiftMask == (button.shiftMaskBit ?? .base))
        #expect(report.physicalProfileSwitchPosition == .position1)
    }

    @Test func multipleButtonsAndShiftCombination() throws {
        let mask =
            PhysicalButton.button2.buttonMaskBit | PhysicalButton.shift1.buttonMaskBit
            | PhysicalButton.shift3.buttonMaskBit | PhysicalButton.rec.buttonMaskBit
        let report = try InputReport(bytes: InputReportFixture.bytes(buttonMask: mask, profile: 2))
        #expect(report.pressedPhysicalButtons == [.button2, .shift1, .shift3, .rec])
        #expect(report.shiftMask == [.shift1, .shift3])
        #expect(report.shiftMask.rawValue == 5)
        #expect(report.physicalProfileSwitchPosition == .position2)
    }

    @Test func noButtonsPressed() throws {
        let report = try InputReport(bytes: CapturedFrames.center)
        #expect(report.pressedPhysicalButtons.isEmpty)
        #expect(report.shiftMask == .base)
    }
}

@Suite("Control vocabulary: profile switch, ShiftMask, LayerKey, LEDMode")
struct LayerVocabularyTests {
    @Test(arguments: CapturedInputReportTests.profileFrames)
    func capturedProfileSwitchFrames(_ frame: CapturedInputReportTests.ProfileFrame) throws {
        let report = try InputReport(bytes: frame.bytes)
        let position = try #require(report.physicalProfileSwitchPosition)
        #expect(position.rawValue == Int(frame.physicalPosition))
        // The raw (inverted) wire value never becomes a ProfileSwitchPosition directly.
        if frame.rawValue != frame.physicalPosition {
            #expect(position.rawValue != Int(frame.rawValue))
        }
    }

    @Test func nullProfileSwitchHasNoPosition() throws {
        let report = try InputReport(bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        #expect(report.physicalProfileSwitchPosition == nil)
    }

    @Test func profileSwitchPositionInit() {
        #expect(ProfileSwitchPosition(physicalPosition: 1) == .position1)
        #expect(ProfileSwitchPosition(physicalPosition: 3) == .position3)
        #expect(ProfileSwitchPosition(physicalPosition: 0) == nil)
        #expect(ProfileSwitchPosition(physicalPosition: 4) == nil)
        #expect(ProfileSwitchPosition.position1 < .position2)
    }

    @Test func shiftMaskBitsAndLayers() {
        #expect(ShiftMask.shift1.rawValue == 1)
        #expect(ShiftMask.shift2.rawValue == 2)
        #expect(ShiftMask.shift3.rawValue == 4)
        #expect(ShiftMask.allMasks.map(\.rawValue) == Array(0...7))
        #expect(ShiftMask.classicLayers.map(\.rawValue) == [0, 1, 2, 4])
        #expect(ShiftMask.allMasks.filter(\.isClassic).map(\.rawValue) == [0, 1, 2, 4])
        #expect(ShiftMask(validatingRawValue: 7) == [.shift1, .shift2, .shift3])
        #expect(ShiftMask(validatingRawValue: 8) == nil)
    }

    @Test func shiftMaskCodable() throws {
        let data = try JSONEncoder().encode([ShiftMask.base, [.shift1, .shift3], [.shift1, .shift2, .shift3]])
        #expect(String(decoding: data, as: UTF8.self) == "[0,5,7]")
        #expect(
            try JSONDecoder().decode([ShiftMask].self, from: data) == [
                .base, [.shift1, .shift3], [.shift1, .shift2, .shift3],
            ])
        let error = ProfileFixtures.storeError {
            _ = try JSONDecoder().decode([ShiftMask].self, from: Data("[8]".utf8))
        }
        #expect(error == .invalidValue(field: "[0]", value: "8", expected: "0...7"))
    }

    @Test func layerKeyRawValues() throws {
        #expect(LayerKey(position: .position1).rawValue == "p1-s0")
        #expect(LayerKey(position: .position2, shiftMask: .shift1).rawValue == "p2-s1")
        #expect(LayerKey(position: .position1, shiftMask: [.shift1, .shift2]).rawValue == "p1-s3")
        #expect(LayerKey(position: .position3, shiftMask: [.shift1, .shift2, .shift3]).rawValue == "p3-s7")
        #expect(LayerKey.allKeys.count == 24)
        #expect(LayerKey.allKeys.first?.rawValue == "p1-s0")
        #expect(LayerKey.allKeys.last?.rawValue == "p3-s7")
        #expect(LayerKey.allKeys == LayerKey.allKeys.sorted())
        for key in LayerKey.allKeys {
            #expect(LayerKey(rawValue: key.rawValue) == key)
        }
        let shifted = try #require(LayerKey(rawValue: "p2-s6"))
        #expect(shifted.position == .position2)
        #expect(shifted.shiftMask == [.shift2, .shift3])
        #expect(shifted.baseLayer.rawValue == "p2-s0")
    }

    @Test(arguments: [
        "", "p0-s0", "p4-s0", "p1-s8", "p1-s", "P1-S0", "p1s0", "p1-s01", " p1-s0", "p1-s0 ", "p-1-s0", "q1-s0",
    ])
    func invalidLayerKeys(_ text: String) throws {
        #expect(LayerKey(rawValue: text) == nil)
        let json = try JSONEncoder().encode(text)
        let error = ProfileFixtures.storeError { _ = try JSONDecoder().decode(LayerKey.self, from: json) }
        #expect(error == .invalidLayerKey(text))
    }

    @Test func ledModeWireValues() {
        #expect(LEDMode.allCases.map(\.wireValue) == [0, 1, 2])
        #expect(LEDMode.allCases.map(\.rawValue) == ["off", "solid", "fastBlink"])
        for mode in LEDMode.allCases {
            #expect(LEDMode(wireValue: mode.wireValue) == mode)
            #expect(HardwareConstants.ledFirmwareValueRange.contains(mode.wireValue))
        }
        // The firmware-rejected value 3 (USB STALL) is unrepresentable.
        #expect(LEDMode(wireValue: 3) == nil)
        #expect(LEDMode(wireValue: 255) == nil)
    }

    @Test func ledModesProduceAcceptedFeatureReports() throws {
        for mode in LEDMode.allCases {
            let report = try LEDStateReport.uniform(mode.wireValue)
            #expect(!report.containsFirmwareRejectedValue)
        }
        #expect(
            try LEDStateReport(slotValues: [LEDMode.fastBlink.wireValue, 0, 0, 0, 0, 0, 0]).bytes
                == CapturedFrames.ledSlot0FastBlink)
        #expect(
            try LEDStateReport(slotValues: [LEDMode.solid.wireValue, 0, 0, 0, 0, 0, 0]).bytes
                == CapturedFrames.ledSlot0On)
    }

    @Test func debounceDefaults() {
        #expect(DebounceConfig.none == DebounceConfig(pressMs: 0, releaseMs: 0))
        #expect(DebounceConfig.shiftDefault == DebounceConfig(pressMs: 0, releaseMs: 30))
        let tuning = HardwareTuning(buttonDebounceOverrides: [.shift2: DebounceConfig(pressMs: 0, releaseMs: 80)])
        #expect(tuning.debounce(for: .shift1) == .shiftDefault)
        #expect(tuning.debounce(for: .shift2) == DebounceConfig(pressMs: 0, releaseMs: 80))
        #expect(tuning.debounce(for: .button1) == .none)
        #expect(tuning.debounce(for: .rec) == .none)
    }

    @Test func responseCurveValues() {
        #expect(ResponseCurve.allCases.map(\.rawValue) == ["linear", "quadratic", "cubic"])
    }
}
