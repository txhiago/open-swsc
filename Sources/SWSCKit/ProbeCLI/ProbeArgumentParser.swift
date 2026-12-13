// Dependency-free command-line parser for `swsc-probe`. This file must not import IOKit.

/// A command-line usage error, reported with exit code `ProbeExitCode.usage`.
public struct ProbeArgumentError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    /// The subcommand being parsed, used to point the user at the right `--help`.
    public let subcommand: ProbeSubcommand?

    public init(_ message: String, subcommand: ProbeSubcommand? = nil) {
        self.message = message
        self.subcommand = subcommand
    }

    public var description: String { message }
}

/// Parses `swsc-probe` arguments (without the program name) into a `ProbeCommand`.
///
/// Conventions: options use `--name value` or `--name=value`; each option may appear once;
/// `-h` / `--help` anywhere after a subcommand prints that subcommand's help.
public enum ProbeArgumentParser {
    public static func parse(_ arguments: [String]) throws(ProbeArgumentError) -> ProbeCommand {
        guard let first = arguments.first else {
            throw ProbeArgumentError("Missing subcommand.")
        }
        let rest = Array(arguments.dropFirst())

        let subcommand: ProbeSubcommand
        switch first {
        case "-h", "--help":
            return .help(nil)
        case "help":
            guard let topic = rest.first else { return .help(nil) }
            guard rest.count == 1, let subcommand = ProbeSubcommand(rawValue: topic) else {
                throw ProbeArgumentError("Unknown help topic '\(rest.joined(separator: " "))'.")
            }
            return .help(subcommand)
        default:
            guard let parsed = ProbeSubcommand(rawValue: first) else {
                throw ProbeArgumentError("Unknown subcommand '\(first)'.")
            }
            subcommand = parsed
        }

        if rest.contains("-h") || rest.contains("--help") {
            return .help(subcommand)
        }

        var scanner = ArgumentScanner(subcommand: subcommand, tokens: rest)
        switch subcommand {
        case .info: return .info(try parseInfo(&scanner))
        case .monitor: return .monitor(try parseMonitor(&scanner))
        case .deadzone: return .deadzone(try parseDeadzone(&scanner))
        case .led: return .led(try parseLED(&scanner))
        case .blink: return .blink(try parseBlink(&scanner))
        }
    }

    // MARK: - Subcommands

    private static func parseInfo(_ scanner: inout ArgumentScanner) throws(ProbeArgumentError) -> InfoOptions {
        var options = InfoOptions()
        while let option = try scanner.nextOption() {
            switch option.name {
            case "--seize":
                try scanner.flag(option)
                options.openMode = .seize
            case "--read-features":
                try scanner.flag(option)
                options.readFeatures = true
            default:
                throw scanner.unknown(option)
            }
        }
        return options
    }

    private static func parseMonitor(_ scanner: inout ArgumentScanner) throws(ProbeArgumentError) -> MonitorOptions {
        var options = MonitorOptions()
        var printAll = false
        var buttonsOnly = false
        while let option = try scanner.nextOption() {
            switch option.name {
            case "--seize":
                try scanner.flag(option)
                options.openMode = .seize
            case "--raw":
                try scanner.flag(option)
                options.includeRaw = true
            case "--all":
                try scanner.flag(option)
                printAll = true
            case "--buttons-only":
                try scanner.flag(option)
                buttonsOnly = true
            case "--duration":
                options.duration = try scanner.positiveSeconds(try scanner.value(for: option), option: option)
            default:
                throw scanner.unknown(option)
            }
        }
        if printAll && buttonsOnly {
            throw scanner.error("--all and --buttons-only cannot be combined.")
        }
        options.printMode = printAll ? .all : (buttonsOnly ? .buttonsOnly : .changes)
        return options
    }

    private static func parseDeadzone(_ scanner: inout ArgumentScanner) throws(ProbeArgumentError) -> DeadzoneOptions {
        var options = DeadzoneOptions()
        while let option = try scanner.nextOption() {
            switch option.name {
            case "--seconds":
                options.seconds = try scanner.positiveSeconds(try scanner.value(for: option), option: option)
            case "--seize":
                try scanner.flag(option)
                options.openMode = .seize
            case "--raw":
                try scanner.flag(option)
                options.includeRaw = true
            default:
                throw scanner.unknown(option)
            }
        }
        return options
    }

