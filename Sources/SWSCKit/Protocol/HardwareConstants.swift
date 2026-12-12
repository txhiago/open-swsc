/// Hardware identifiers and HID report layout constants for the
/// Microsoft SideWinder Strategic Commander (MSSC / SWSC).
///
/// Source of truth: `docs/mssc-hardware-reference.md` (Sections 2 and 4).
public enum HardwareConstants {
    /// Microsoft Corp. USB Vendor ID (`1118`).
    public static let vendorID: Int = 0x045E
    /// SideWinder Strategic Commander USB Product ID (`51`).
    public static let productID: Int = 0x0033

    /// Report ID of the only Input Report (axes, buttons, profile switch).
    public static let inputReportID: UInt8 = 0x01
    /// Input Report size in bytes, including the leading Report ID byte.
    public static let inputReportLength = 7

    /// Feature Report ID that carries the 7 LED states.
    public static let ledStateReportID: UInt8 = 0x01
    /// Feature Report ID that carries the LED blink timing.
    public static let blinkTimingReportID: UInt8 = 0x02
    /// Size of both Feature Reports in bytes, including the leading Report ID byte.
    public static let featureReportLength = 3

    /// Number of HID buttons reported in the Input Report (HID Buttons `1...12`).
    public static let buttonCount = 12

    /// Number of 2-bit LED slots in Feature Report ID `1`
    /// (slots `0...5`: green button LEDs, slot `6`: red `REC` LED).
    public static let ledSlotCount = 7
    /// Slot index of the red `REC` LED.
    public static let recLEDSlot = 6
    /// Raw 2-bit values accepted per LED slot. The descriptor declares `0...2`, but `3`
    /// is allowed so the wire encoding (`0/1/2` vs `1/2/3`) can be validated empirically.
    public static let ledValueRange: ClosedRange<UInt8> = 0...3

    /// Valid range for blink On/Off times in Feature Report ID `2` (`0` is the HID Null State).
    public static let blinkTimingRange: ClosedRange<UInt8> = 1...255

    /// Logical range of the three 10-bit signed axes (`X`, `Y`, `Rz`).
    public static let axisRange: ClosedRange<Int16> = -512...511

    /// Expected values of the 3-position profile selector switch.
    public static let profileSwitchPositions: ClosedRange<UInt8> = 1...3
}
