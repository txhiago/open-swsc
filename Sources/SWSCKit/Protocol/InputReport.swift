/// Decoded Input Report ID `1` (7 bytes) of the Strategic Commander.
///
/// Byte `0` is the Report ID (`0x01`). Bytes `1...6` carry a 48-bit little-endian,
/// bit-packed payload (see `docs/mssc-hardware-reference.md`, Section 4.1):
///
/// | Payload bits | Field                                   |
/// | ------------ | --------------------------------------- |
/// | `0...9`      | `x` (10-bit signed, `-512...511`)       |
/// | `10...19`    | `y` (10-bit signed, `-512...511`)       |
/// | `20...29`    | `rz` (10-bit signed, `-512...511`)      |
/// | `30...31`    | padding (ignored)                       |
/// | `32...43`    | `buttonMask` (HID Buttons `1...12`)     |
/// | `44...45`    | `profileSwitch` (raw `1`, `2`, `3`)      |
/// | `46...47`    | padding (ignored)                       |
public struct InputReport: Equatable, Sendable {
    /// X axis, sign-extended from 10 bits: left is negative (`-512`), right is positive (`+511`).
    public let x: Int16
    /// Y axis, sign-extended from 10 bits: forward (away from the user) is negative (`-512`),
    /// back (toward the user) is positive (`+511`).
    public let y: Int16
    /// Rz axis (twist in place), sign-extended from 10 bits: counter-clockwise is negative
    /// (`-512`), clockwise is positive (`+511`).
    public let rz: Int16
    /// 12-bit button mask. Bit `n - 1` is HID Button `n` (`1...12`);
    /// see `HardwareConstants.buttonNames` for the physical controls.
    public let buttonMask: UInt16
    /// Raw 2-bit profile selector value as sent on the wire. Expected `1`, `2` or `3`; `0` is the
    /// HID Null State. The raw value is inverted relative to the position printed on the housing:
    /// use `physicalProfilePosition` for the position the user sees.
    public let profileSwitch: UInt8
    /// The exact bytes this report was decoded from (including the Report ID byte).
    public let rawBytes: [UInt8]

    /// Decodes a raw Input Report buffer.
    ///
    /// - Throws: `ReportError.invalidLength` unless the buffer has exactly
    ///   `HardwareConstants.inputReportLength` bytes, and `ReportError.unexpectedReportID`
    ///   unless `bytes[0] == HardwareConstants.inputReportID`.
    public init(bytes: [UInt8]) throws(ReportError) {
        guard bytes.count == HardwareConstants.inputReportLength else {
            throw ReportError.invalidLength(expected: HardwareConstants.inputReportLength, actual: bytes.count)
        }
        guard bytes[0] == HardwareConstants.inputReportID else {
            throw ReportError.unexpectedReportID(expected: HardwareConstants.inputReportID, actual: bytes[0])
        }

        var payload: UInt64 = 0
        for (index, byte) in bytes.dropFirst().enumerated() {
            payload |= UInt64(byte) << UInt64(8 * index)
        }

        x = Self.signExtend10(payload & 0x3FF)
        y = Self.signExtend10((payload >> 10) & 0x3FF)
        rz = Self.signExtend10((payload >> 20) & 0x3FF)
        buttonMask = UInt16(truncatingIfNeeded: (payload >> 32) & 0xFFF)
        profileSwitch = UInt8(truncatingIfNeeded: (payload >> 44) & 0x3)
        rawBytes = bytes
    }

    /// Sign-extends a 10-bit two's complement value (bit 9 is the sign bit) to `Int16`.
    static func signExtend10(_ value: UInt64) -> Int16 {
        Int16(bitPattern: UInt16(truncatingIfNeeded: value & 0x3FF) << 6) >> 6
    }

    /// Returns `true` when HID Button `button` (1-based, `1...12`) is pressed.
    /// Values outside `1...12` always return `false`.
    public func isButtonPressed(_ button: Int) -> Bool {
        guard (1...HardwareConstants.buttonCount).contains(button) else { return false }
        return buttonMask & (1 << UInt16(button - 1)) != 0
    }

    /// All pressed HID Buttons (1-based), in ascending order.
    public var pressedButtons: [Int] {
        (1...HardwareConstants.buttonCount).filter(isButtonPressed)
    }

    /// `true` when `profileSwitch` is one of the documented positions `1...3`.
    public var hasValidProfileSwitch: Bool {
        HardwareConstants.profileSwitchPositions.contains(profileSwitch)
    }

    /// The position printed on the housing (`1...3`), or `nil` for an unexpected raw value.
    /// Verified on hardware: the switch is inverted on the wire, so
    /// `physicalPosition = 4 - profileSwitch` (raw `3` is position `1`, raw `1` is position `3`).
    public var physicalProfilePosition: UInt8? {
        hasValidProfileSwitch ? 4 - profileSwitch : nil
    }

    /// The raw bytes formatted as space-separated hex pairs.
    public var hexString: String {
        HexFormatting.string(rawBytes)
    }

    /// Compares only the decoded controls (axes, buttons, profile switch), ignoring padding bits.
    public func hasSameControlState(as other: InputReport) -> Bool {
        x == other.x && y == other.y && rz == other.rz && hasSameButtonState(as: other)
    }

    /// Compares only the button mask and the profile switch.
    public func hasSameButtonState(as other: InputReport) -> Bool {
        buttonMask == other.buttonMask && profileSwitch == other.profileSwitch
    }

    /// One-line human-readable summary, e.g.
    /// `X:   -12  Y:     3  Rz:     0  buttons: 1,5 (mask 0x011)  profile: 3 (switch 1)`.
    public func summary(includeRaw: Bool = false) -> String {
        let buttons = pressedButtons.isEmpty ? "-" : pressedButtons.map(String.init).joined(separator: ",")
        var text = "X: \(Self.pad(x))  Y: \(Self.pad(y))  Rz: \(Self.pad(rz))"
        text += "  buttons: \(buttons) (mask \(HexFormatting.prefixed(UInt64(buttonMask), minimumDigits: 3)))"
        text += "  profile: \(profileSwitch)"
        if let position = physicalProfilePosition {
            text += " (switch \(position))"
        } else {
            text += " (unexpected)"
        }
        if includeRaw {
            text += "  raw: \(hexString)"
        }
        return text
    }

    private static func pad(_ value: Int16) -> String {
        let text = String(value)
        return text.count >= 5 ? text : String(repeating: " ", count: 5 - text.count) + text
    }
}
