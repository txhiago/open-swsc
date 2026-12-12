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

    /// Physical control behind each HID Button, indexed by `button - 1`
    /// (verified on hardware, `docs/mssc-hardware-reference.md` Section 4.1).
    public static let buttonNames: [String] = [
        "Button 1", "Button 2", "Button 3", "Button 4", "Button 5", "Button 6",
        "Zoom +", "Zoom -", "Shift 1", "Shift 2", "Shift 3", "REC",
    ]

    /// Number of 2-bit LED slots in Feature Report ID `1` (verified on hardware:
    /// slots `0...5` drive the amber LEDs of Buttons `1...6`, slot `6` the red `REC` LED).
    public static let ledSlotCount = 7
    /// Slot index of the red `REC` LED.
    public static let recLEDSlot = 6
    /// Raw 2-bit values the encoder accepts per LED slot. `3` stays encodable for experiments,
    /// but the firmware rejects it (see `ledFirmwareValueRange`).
    public static let ledValueRange: ClosedRange<UInt8> = 0...3
    /// LED slot values the firmware accepts (verified on hardware): `0` = off, `1` = on,
    /// `2` = fast blink. A report with any slot set to `3` fails with a USB STALL
    /// (`kUSBHostReturnPipeStalled`, `0xe0005000`) and the LEDs keep their previous state.
    public static let ledFirmwareValueRange: ClosedRange<UInt8> = 0...2

    /// Valid range for blink On/Off times in Feature Report ID `2` (`0` is the HID Null State).
    public static let blinkTimingRange: ClosedRange<UInt8> = 1...255
    /// Approximate duration of one blink timing unit in milliseconds, measured on hardware
    /// (`13.61` ms/unit at `50/50`, `13.58` ms/unit at `100/100`). The descriptor's Unit Exponent
    /// is a firmware bug and must not be used.
    public static let blinkTimingUnitMilliseconds: Double = 13.6

    /// Logical range of the three 10-bit signed axes (`X`, `Y`, `Rz`).
    public static let axisRange: ClosedRange<Int16> = -512...511

    /// Expected raw values of the 3-position profile selector switch. The raw value is inverted
    /// relative to the printed position (see `InputReport.physicalProfilePosition`).
    public static let profileSwitchPositions: ClosedRange<UInt8> = 1...3
}
