/// Feature Report ID `1` (3 bytes): the state of all 7 hardware LEDs.
///
/// Wire layout: `[0x01, low, high]`, where the 16-bit little-endian payload packs
/// 7 slots of 2 bits each (see `docs/mssc-hardware-reference.md`, Section 4.2):
///
/// - Slots `0...5` (bits `0...11`): the LEDs of Buttons `1...6`, in order (amber on the device,
///   although the descriptor declares `Indicator Green`).
/// - Slot `6` (bits `12...13`): red `REC` LED.
/// - Bits `14...15`: padding, always encoded as zero and ignored when decoding.
///
/// Verified wire values: `0` = off, `1` = on, `2` = fast blink. Slot values are kept raw
/// (`0...3`) so experiments remain possible, but the firmware rejects `3` with a USB STALL
/// (`kUSBHostReturnPipeStalled`) and keeps the previous LED state.
public struct LEDStateReport: Equatable, Sendable {
    /// Raw 2-bit value of each slot, indexed `0..<HardwareConstants.ledSlotCount`.
    public private(set) var slotValues: [UInt8]

    /// Creates a report with every slot set to `0`.
    public init() {
        slotValues = Array(repeating: 0, count: HardwareConstants.ledSlotCount)
    }

    /// A report with every slot set to `0`.
    public static var allOff: LEDStateReport { LEDStateReport() }

    /// Creates a report from exactly 7 raw slot values (`0...3` each).
    public init(slotValues: [UInt8]) throws(ReportError) {
        guard slotValues.count == HardwareConstants.ledSlotCount else {
            throw ReportError.invalidSlotCount(expected: HardwareConstants.ledSlotCount, actual: slotValues.count)
        }
        for value in slotValues {
            try Self.validate(value: value)
        }
        self.slotValues = slotValues
    }

    /// Creates a report with every slot set to the same raw value.
    public static func uniform(_ value: UInt8) throws(ReportError) -> LEDStateReport {
        try LEDStateReport(slotValues: Array(repeating: value, count: HardwareConstants.ledSlotCount))
    }

    /// Decodes the 16-bit payload. Padding bits `14...15` are ignored.
    public init(payload: UInt16) {
        slotValues = (0..<HardwareConstants.ledSlotCount).map { slot in
            UInt8(truncatingIfNeeded: (payload >> UInt16(slot * 2)) & 0x3)
        }
    }

    /// Decodes a raw 3-byte Feature Report buffer (`[0x01, low, high]`).
    public init(bytes: [UInt8]) throws(ReportError) {
        guard bytes.count == HardwareConstants.featureReportLength else {
            throw ReportError.invalidLength(expected: HardwareConstants.featureReportLength, actual: bytes.count)
        }
        guard bytes[0] == HardwareConstants.ledStateReportID else {
            throw ReportError.unexpectedReportID(expected: HardwareConstants.ledStateReportID, actual: bytes[0])
        }
        self.init(payload: UInt16(bytes[1]) | UInt16(bytes[2]) << 8)
    }

    /// Returns the raw value of `slot`.
    public func value(at slot: Int) throws(ReportError) -> UInt8 {
        try Self.validate(slot: slot)
        return slotValues[slot]
    }

    /// Sets the raw value of `slot`.
    public mutating func setValue(_ value: UInt8, at slot: Int) throws(ReportError) {
        try Self.validate(slot: slot)
        try Self.validate(value: value)
        slotValues[slot] = value
    }

    /// Returns a copy with the raw value of `slot` replaced.
    public func settingValue(_ value: UInt8, at slot: Int) throws(ReportError) -> LEDStateReport {
        var copy = self
        try copy.setValue(value, at: slot)
        return copy
    }

    /// The 16-bit payload with padding bits `14...15` cleared.
    public var payload: UInt16 {
        slotValues.enumerated().reduce(UInt16(0)) { partial, element in
            partial | (UInt16(element.element & 0x3) << UInt16(element.offset * 2))
        }
    }

    /// `true` when any slot holds a value the firmware rejects (`3`, outside
    /// `HardwareConstants.ledFirmwareValueRange`).
    public var containsFirmwareRejectedValue: Bool {
        slotValues.contains { !HardwareConstants.ledFirmwareValueRange.contains($0) }
    }

    /// Human-readable slot values, e.g. `slot values (0-5 buttons 1-6, 6 REC): 1 0 0 0 0 0 2`.
    public var slotValuesDescription: String {
        "slot values (0-5 buttons 1-6, 6 REC): " + slotValues.map(String.init).joined(separator: " ")
    }

    /// The 3-byte Feature Report buffer: `[0x01, low, high]`.
    public var bytes: [UInt8] {
        let payload = payload
        return [
            HardwareConstants.ledStateReportID,
            UInt8(truncatingIfNeeded: payload),
            UInt8(truncatingIfNeeded: payload >> 8),
        ]
    }

    private static func validate(slot: Int) throws(ReportError) {
        guard (0..<HardwareConstants.ledSlotCount).contains(slot) else {
            throw ReportError.ledSlotOutOfRange(slot)
        }
    }

    private static func validate(value: UInt8) throws(ReportError) {
        guard HardwareConstants.ledValueRange.contains(value) else {
            throw ReportError.ledValueOutOfRange(value)
        }
    }
}