    private static func parseLED(_ scanner: inout ArgumentScanner) throws(ProbeArgumentError) -> LEDOptions {
        var openMode = HIDOpenMode.shared
        var actions: [String] = []
        var off = false
        var slot: LEDSlotTarget?
        var slots: [UInt8]?
        var raw: (low: UInt8, high: UInt8)?
        var walk = false
        var value: UInt8?
        var delay: Double?

        while let option = try scanner.nextOption() {
            switch option.name {
            case "--seize":
                try scanner.flag(option)
                openMode = .seize
            case "--off":
                try scanner.flag(option)
                off = true
                actions.append(option.name)
            case "--slot":
                let text = try scanner.value(for: option)
                guard let target = LEDSlotTarget(argument: text) else {
                    throw scanner.error("Invalid value '\(text)' for --slot (expected 0..6, rec, or all).")
                }
                slot = target
                actions.append(option.name)
            case "--slots":
                slots = try parseSlotList(try scanner.value(for: option), scanner: scanner)
                actions.append(option.name)
            case "--raw":
                let lowText = try scanner.value(for: option)
                let highText = try scanner.nextValue(for: option, label: "second payload byte")
                guard let low = HexFormatting.parseByte(lowText), let high = HexFormatting.parseByte(highText) else {
                    throw scanner.error(
                        "--raw expects two hex bytes, e.g. --raw 0x15 0x00 (got '\(lowText)' '\(highText)').")
                }
                raw = (low, high)
                actions.append(option.name)
            case "--walk":
                try scanner.flag(option)
                walk = true
                actions.append(option.name)
            case "--value":
                value = UInt8(try scanner.integer(try scanner.value(for: option), in: 0...3, option: option))
            case "--delay":
                delay = try scanner.positiveSeconds(try scanner.value(for: option), option: option)
            default:
                throw scanner.unknown(option)
            }
        }

        guard actions.count == 1 else {
            throw scanner.error("Choose exactly one of --off, --slot, --slots, --raw, or --walk.")
        }
        if delay != nil && !walk {
            throw scanner.error("--delay can only be used with --walk.")
        }

        let action: LEDAction
        if off {
            try rejectValue(value, with: "--off", scanner: scanner)
            action = .off
        } else if let slot {
            guard let value else {
                throw scanner.error("--slot requires --value <0..3>.")
            }
            action = .setSlot(slot, value: value)
        } else if let slots {
            try rejectValue(value, with: "--slots", scanner: scanner)
            action = .setSlots(slots)
        } else if let raw {
            try rejectValue(value, with: "--raw", scanner: scanner)
            action = .raw(low: raw.low, high: raw.high)
        } else {
            let walkValue = value ?? LEDOptions.defaultWalkValue
            guard (1...3).contains(walkValue) else {
                throw scanner.error("--walk requires --value 1, 2, or 3 (0 would leave every LED dark).")
            }
            action = .walk(value: walkValue, delay: delay)
        }
        return LEDOptions(openMode: openMode, action: action)
    }

    private static func parseBlink(_ scanner: inout ArgumentScanner) throws(ProbeArgumentError) -> BlinkOptions {
        var onTime: Int?
        var offTime: Int?
        var led: LEDSlotTarget?
        var mode: UInt8?
        var allowZero = false
        var openMode = HIDOpenMode.shared

        while let option = try scanner.nextOption() {
            switch option.name {
            case "--on":
                onTime = try scanner.integer(try scanner.value(for: option), in: 0...255, option: option)
            case "--off":
                offTime = try scanner.integer(try scanner.value(for: option), in: 0...255, option: option)
            case "--led":
                let text = try scanner.value(for: option)
                guard let target = LEDSlotTarget(argument: text) else {
                    throw scanner.error("Invalid value '\(text)' for --led (expected 0..6, rec, or all).")
                }
                led = target
            case "--mode":
                mode = UInt8(try scanner.integer(try scanner.value(for: option), in: 0...3, option: option))
            case "--allow-zero":
                try scanner.flag(option)
                allowZero = true
            case "--seize":
                try scanner.flag(option)
                openMode = .seize
            default:
                throw scanner.unknown(option)
            }
        }

        guard let onTime, let offTime else {
            throw scanner.error("blink requires both --on <1..255> and --off <1..255>.")
        }
        if !allowZero && (onTime == 0 || offTime == 0) {
            throw scanner.error(
                "Blink timing 0 is the HID Null State (valid range 1..255); pass --allow-zero to send it anyway.")
        }
        if mode != nil && led == nil {
            throw scanner.error("--mode can only be used together with --led.")
        }
        return BlinkOptions(
            onTime: UInt8(onTime),
            offTime: UInt8(offTime),
            led: led,
            mode: mode ?? BlinkOptions.defaultMode,
            allowZero: allowZero,
            openMode: openMode
        )
    }

