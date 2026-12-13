/// Identifies one of the two fields of the blink timing Feature Report (Report ID `2`).
public enum BlinkTimingField: String, Sendable {
    case onTime
    case offTime
}

/// Errors raised while decoding or encoding raw HID reports.
public enum ReportError: Error, Equatable, Sendable {
    /// The byte buffer does not have the exact expected size.
    case invalidLength(expected: Int, actual: Int)
    /// The first byte of the buffer is not the expected Report ID.
    case unexpectedReportID(expected: UInt8, actual: UInt8)
    /// An LED slot list does not contain exactly `HardwareConstants.ledSlotCount` entries.
    case invalidSlotCount(expected: Int, actual: Int)
    /// An LED slot index is outside `0..<HardwareConstants.ledSlotCount`.
    case ledSlotOutOfRange(Int)
    /// An LED slot value is outside `HardwareConstants.ledValueRange`.
    case ledValueOutOfRange(UInt8)
    /// A blink timing value is outside `HardwareConstants.blinkTimingRange` (only `0` is possible).
    case blinkTimingOutOfRange(field: BlinkTimingField, value: UInt8)
}

extension ReportError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .invalidLength(expected, actual):
            return "Invalid report length: expected \(expected) bytes, got \(actual)."
        case let .unexpectedReportID(expected, actual):
            return "Unexpected Report ID: expected \(expected), got \(actual)."
        case let .invalidSlotCount(expected, actual):
            return "Invalid LED slot count: expected \(expected) values, got \(actual)."
        case let .ledSlotOutOfRange(slot):
            return "LED slot \(slot) is out of range (valid: 0...\(HardwareConstants.ledSlotCount - 1))."
        case let .ledValueOutOfRange(value):
            return
                "LED value \(value) is out of range (valid: \(HardwareConstants.ledValueRange.lowerBound)...\(HardwareConstants.ledValueRange.upperBound))."
        case let .blinkTimingOutOfRange(field, value):
            return "Blink \(field.rawValue) value \(value) is out of range (valid: 1...255; 0 is the HID Null State)."
        }
    }
}
