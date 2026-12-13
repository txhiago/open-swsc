import Testing

@testable import SWSCKit

@Suite("swsc-probe argument parser")
struct ProbeArgumentParserTests {
    private func parse(_ line: String) throws -> ProbeCommand {
        try ProbeArgumentParser.parse(line.split(separator: " ").map(String.init))
    }

    private func expectUsageError(
        _ line: String, subcommand: ProbeSubcommand?, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        do {
            let command = try parse(line)
            Issue.record("Expected a usage error for '\(line)', got \(command)", sourceLocation: sourceLocation)
        } catch let error as ProbeArgumentError {
            #expect(error.subcommand == subcommand, sourceLocation: sourceLocation)
            #expect(!error.message.isEmpty, sourceLocation: sourceLocation)
        } catch {
            Issue.record("Unexpected error \(error)", sourceLocation: sourceLocation)
        }
    }

    // MARK: Root and help

    @Test func rootHelp() throws {
        #expect(try parse("--help") == .help(nil))
        #expect(try parse("-h") == .help(nil))
        #expect(try parse("help") == .help(nil))
        #expect(try parse("help led") == .help(.led))
    }

    @Test(arguments: ProbeSubcommand.allCases)
    func subcommandHelp(_ subcommand: ProbeSubcommand) throws {
        #expect(try parse("\(subcommand.rawValue) --help") == .help(subcommand))
        #expect(try parse("\(subcommand.rawValue) -h") == .help(subcommand))
        #expect(!ProbeHelp.text(for: subcommand).isEmpty)
        #expect(ProbeHelp.text(for: subcommand).contains("USAGE: swsc-probe \(subcommand.rawValue)"))
    }

    @Test func rootErrors() {
        #expect(throws: ProbeArgumentError("Missing subcommand.")) {
            try ProbeArgumentParser.parse([])
        }
        expectUsageError("bogus", subcommand: nil)
        expectUsageError("help bogus", subcommand: nil)
    }

    // MARK: info

    @Test func info() throws {
        #expect(try parse("info") == .info(InfoOptions()))
        #expect(try parse("info --seize --read-features") == .info(InfoOptions(openMode: .seize, readFeatures: true)))
        expectUsageError("info --raw", subcommand: .info)
        expectUsageError("info extra", subcommand: .info)
        expectUsageError("info --seize --seize", subcommand: .info)
        expectUsageError("info --seize=yes", subcommand: .info)
    }

    // MARK: monitor

    @Test func monitor() throws {
        #expect(try parse("monitor") == .monitor(MonitorOptions()))
        #expect(
            try parse("monitor --seize --raw --all --duration 2.5")
                == .monitor(MonitorOptions(openMode: .seize, printMode: .all, includeRaw: true, duration: 2.5))
        )
        #expect(try parse("monitor --buttons-only") == .monitor(MonitorOptions(printMode: .buttonsOnly)))
        #expect(try parse("monitor --duration=10") == .monitor(MonitorOptions(duration: 10)))
    }

    @Test func monitorErrors() {
        expectUsageError("monitor --all --buttons-only", subcommand: .monitor)
        expectUsageError("monitor --duration", subcommand: .monitor)
        expectUsageError("monitor --duration 0", subcommand: .monitor)
        expectUsageError("monitor --duration -1", subcommand: .monitor)
        expectUsageError("monitor --duration abc", subcommand: .monitor)
        expectUsageError("monitor --duration inf", subcommand: .monitor)
        expectUsageError("monitor -x", subcommand: .monitor)
    }

    // MARK: deadzone

    @Test func deadzone() throws {
        #expect(try parse("deadzone") == .deadzone(DeadzoneOptions(seconds: 5)))
        #expect(
            try parse("deadzone --seconds 12 --seize --raw")
                == .deadzone(DeadzoneOptions(seconds: 12, openMode: .seize, includeRaw: true))
        )
        expectUsageError("deadzone --seconds 0", subcommand: .deadzone)
        expectUsageError("deadzone --all", subcommand: .deadzone)
    }

    // MARK: led

    @Test func ledActions() throws {
        #expect(try parse("led --off") == .led(LEDOptions(action: .off)))
        #expect(try parse("led --seize --off") == .led(LEDOptions(openMode: .seize, action: .off)))
        #expect(try parse("led --slot 3 --value 2") == .led(LEDOptions(action: .setSlot(.slot(3), value: 2))))
        #expect(try parse("led --slot rec --value 1") == .led(LEDOptions(action: .setSlot(.slot(6), value: 1))))
        #expect(try parse("led --slot all --value 0") == .led(LEDOptions(action: .setSlot(.all, value: 0))))
        #expect(try parse("led --slots 1,0,0,0,0,0,3") == .led(LEDOptions(action: .setSlots([1, 0, 0, 0, 0, 0, 3]))))
        #expect(try parse("led --raw 0x15 00") == .led(LEDOptions(action: .raw(low: 0x15, high: 0x00))))
        #expect(try parse("led --raw FF 3f") == .led(LEDOptions(action: .raw(low: 0xFF, high: 0x3F))))
        #expect(try parse("led --walk") == .led(LEDOptions(action: .walk(value: 2, delay: nil))))
        #expect(try parse("led --walk --value 1 --delay 0.5") == .led(LEDOptions(action: .walk(value: 1, delay: 0.5))))
    }

    @Test func ledErrors() {
        expectUsageError("led", subcommand: .led)
        expectUsageError("led --off --walk", subcommand: .led)
        expectUsageError("led --slot 3", subcommand: .led)
        expectUsageError("led --slot 7 --value 1", subcommand: .led)
        expectUsageError("led --slot 3 --value 4", subcommand: .led)
        expectUsageError("led --off --value 1", subcommand: .led)
        expectUsageError("led --slots 1,0,0", subcommand: .led)
        expectUsageError("led --slots 1,0,0,0,0,0,4", subcommand: .led)
        expectUsageError("led --slots 1,0,0,0,0,0,", subcommand: .led)
        expectUsageError("led --raw 0x15", subcommand: .led)
        expectUsageError("led --raw 0x15 0x100", subcommand: .led)
        expectUsageError("led --raw zz 00", subcommand: .led)
        expectUsageError("led --walk --value 0", subcommand: .led)
        expectUsageError("led --off --delay 1", subcommand: .led)
        expectUsageError("led --walk --delay 0", subcommand: .led)
    }

    // MARK: blink

    @Test func blink() throws {
        #expect(try parse("blink --on 1 --off 255") == .blink(BlinkOptions(onTime: 1, offTime: 255)))
        #expect(
            try parse("blink --on 50 --off 20 --led rec --mode 3 --seize")
                == .blink(BlinkOptions(onTime: 50, offTime: 20, led: .slot(6), mode: 3, openMode: .seize))
        )
        #expect(
            try parse("blink --on 10 --off 10 --led all")
                == .blink(BlinkOptions(onTime: 10, offTime: 10, led: .all, mode: 2)))
        #expect(
            try parse("blink --on 0 --off 0 --allow-zero")
                == .blink(BlinkOptions(onTime: 0, offTime: 0, allowZero: true))
        )
    }

    @Test func blinkErrors() {
        expectUsageError("blink", subcommand: .blink)
        expectUsageError("blink --on 10", subcommand: .blink)
        expectUsageError("blink --on 0 --off 10", subcommand: .blink)
        expectUsageError("blink --on 10 --off 0", subcommand: .blink)
        expectUsageError("blink --on 256 --off 10", subcommand: .blink)
        expectUsageError("blink --on -1 --off 10", subcommand: .blink)
        expectUsageError("blink --on 10 --off 10 --mode 2", subcommand: .blink)
        expectUsageError("blink --on 10 --off 10 --led 9", subcommand: .blink)
        expectUsageError("blink --on 10 --off 10 --led 1 --mode 4", subcommand: .blink)
    }

    // MARK: Exit codes

    @Test func exitCodes() {
        #expect(ProbeExitCode(HIDTransportError.deviceNotFound(vendorID: 0x045E, productID: 0x0033)) == .unavailable)
        #expect(ProbeExitCode(HIDTransportError.openFailed(mode: .shared, code: .notPermitted)) == .noPermission)
        #expect(ProbeExitCode(HIDTransportError.openFailed(mode: .seize, code: .exclusiveAccess)) == .ioError)
        #expect(ProbeExitCode(HIDTransportError.deviceRemoved) == .unavailable)
        #expect(ProbeExitCode(code: .notPrivileged) == .noPermission)
        #expect(ProbeExitCode(code: .timeout) == .ioError)
    }
}