    // MARK: - Helpers

    private static func parseSlotList(_ text: String, scanner: ArgumentScanner) throws(ProbeArgumentError) -> [UInt8] {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == HardwareConstants.ledSlotCount else {
            throw scanner.error(
                "--slots expects exactly \(HardwareConstants.ledSlotCount) comma-separated values (got \(parts.count))."
            )
        }
        var values: [UInt8] = []
        for part in parts {
            guard let value = UInt8(part), HardwareConstants.ledValueRange.contains(value) else {
                throw scanner.error("Invalid --slots value '\(part)' (expected 0..3).")
            }
            values.append(value)
        }
        return values
    }

    private static func rejectValue(_ value: UInt8?, with action: String, scanner: ArgumentScanner)
        throws(ProbeArgumentError)
    {
        if value != nil {
            throw scanner.error("--value cannot be combined with \(action).")
        }
    }
}

/// Sequential option reader with duplicate detection.
struct ArgumentScanner {
    struct Option {
        let name: String
        let inlineValue: String?
    }

    let subcommand: ProbeSubcommand
    private let tokens: [String]
    private var index = 0
    private var seen: Set<String> = []

    init(subcommand: ProbeSubcommand, tokens: [String]) {
        self.subcommand = subcommand
        self.tokens = tokens
    }

    func error(_ message: String) -> ProbeArgumentError {
        ProbeArgumentError(message, subcommand: subcommand)
    }

    func unknown(_ option: Option) -> ProbeArgumentError {
        error("Unknown option '\(option.name)' for '\(subcommand.rawValue)'.")
    }

    mutating func nextOption() throws(ProbeArgumentError) -> Option? {
        guard index < tokens.count else { return nil }
        let token = tokens[index]
        index += 1

        guard token.hasPrefix("--"), token.count > 2 else {
            throw error("Unexpected argument '\(token)'.")
        }
        var name = token
        var inlineValue: String?
        if let equals = token.firstIndex(of: "=") {
            name = String(token[..<equals])
            inlineValue = String(token[token.index(after: equals)...])
        }
        guard seen.insert(name).inserted else {
            throw error("Option \(name) was given more than once.")
        }
        return Option(name: name, inlineValue: inlineValue)
    }

    mutating func value(for option: Option) throws(ProbeArgumentError) -> String {
        if let inlineValue = option.inlineValue {
            return inlineValue
        }
        return try nextValue(for: option, label: "value")
    }

    mutating func nextValue(for option: Option, label: String) throws(ProbeArgumentError) -> String {
        guard index < tokens.count else {
            throw error("Missing \(label) for \(option.name).")
        }
        defer { index += 1 }
        return tokens[index]
    }

    func flag(_ option: Option) throws(ProbeArgumentError) {
        if option.inlineValue != nil {
            throw error("\(option.name) does not take a value.")
        }
    }

    func integer(_ text: String, in range: ClosedRange<Int>, option: Option) throws(ProbeArgumentError) -> Int {
        guard let value = Int(text), range.contains(value) else {
            throw error(
                "Invalid value '\(text)' for \(option.name) (expected \(range.lowerBound)..\(range.upperBound)).")
        }
        return value
    }

    func positiveSeconds(_ text: String, option: Option) throws(ProbeArgumentError) -> Double {
        guard let value = Double(text), value.isFinite, value > 0 else {
            throw error("Invalid value '\(text)' for \(option.name) (expected a positive number of seconds).")
        }
        return value
    }
}
