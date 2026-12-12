// Pure, testable model of the `swsc-probe` command line. This file must not import IOKit.

/// Top-level `swsc-probe` subcommands.
public enum ProbeSubcommand: String, CaseIterable, Sendable {
    case info
    case monitor
    case deadzone
    case led
    case blink
}

/// Target LED slot(s) for `led --slot` and `blink --led`.
public enum LEDSlotTarget: Equatable, Sendable {
    /// One slot, `0...6` (`6` is the red `REC` LED).
    case slot(Int)
    /// All 7 slots.
    case all

    /// Parses `0...6`, `rec` (slot `6`) or `all` (case-insensitive).
    public init?(argument: String) {
        switch argument.lowercased() {
        case "all":
            self = .all
        case "rec":
            self = .slot(HardwareConstants.recLEDSlot)
        default:
            guard let slot = Int(argument), (0..<HardwareConstants.ledSlotCount).contains(slot) else {
                return nil
            }
            self = .slot(slot)
        }
    }

    /// Builds a full LED report with the targeted slot(s) set to `value` and every other slot set to `0`
    /// (one Feature Report always carries all 7 slots).
    public func report(value: UInt8) throws(ReportError) -> LEDStateReport {
        switch self {
        case .all:
            return try LEDStateReport.uniform(value)
        case let .slot(slot):
            return try LEDStateReport().settingValue(value, at: slot)
        }
    }
}

public struct InfoOptions: Equatable, Sendable {
    public var openMode: HIDOpenMode
    public var readFeatures: Bool

    public init(openMode: HIDOpenMode = .shared, readFeatures: Bool = false) {
        self.openMode = openMode
        self.readFeatures = readFeatures
    }
}

/// What `monitor` prints.
public enum MonitorPrintMode: String, Equatable, Sendable {
    /// Print a report when any decoded control (axes, buttons, profile) changes. Default.
    case changes
    /// Print every received report (`--all`).
    case all
    /// Print only button or profile switch changes (`--buttons-only`).
    case buttonsOnly
}

public struct MonitorOptions: Equatable, Sendable {
    public var openMode: HIDOpenMode
    public var printMode: MonitorPrintMode
    public var includeRaw: Bool
    /// Stop automatically after this many seconds; `nil` runs until Ctrl-C.
    public var duration: Double?

    public init(
        openMode: HIDOpenMode = .shared,
        printMode: MonitorPrintMode = .changes,
        includeRaw: Bool = false,
        duration: Double? = nil
    ) {
        self.openMode = openMode
        self.printMode = printMode
        self.includeRaw = includeRaw
        self.duration = duration
    }
}

public struct DeadzoneOptions: Equatable, Sendable {
    public static let defaultSeconds: Double = 5

    public var seconds: Double
    public var openMode: HIDOpenMode
    public var includeRaw: Bool

    public init(seconds: Double = DeadzoneOptions.defaultSeconds, openMode: HIDOpenMode = .shared, includeRaw: Bool = false) {
        self.seconds = seconds
        self.openMode = openMode
        self.includeRaw = includeRaw
    }
}

/// The single action performed by `led`.
public enum LEDAction: Equatable, Sendable {
    /// `--off`: every slot `0`.
    case off
    /// `--slot <target> --value <0..3>`: other slots `0`.
    case setSlot(LEDSlotTarget, value: UInt8)
    /// `--slots v0,...,v6`.
    case setSlots([UInt8])
    /// `--raw <low> <high>`: payload bytes sent as-is after Report ID `0x01`.
    case raw(low: UInt8, high: UInt8)
    /// `--walk`: light slots `0...6` one at a time with `value`, advancing on Enter or after `delay` seconds.
    case walk(value: UInt8, delay: Double?)
}

public struct LEDOptions: Equatable, Sendable {
    /// Default `--walk` value. `2` lights the LED under both candidate encodings
    /// (`0/1/2` -> blink, `1/2/3` -> on), so every slot is visibly identifiable.
    public static let defaultWalkValue: UInt8 = 2

    public var openMode: HIDOpenMode
    public var action: LEDAction

    public init(openMode: HIDOpenMode = .shared, action: LEDAction) {
        self.openMode = openMode
        self.action = action
    }
}

public struct BlinkOptions: Equatable, Sendable {
    /// Default `--mode` value: `2` is "Fast Blink" under the descriptor's `0...2` logical range.
    public static let defaultMode: UInt8 = 2

    public var onTime: UInt8
    public var offTime: UInt8
    /// When set, a LED report is also sent putting these slot(s) in `mode`.
    public var led: LEDSlotTarget?
    public var mode: UInt8
    public var allowZero: Bool
    public var openMode: HIDOpenMode

    public init(
        onTime: UInt8,
        offTime: UInt8,
        led: LEDSlotTarget? = nil,
        mode: UInt8 = BlinkOptions.defaultMode,
        allowZero: Bool = false,
        openMode: HIDOpenMode = .shared
    ) {
        self.onTime = onTime
        self.offTime = offTime
        self.led = led
        self.mode = mode
        self.allowZero = allowZero
        self.openMode = openMode
    }
}

/// A fully parsed `swsc-probe` invocation.
public enum ProbeCommand: Equatable, Sendable {
    /// Print help for the root command (`nil`) or a subcommand.
    case help(ProbeSubcommand?)
    case info(InfoOptions)
    case monitor(MonitorOptions)
    case deadzone(DeadzoneOptions)
    case led(LEDOptions)
    case blink(BlinkOptions)
}

/// Process exit codes used by `swsc-probe` (aligned with BSD `sysexits.h` where applicable).
public enum ProbeExitCode: Int32, Sendable {
    case success = 0
    /// The command ran but collected no usable data (e.g. `deadzone` received no samples).
    case noData = 1
    /// `EX_USAGE`: invalid command line.
    case usage = 64
    /// `EX_UNAVAILABLE`: device not found or disconnected.
    case unavailable = 69
    /// `EX_IOERR`: open or report transfer failure.
    case ioError = 74
    /// `EX_NOPERM`: macOS denied access (Input Monitoring).
    case noPermission = 77

    /// Maps a transport error to an exit code.
    public init(_ error: HIDTransportError) {
        switch error {
        case .deviceNotFound, .deviceRemoved:
            self = .unavailable
        case .connectionClosed:
            self = .ioError
        case .openFailed, .reportTransferFailed:
            self = Self(code: error.code ?? .error)
        }
    }

    /// Maps a failed `IOReturn` to an exit code.
    public init(code: IOReturnCode) {
        switch code {
        case .success:
            self = .success
        case .notPermitted, .notPrivileged:
            self = .noPermission
        case .noDevice, .notAttached:
            self = .unavailable
        default:
            self = .ioError
        }
    }
}
