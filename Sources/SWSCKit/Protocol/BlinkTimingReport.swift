/// Feature Report ID `2` (3 bytes): hardware blink cadence for LEDs in the blinking state.
///
/// Wire layout: `[0x02, onTime, offTime]` (see `docs/mssc-hardware-reference.md`, Section 4.3).
/// Both fields have logical range `1...255`; `0` is the HID Null State and is rejected unless
/// `allowZero` is set explicitly (for empirical testing only). The real-world duration of one
/// unit is still pending empirical verification.
public struct BlinkTimingReport: Equatable, Sendable {
    /// "Fast Blink On Time" in device units.
    public let onTime: UInt8
    /// "Fast Blink Off Time" in device units.
    public let offTime: UInt8

    /// Creates a blink timing report.
    ///
    /// - Parameter allowZero: Accept `0` (HID Null State) for either field. Defaults to `false`.
    /// - Throws: `ReportError.blinkTimingOutOfRange` when a field is `0` and `allowZero` is `false`.
    public init(onTime: UInt8, offTime: UInt8, allowZero: Bool = false) throws(ReportError) {
        if !allowZero {
            guard HardwareConstants.blinkTimingRange.contains(onTime) else {
                throw ReportError.blinkTimingOutOfRange(field: .onTime, value: onTime)
            }
            guard HardwareConstants.blinkTimingRange.contains(offTime) else {
                throw ReportError.blinkTimingOutOfRange(field: .offTime, value: offTime)
            }
        }
        self.onTime = onTime
        self.offTime = offTime
    }

    /// Decodes a raw 3-byte Feature Report buffer (`[0x02, onTime, offTime]`).
    public init(bytes: [UInt8], allowZero: Bool = false) throws(ReportError) {
        guard bytes.count == HardwareConstants.featureReportLength else {
            throw ReportError.invalidLength(expected: HardwareConstants.featureReportLength, actual: bytes.count)
        }
        guard bytes[0] == HardwareConstants.blinkTimingReportID else {
            throw ReportError.unexpectedReportID(expected: HardwareConstants.blinkTimingReportID, actual: bytes[0])
        }
        try self.init(onTime: bytes[1], offTime: bytes[2], allowZero: allowZero)
    }

    /// The 3-byte Feature Report buffer: `[0x02, onTime, offTime]`.
    public var bytes: [UInt8] {
        [HardwareConstants.blinkTimingReportID, onTime, offTime]
    }
}
