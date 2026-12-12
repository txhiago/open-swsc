/// Small, dependency-free helpers to format and parse hexadecimal values.
public enum HexFormatting {
    private static let digits: [Character] = Array("0123456789abcdef")

    /// Formats bytes as lowercase, space-separated, two-digit hex pairs (e.g. `"01 ff 0a"`).
    public static func string<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        bytes.map { byte(UInt8($0)) }.joined(separator: " ")
    }

    /// Formats a single byte as two lowercase hex digits (e.g. `"0a"`).
    public static func byte(_ value: UInt8) -> String {
        String([digits[Int(value >> 4)], digits[Int(value & 0x0F)]])
    }

    /// Formats an unsigned value as `0x`-prefixed hex, left-padded with zeros to `minimumDigits`.
    public static func prefixed(_ value: UInt64, minimumDigits: Int = 2) -> String {
        var text = String(value, radix: 16)
        if text.count < minimumDigits {
            text = String(repeating: "0", count: minimumDigits - text.count) + text
        }
        return "0x" + text
    }

    /// Parses one byte written as hex, with or without a `0x` prefix (e.g. `"1f"`, `"0x1F"`, `"7"`).
    ///
    /// Returns `nil` for empty strings, more than two digits, or non-hex characters.
    public static func parseByte(_ text: String) -> UInt8? {
        var body = Substring(text)
        if body.hasPrefix("0x") || body.hasPrefix("0X") {
            body = body.dropFirst(2)
        }
        guard !body.isEmpty, body.count <= 2, body.allSatisfy(\.isHexDigit) else {
            return nil
        }
        return UInt8(body, radix: 16)
    }
}
