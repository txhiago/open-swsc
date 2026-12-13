import Testing

@testable import SWSCKit

@Suite("LEDStateReport encoding")
struct LEDStateReportTests {
    @Test func allOffEncodesToZeroPayload() {
        #expect(LEDStateReport.allOff.bytes == [0x01, 0x00, 0x00])
        #expect(LEDStateReport().slotValues == [0, 0, 0, 0, 0, 0, 0])
    }

    @Test(arguments: 0..<7, [UInt8(0), 1, 2, 3])
    func eachSlotAndValueEncodesAtItsBits(_ slot: Int, _ value: UInt8) throws {
        let report = try LEDStateReport().settingValue(value, at: slot)
        let expectedPayload = UInt16(value) << UInt16(slot * 2)
        #expect(report.payload == expectedPayload)
        #expect(report.bytes == [0x01, UInt8(expectedPayload & 0xFF), UInt8(expectedPayload >> 8)])
        #expect(try report.value(at: slot) == value)
        #expect(report.payload & 0xC000 == 0)
        #expect(try LEDStateReport(bytes: report.bytes) == report)
    }

    @Test func handWrittenVectors() throws {
        // Slot 0 = 1 -> bit 0; slot 3 = 2 -> bits 6...7; REC (slot 6) = 3 -> bits 12...13.
        let report = try LEDStateReport(slotValues: [1, 0, 0, 2, 0, 0, 3])
        #expect(report.bytes == [0x01, 0x81, 0x30])
        #expect(try LEDStateReport.uniform(3).bytes == [0x01, 0xFF, 0x3F])
        #expect(try LEDStateReport.uniform(1).bytes == [0x01, 0x55, 0x15])
        #expect(try LEDStateReport.uniform(2).bytes == [0x01, 0xAA, 0x2A])
    }

    @Test func paddingBitsAreAlwaysZeroOnEncode() throws {
        for value in UInt8(0)...3 {
            #expect(try LEDStateReport.uniform(value).bytes[2] & 0xC0 == 0)
        }
    }

    @Test func decodeIgnoresPaddingBits() throws {
        let decoded = try LEDStateReport(bytes: [0x01, 0x00, 0xC0])
        #expect(decoded == LEDStateReport.allOff)
        #expect(LEDStateReport(payload: 0xFFFF).slotValues == [3, 3, 3, 3, 3, 3, 3])
        #expect(LEDStateReport(payload: 0xFFFF).bytes == [0x01, 0xFF, 0x3F])
    }

    @Test func roundTripsEveryPayloadWithoutPadding() throws {
        for payload in UInt16(0)...0x3FFF {
            let report = LEDStateReport(payload: payload)
            #expect(report.payload == payload)
            #expect(try LEDStateReport(bytes: report.bytes) == report)
        }
    }

    @Test(arguments: [-1, 7, 100])
    func outOfRangeSlotIsRejected(_ slot: Int) {
        #expect(throws: ReportError.ledSlotOutOfRange(slot)) {
            try LEDStateReport().settingValue(1, at: slot)
        }
        #expect(throws: ReportError.ledSlotOutOfRange(slot)) {
            try LEDStateReport().value(at: slot)
        }
    }

    @Test(arguments: [UInt8(4), 255])
    func outOfRangeValueIsRejected(_ value: UInt8) {
        #expect(throws: ReportError.ledValueOutOfRange(value)) {
            try LEDStateReport().settingValue(value, at: 0)
        }
        #expect(throws: ReportError.ledValueOutOfRange(value)) {
            try LEDStateReport(slotValues: [0, 0, 0, value, 0, 0, 0])
        }
    }

    @Test(arguments: [0, 6, 8])
    func wrongSlotCountIsRejected(_ count: Int) {
        #expect(throws: ReportError.invalidSlotCount(expected: 7, actual: count)) {
            try LEDStateReport(slotValues: Array(repeating: 0, count: count))
        }
    }

    @Test func invalidBuffersAreRejected() {
        #expect(throws: ReportError.invalidLength(expected: 3, actual: 2)) {
            try LEDStateReport(bytes: [0x01, 0x00])
        }
        #expect(throws: ReportError.unexpectedReportID(expected: 1, actual: 2)) {
            try LEDStateReport(bytes: [0x02, 0x00, 0x00])
        }
    }

    @Test func slotTargetBuildsReports() throws {
        #expect(try LEDSlotTarget.slot(6).report(value: 1).bytes == [0x01, 0x00, 0x10])
        #expect(try LEDSlotTarget.all.report(value: 1).bytes == [0x01, 0x55, 0x15])
        #expect(LEDSlotTarget(argument: "REC") == .slot(6))
        #expect(LEDSlotTarget(argument: "all") == .all)
        #expect(LEDSlotTarget(argument: "0") == .slot(0))
        #expect(LEDSlotTarget(argument: "7") == nil)
        #expect(LEDSlotTarget(argument: "x") == nil)
    }
}

@Suite("BlinkTimingReport encoding")
struct BlinkTimingReportTests {
    @Test(arguments: [(UInt8(1), UInt8(1)), (1, 255), (255, 1), (255, 255), (50, 20)])
    func validBoundsEncode(_ onTime: UInt8, _ offTime: UInt8) throws {
        let report = try BlinkTimingReport(onTime: onTime, offTime: offTime)
        #expect(report.bytes == [0x02, onTime, offTime])
        #expect(try BlinkTimingReport(bytes: report.bytes) == report)
    }

    @Test func zeroIsRejectedByDefault() {
        #expect(throws: ReportError.blinkTimingOutOfRange(field: .onTime, value: 0)) {
            try BlinkTimingReport(onTime: 0, offTime: 10)
        }
        #expect(throws: ReportError.blinkTimingOutOfRange(field: .offTime, value: 0)) {
            try BlinkTimingReport(onTime: 10, offTime: 0)
        }
        #expect(throws: ReportError.blinkTimingOutOfRange(field: .onTime, value: 0)) {
            try BlinkTimingReport(bytes: [0x02, 0x00, 0x00])
        }
    }

    @Test func zeroIsAllowedExplicitly() throws {
        let report = try BlinkTimingReport(onTime: 0, offTime: 0, allowZero: true)
        #expect(report.bytes == [0x02, 0x00, 0x00])
        #expect(try BlinkTimingReport(bytes: [0x02, 0x00, 0x05], allowZero: true).offTime == 5)
    }

    @Test func roundTripsEveryValidPair() throws {
        for onTime in UInt8(1)...255 {
            for offTime in [UInt8(1), 128, 255] {
                let report = try BlinkTimingReport(onTime: onTime, offTime: offTime)
                #expect(try BlinkTimingReport(bytes: report.bytes) == report)
            }
        }
    }

    @Test func invalidBuffersAreRejected() {
        #expect(throws: ReportError.invalidLength(expected: 3, actual: 4)) {
            try BlinkTimingReport(bytes: [0x02, 1, 1, 0])
        }
        #expect(throws: ReportError.unexpectedReportID(expected: 2, actual: 1)) {
            try BlinkTimingReport(bytes: [0x01, 1, 1])
        }
    }
}
