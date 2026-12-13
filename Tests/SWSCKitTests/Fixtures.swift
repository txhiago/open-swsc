/// Synthetic Input Report fixtures.
///
/// The encoder below is an independent re-implementation of the documented bit layout
/// (`docs/mssc-hardware-reference.md`, Section 4.1) used only to build test inputs.
/// Hand-written byte vectors in `InputReportTests` cross-check it at the byte boundaries.
enum InputReportFixture {
    static func bytes(
        x: Int = 0,
        y: Int = 0,
        rz: Int = 0,
        buttonMask: UInt16 = 0,
        profile: UInt8 = 1,
        padding30: UInt64 = 0,
        padding46: UInt64 = 0
    ) -> [UInt8] {
        func tenBits(_ value: Int) -> UInt64 {
            UInt64(UInt16(bitPattern: Int16(value)) & 0x3FF)
        }
        let payload =
            tenBits(x)
            | tenBits(y) << 10
            | tenBits(rz) << 20
            | (padding30 & 0x3) << 30
            | UInt64(buttonMask & 0xFFF) << 32
            | UInt64(profile & 0x3) << 44
            | (padding46 & 0x3) << 46
        return [0x01] + (0..<6).map { UInt8(truncatingIfNeeded: payload >> UInt64(8 * $0)) }
    }
}
