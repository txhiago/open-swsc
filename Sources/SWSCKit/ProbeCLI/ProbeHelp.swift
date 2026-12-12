/// Help texts for `swsc-probe` and its subcommands.
public enum ProbeHelp {
    public static func text(for subcommand: ProbeSubcommand?) -> String {
        switch subcommand {
        case nil: return root
        case .info: return info
        case .monitor: return monitor
        case .deadzone: return deadzone
        case .led: return led
        case .blink: return blink
        }
    }

    static let root = """
        swsc-probe: hardware probe for the Microsoft SideWinder Strategic Commander (USB 045e:0033).

        USAGE: swsc-probe <subcommand> [options]

        SUBCOMMANDS:
          info       Show Input Monitoring status, device metadata, and the result of opening the device.
          monitor    Stream decoded input reports (X, Y, Rz, buttons 1-12, profile switch).
          deadzone   Sample the resting puck and suggest a deadzone per axis.
          led        Write LED states (Feature Report ID 1).
          blink      Write the LED blink timing (Feature Report ID 2).

        Run 'swsc-probe <subcommand> --help' (or 'swsc-probe help <subcommand>') for its options.

        COMMON OPTIONS:
          --seize      Open the device exclusively (kIOHIDOptionsTypeSeizeDevice) instead of shared
                       (kIOHIDOptionsTypeNone). Compare both to see how macOS (WindowServer) reacts.
          -h, --help   Show help.

        PERMISSIONS:
          macOS may require Input Monitoring for your terminal app:
          System Settings > Privacy & Security > Input Monitoring.

        EXIT CODES:
          0 success, 1 no data collected, 64 usage error, 69 device not found or disconnected,
          74 open/report I/O failure, 77 permission denied.
        """

    static let info = """
        USAGE: swsc-probe info [--seize] [--read-features]

        Shows the Input Monitoring status, the metadata of every matching device, and whether the first
        device can be opened in the selected mode.

        OPTIONS:
          --seize           Open with kIOHIDOptionsTypeSeizeDevice instead of kIOHIDOptionsTypeNone.
          --read-features   Also read Feature Reports ID 1 (LEDs) and ID 2 (blink timing) with
                            IOHIDDeviceGetReport and print the raw bytes or the IOReturn error.
          -h, --help        Show this help.
        """

    static let monitor = """
        USAGE: swsc-probe monitor [--seize] [--raw] [--all | --buttons-only] [--duration <seconds>]

        Prints decoded Input Reports: X, Y, Rz, pressed buttons (1-12) with the button mask, and the
        profile switch. By default a line is printed whenever any decoded control changes.
        Press Ctrl-C to stop.

        Verified layout: X left -/right +, Y forward -/back +, Rz counter-clockwise -/clockwise +
        (each -512..511). Buttons 1-6 = action buttons, 7 = Zoom +, 8 = Zoom -, 9-11 = Shift 1-3,
        12 = REC. The profile value is the raw wire value, which is inverted: raw 3/2/1 = switch
        position 1/2/3 (shown as "(switch N)").

        OPTIONS:
          --seize                Open with kIOHIDOptionsTypeSeizeDevice instead of kIOHIDOptionsTypeNone.
          --raw                  Append the 7 raw report bytes in hex.
          --all                  Print every received report, even if nothing changed.
          --buttons-only         Print only button or profile switch changes.
          --duration <seconds>   Stop automatically after this many seconds.
          -h, --help             Show this help.
        """

    static let deadzone = """
        USAGE: swsc-probe deadzone [--seconds <N>] [--seize] [--raw]

        Samples the puck at rest (do not touch it) and prints min, max, mean, peak-to-peak, the largest
        distance from 0 and from the mean, and a suggested deadzone for X, Y and Rz.

        Suggested deadzone = min(511, maxAbsFromZero + max(2, peakToPeak)): it covers the resting offset
        plus headroom for noise up to twice the observed band.

        The device may only send reports when something changes, so few or no samples at rest is normal
        and suggests little jitter. The current state is also requested once with IOHIDDeviceGetReport.

        OPTIONS:
          --seconds <N>   Sampling time in seconds (default 5).
          --seize         Open with kIOHIDOptionsTypeSeizeDevice instead of kIOHIDOptionsTypeNone.
          --raw           Print every sample with its raw bytes.
          -h, --help      Show this help.
        """

    static let led = """
        USAGE: swsc-probe led [--seize] --off
               swsc-probe led [--seize] --slot <0..6|rec|all> --value <0..3>
               swsc-probe led [--seize] --slots <v0,v1,v2,v3,v4,v5,v6>
               swsc-probe led [--seize] --raw <hex1> <hex2>
               swsc-probe led [--seize] --walk [--value <1|2|3>] [--delay <seconds>]

        Sends Feature Report ID 1 ([0x01, low, high]): 7 LED slots of 2 bits each. Slots 0-5 are the
        amber LEDs of buttons 1-6 and slot 6 ('rec') is the red REC LED. Verified values: 0 = off,
        1 = on, 2 = fast blink. Value 3 is still accepted for experiments, but the firmware rejects it
        with a USB STALL (kUSBHostReturnPipeStalled, 0xe0005000) and keeps the previous LED state.
        The bytes sent and the IOReturn are always printed.

        One report carries all 7 slots: --slot sets the other slots to 0.

        OPTIONS:
          --off                 Set every slot to 0.
          --slot <target>       Slot 0..6, 'rec' (slot 6), or 'all'. Requires --value.
          --value <0..3>        Raw slot value for --slot; with --walk, 1..3 (default 2 = fast blink).
          --slots <list>        Exactly 7 comma-separated raw values, slot 0 first (e.g. 1,0,0,0,0,0,2).
          --raw <hex1> <hex2>   Send the two payload bytes as-is (e.g. --raw 0x15 0x00).
          --walk                Light slots 0..6 one at a time. Press Enter to advance, or use --delay.
                                All LEDs are switched off at the end or on Ctrl-C.
          --delay <seconds>     With --walk, advance automatically after this many seconds.
          --seize               Open with kIOHIDOptionsTypeSeizeDevice instead of kIOHIDOptionsTypeNone.
          -h, --help            Show this help.
        """

    static let blink = """
        USAGE: swsc-probe blink --on <1..255> --off <1..255> [--led <0..6|rec|all>] [--mode <0..3>]
                                [--allow-zero] [--seize]

        Sends Feature Report ID 2 ([0x02, on, off]) to set the hardware blink cadence. One device unit
        lasts about 13.6 ms (measured), so 1..255 spans ~13.6 ms to ~3.47 s per phase. With --led, also
        sends Feature Report ID 1 so the chosen LED(s) start blinking immediately (other slots are set
        to 0).

        OPTIONS:
          --on <1..255>    Fast Blink On Time, in device units (~13.6 ms each).
          --off <1..255>   Fast Blink Off Time, in device units (~13.6 ms each).
          --led <target>   Slot 0..6, 'rec' (slot 6), or 'all' to put into blink mode.
          --mode <0..3>    Raw LED value used with --led (default 2 = fast blink; 1 = on, 0 = off,
                           3 = rejected by the firmware with a USB STALL).
          --allow-zero     Allow 0 for --on/--off (HID Null State; for experiments only).
          --seize          Open with kIOHIDOptionsTypeSeizeDevice instead of kIOHIDOptionsTypeNone.
          -h, --help       Show this help.
        """
}
