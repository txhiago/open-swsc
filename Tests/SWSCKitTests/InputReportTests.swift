import Testing

@testable import SWSCKit

@Suite("InputReport decoding")
struct InputReportTests {
    // MARK: Center / zero

    @Test func centerReportDecodesToZero() throws {
        let report = try InputReport(bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10])
        #expect(report.x == 0)
        #expect(report.y == 0)
        #expect(report.rz == 0)
        #expect(report.buttonMask == 0)
        #expect(report.pressedButtons.isEmpty)
        #expect(report.profileSwitch == 1)
        #expect(report.hasValidProfileSwitch)
    }

    // MARK: Axis extremes (hand-written vectors at byte boundaries)

    struct AxisVector: Sendable, CustomTestStringConvertible {
        let name: String
        let bytes: [UInt8]
        let x: Int16
        let y: Int16
        let rz: Int16
        var testDescription: String { name }
    }

    static let axisVectors: [AxisVector] = [
        // X: bits 0...9 -> byte 1 + low 2 bits of byte 2.
        AxisVector(name: "X -512", bytes: [0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00], x: -512, y: 0, rz: 0),
        AxisVector(name: "X -1", bytes: [0x01, 0xFF, 0x03, 0x00, 0x00, 0x00, 0x00], x: -1, y: 0, rz: 0),
        AxisVector(name: "X 0", bytes: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], x: 0, y: 0, rz: 0),
        AxisVector(name: "X +511", bytes: [0x01, 0xFF, 0x01, 0x00, 0x00, 0x00, 0x00], x: 511, y: 0, rz: 0),
        // Y: bits 10...19 -> high 6 bits of byte 2 + low 4 bits of byte 3.
        AxisVector(name: "Y -512", bytes: [0x01, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00], x: 0, y: -512, rz: 0),
        AxisVector(name: "Y -1", bytes: [0x01, 0x00, 0xFC, 0x0F, 0x00, 0x00, 0x00], x: 0, y: -1, rz: 0),
        AxisVector(name: "Y +511", bytes: [0x01, 0x00, 0xFC, 0x07, 0x00, 0x00, 0x00], x: 0, y: 511, rz: 0),
        // Rz: bits 20...29 -> high 4 bits of byte 3 + low 6 bits of byte 4.
        AxisVector(name: "Rz -512", bytes: [0x01, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00], x: 0, y: 0, rz: -512),
        AxisVector(name: "Rz -1", bytes: [0x01, 0x00, 0x00, 0xF0, 0x3F, 0x00, 0x00], x: 0, y: 0, rz: -1),
        AxisVector(name: "Rz +511", bytes: [0x01, 0x00, 0x00, 0xF0, 0x1F, 0x00, 0x00], x: 0, y: 0, rz: 511),
    ]

    @Test(arguments: axisVectors)
    func axisExtremesAtByteBoundaries(_ vector: AxisVector) throws {
        let report = try InputReport(bytes: vector.bytes)
        #expect(report.x == vector.x)
        #expect(report.y == vector.y)
        #expect(report.rz == vector.rz)
        #expect(report.buttonMask == 0)
        // The fixture encoder must agree with the hand-written vector.
        #expect(
            InputReportFixture.bytes(x: Int(vector.x), y: Int(vector.y), rz: Int(vector.rz), profile: 0) == vector.bytes
        )
    }

    @Test(arguments: [-512, -511, -256, -2, -1, 0, 1, 2, 255, 256, 510, 511])
    func eachAxisRoundTripsIndependently(_ value: Int) throws {
        let onlyX = try InputReport(bytes: InputReportFixture.bytes(x: value))
        #expect(onlyX.x == Int16(value) && onlyX.y == 0 && onlyX.rz == 0)

        let onlyY = try InputReport(bytes: InputReportFixture.bytes(y: value))
        #expect(onlyY.x == 0 && onlyY.y == Int16(value) && onlyY.rz == 0)

        let onlyRz = try InputReport(bytes: InputReportFixture.bytes(rz: value))
        #expect(onlyRz.x == 0 && onlyRz.y == 0 && onlyRz.rz == Int16(value))
    }

    @Test func allAxesAtMinimumAndMaximumTogether() throws {
        let minimum = try InputReport(bytes: InputReportFixture.bytes(x: -512, y: -512, rz: -512))
        #expect([minimum.x, minimum.y, minimum.rz] == [-512, -512, -512])

        let maximum = try InputReport(bytes: InputReportFixture.bytes(x: 511, y: 511, rz: 511))
        #expect([maximum.x, maximum.y, maximum.rz] == [511, 511, 511])

        let mixed = try InputReport(
            bytes: InputReportFixture.bytes(x: -1, y: 511, rz: -512, buttonMask: 0xFFF, profile: 3))
        #expect([mixed.x, mixed.y, mixed.rz] == [-1, 511, -512])
        #expect(mixed.buttonMask == 0xFFF)
        #expect(mixed.profileSwitch == 3)
    }

    @Test func signExtensionCoversEveryTenBitPattern() {
        for raw in UInt64(0)...0x3FF {
            let expected = raw >= 0x200 ? Int(raw) - 1024 : Int(raw)
            #expect(Int(InputReport.signExtend10(raw)) == expected)
        }
    }

    // MARK: Padding immunity

    @Test(arguments: [UInt64(0b01), 0b10, 0b11])
    func paddingBitsAreIgnored(_ padding: UInt64) throws {
        let baseline = try InputReport(
            bytes: InputReportFixture.bytes(x: -7, y: 300, rz: -512, buttonMask: 0x0A5, profile: 2))
        let padded30 = try InputReport(
            bytes: InputReportFixture.bytes(x: -7, y: 300, rz: -512, buttonMask: 0x0A5, profile: 2, padding30: padding)
        )
        let padded46 = try InputReport(
            bytes: InputReportFixture.bytes(x: -7, y: 300, rz: -512, buttonMask: 0x0A5, profile: 2, padding46: padding)
        )
        for report in [padded30, padded46] {
            #expect(report.hasSameControlState(as: baseline))
            #expect(report.x == -7 && report.y == 300 && report.rz == -512)
            #expect(report.buttonMask == 0x0A5)
            #expect(report.profileSwitch == 2)
        }
        #expect(padded30.rawBytes != baseline.rawBytes)
    }

    @Test func handWrittenPaddingBytesAreIgnored() throws {
        // Bits 30...31 = byte 4 bits 6...7; bits 46...47 = byte 6 bits 6...7.
        let report = try InputReport(bytes: [0x01, 0x00, 0x00, 0x00, 0xC0, 0x00, 0xD0])
        #expect(report.rz == 0)
        #expect(report.buttonMask == 0)
        #expect(report.profileSwitch == 1)
    }

    // MARK: Buttons

    @Test(arguments: 1...12)
    func eachButtonMapsToItsBit(_ button: Int) throws {
        let mask = UInt16(1) << UInt16(button - 1)
        let report = try InputReport(bytes: InputReportFixture.bytes(buttonMask: mask))
        #expect(report.buttonMask == mask)
        #expect(report.pressedButtons == [button])
        for other in 1...12 {
            #expect(report.isButtonPressed(other) == (other == button))
        }
        #expect(report.x == 0 && report.y == 0 && report.rz == 0)
    }

    @Test func handWrittenButtonBytes() throws {
        // Byte 5 = buttons 1...8, low nibble of byte 6 = buttons 9...12.
        let first = try InputReport(bytes: [0x01, 0, 0, 0, 0, 0x01, 0x10])
        #expect(first.pressedButtons == [1])
        let eighth = try InputReport(bytes: [0x01, 0, 0, 0, 0, 0x80, 0x10])
        #expect(eighth.pressedButtons == [8])
        let ninth = try InputReport(bytes: [0x01, 0, 0, 0, 0, 0x00, 0x11])
        #expect(ninth.pressedButtons == [9])
        let twelfth = try InputReport(bytes: [0x01, 0, 0, 0, 0, 0x00, 0x18])
        #expect(twelfth.pressedButtons == [12])
    }

    @Test func buttonCombinations() throws {
        let combo = try InputReport(bytes: InputReportFixture.bytes(buttonMask: 0b1000_0001_0011))
        #expect(combo.pressedButtons == [1, 2, 5, 12])
        let all = try InputReport(bytes: InputReportFixture.bytes(buttonMask: 0xFFF))
        #expect(all.pressedButtons == Array(1...12))
    }

    @Test func outOfRangeButtonQueriesReturnFalse() throws {
        let all = try InputReport(bytes: InputReportFixture.bytes(buttonMask: 0xFFF))
        #expect(!all.isButtonPressed(0))
        #expect(!all.isButtonPressed(13))
        #expect(!all.isButtonPressed(-1))
    }

    // MARK: Profile switch

    @Test(arguments: [UInt8(0), 1, 2, 3])
    func profileSwitchValues(_ profile: UInt8) throws {
        let report = try InputReport(bytes: InputReportFixture.bytes(buttonMask: 0xFFF, profile: profile))
        #expect(report.profileSwitch == profile)
        #expect(report.hasValidProfileSwitch == (1...3).contains(profile))
        #expect(report.buttonMask == 0xFFF)
    }

    @Test func handWrittenProfileBytes() throws {
        #expect(try InputReport(bytes: [0x01, 0, 0, 0, 0, 0, 0x10]).profileSwitch == 1)
        #expect(try InputReport(bytes: [0x01, 0, 0, 0, 0, 0, 0x20]).profileSwitch == 2)
        #expect(try InputReport(bytes: [0x01, 0, 0, 0, 0, 0, 0x30]).profileSwitch == 3)
    }

    // MARK: State comparison and formatting

    @Test func stateComparisons() throws {
        let base = try InputReport(bytes: InputReportFixture.bytes(x: 1, buttonMask: 0x001, profile: 1))
        let moved = try InputReport(bytes: InputReportFixture.bytes(x: 2, buttonMask: 0x001, profile: 1))
        let pressed = try InputReport(bytes: InputReportFixture.bytes(x: 1, buttonMask: 0x003, profile: 1))
        let switched = try InputReport(bytes: InputReportFixture.bytes(x: 1, buttonMask: 0x001, profile: 2))

        #expect(!moved.hasSameControlState(as: base))
        #expect(moved.hasSameButtonState(as: base))
        #expect(!pressed.hasSameButtonState(as: base))
        #expect(!switched.hasSameButtonState(as: base))
    }

    @Test func rawBytesAndHexAreKept() throws {
        let bytes: [UInt8] = [0x01, 0xFF, 0x03, 0x00, 0x00, 0x11, 0x20]
        let report = try InputReport(bytes: bytes)
        #expect(report.rawBytes == bytes)
        #expect(report.hexString == "01 ff 03 00 00 11 20")
        let summary = report.summary(includeRaw: true)
        #expect(summary.contains("buttons: 1,5"))
        #expect(summary.contains("mask 0x011"))
        #expect(summary.contains("profile: 2"))
        #expect(summary.hasSuffix("raw: 01 ff 03 00 00 11 20"))
        #expect(!report.summary().contains("raw:"))
    }

    // MARK: Errors

    @Test(arguments: [0, 1, 6, 8, 64])
    func invalidLengthIsRejected(_ length: Int) {
        let bytes = [UInt8](repeating: 0x01, count: length)
        #expect(throws: ReportError.invalidLength(expected: 7, actual: length)) {
            try InputReport(bytes: bytes)
        }
    }

    @Test(arguments: [UInt8(0x00), 0x02, 0xFF])
    func unexpectedReportIDIsRejected(_ reportID: UInt8) {
        #expect(throws: ReportError.unexpectedReportID(expected: 1, actual: reportID)) {
            try InputReport(bytes: [reportID, 0, 0, 0, 0, 0, 0x10])
        }
    }
}