@Suite("Formatting helpers")
struct FormattingTests {
    @Test func hexFormatting() {
        #expect(HexFormatting.string([0x01, 0xFF, 0x0A]) == "01 ff 0a")
        #expect(HexFormatting.string([UInt8]()).isEmpty)
        #expect(HexFormatting.prefixed(0x11, minimumDigits: 3) == "0x011")
        #expect(HexFormatting.prefixed(0xE000_02E2, minimumDigits: 8) == "0xe00002e2")
    }

    @Test(arguments: [("0x1F", UInt8(0x1F)), ("1f", 0x1F), ("7", 7), ("00", 0), ("0XfF", 0xFF)])
    func hexParsing(_ text: String, _ expected: UInt8) {
        #expect(HexFormatting.parseByte(text) == expected)
    }

    @Test(arguments: ["", "0x", "100", "g1", "+1", "-1", "0x1FF"])
    func invalidHexParsing(_ text: String) {
        #expect(HexFormatting.parseByte(text) == nil)
    }

    @Test func ioReturnDescriptions() {
        #expect(IOReturnCode.notPermitted.description == "kIOReturnNotPermitted (0xe00002e2)")
        #expect(IOReturnCode.exclusiveAccess.description == "kIOReturnExclusiveAccess (0xe00002c5)")
        #expect(IOReturnCode.success.isSuccess)
        #expect(IOReturnCode(rawValue: 0x1234).description == "IOReturn (0x00001234)")
    }

    @Test func transportErrorsAreActionable() {
        let denied = HIDTransportError.openFailed(mode: .shared, code: .notPermitted).description
        #expect(denied.contains("Input Monitoring"))
        let busy = HIDTransportError.openFailed(mode: .seize, code: .exclusiveAccess).description
        #expect(busy.contains("exclusive access"))
        #expect(
            HIDTransportError.deviceNotFound(vendorID: 0x045E, productID: 0x0033).description.contains("0x045e:0x0033"))
    }

    @Test func deviceInfoLines() {
        let info = HIDDeviceInfo(
            vendorID: 0x045E, productID: 0x0033, product: "Strategic Commander", openedByEventSystem: true)
        let lines = info.formattedLines()
        #expect(lines.contains("Vendor ID: 0x045e (1118)"))
        #expect(lines.contains("Product ID: 0x0033 (51)"))
        #expect(lines.contains("Serial number: n/a"))
        #expect(lines.contains("Opened by macOS event system: yes"))
    }
}
