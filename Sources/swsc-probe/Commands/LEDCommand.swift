import SWSCKit

/// `swsc-probe led`: writes Feature Report ID 1 (LED states).
@MainActor
enum LEDCommand {
    static func run(_ options: LEDOptions) -> ProbeExitCode {
        let session: DeviceSession
        switch DeviceSession.open(mode: options.openMode) {
        case let .opened(opened): session = opened
        case let .failed(code): return code
        }
        defer { session.close() }

        switch options.action {
        case .off:
            return exitCode(send(.allOff, session: session, label: "all off"))
        case let .setSlot(target, value):
            do {
                return exitCode(
                    send(try target.report(value: value), session: session, label: "\(describe(target)) = \(value)"))
            } catch {
                Console.error("error: \(error)")
                return .usage
            }
        case let .setSlots(values):
            do {
                return exitCode(send(try LEDStateReport(slotValues: values), session: session, label: "slots"))
            } catch {
                Console.error("error: \(error)")
                return .usage
            }
        case let .raw(low, high):
            let bytes = [HardwareConstants.ledStateReportID, low, high]
            let decoded = LEDStateReport(payload: UInt16(low) | UInt16(high) << 8)
            warnIfRejected(decoded)
            let code = session.sendFeature(bytes, label: "raw")
            printSlots(decoded)
            if high & 0xC0 != 0 {
                Console.out("  note: padding bits 14-15 are set in this raw payload.")
            }
            return exitCode(code)
        case let .walk(value, delay):
            return walk(value: value, delay: delay, session: session)
        }
    }

    private static func walk(value: UInt8, delay: Double?, session: DeviceSession) -> ProbeExitCode {
        let interrupt = InterruptMonitor()
        interrupt.install()
        defer { interrupt.uninstall() }

        let stdin = StdinLineReader()
        if delay == nil {
            stdin.start()
        }
        defer { stdin.stop() }

        let advance = delay.map { "advancing every \(Console.fixed($0, decimals: 1)) s" } ?? "press Enter to advance"
        Console.out("Walking LED slots 0-6 with value \(value); \(advance). Ctrl-C aborts and switches all LEDs off.")

        var worstCode = IOReturnCode.success
        for slot in 0..<HardwareConstants.ledSlotCount {
            guard !interrupt.isInterrupted, !session.connection.isRemoved else { break }
            let report: LEDStateReport
            do {
                report = try LEDStateReport().settingValue(value, at: slot)
            } catch {
                Console.error("error: \(error)")
                return .usage
            }
            Console.out("")
            Console.out("Slot \(slot) (\(slotName(slot))): check that this LED lights up.")
            let code = send(report, session: session, label: "slot \(slot) = \(value)")
            if !code.isSuccess {
                worstCode = code
            }

            if delay == nil {
                Console.out("Press Enter for the next slot...")
            }
            RunLoopDriver.run(for: delay) {
                interrupt.isInterrupted || session.connection.isRemoved || stdin.consumeLine()
                    || stdin.reachedEndOfInput
            }
            if delay == nil && stdin.reachedEndOfInput {
                Console.out("Standard input closed; stopping the walk (use --delay for unattended runs).")
                break
            }
        }

        Console.out("")
        if interrupt.isInterrupted {
            Console.out("Interrupted.")
        }
        if session.connection.isRemoved {
            Console.error("error: \(HIDTransportError.deviceRemoved)")
            return .unavailable
        }
        let offCode = send(.allOff, session: session, label: "all off")
        if !offCode.isSuccess {
            worstCode = offCode
        }
        return exitCode(worstCode)
    }

    @discardableResult
    private static func send(_ report: LEDStateReport, session: DeviceSession, label: String) -> IOReturnCode {
        warnIfRejected(report)
        let code = session.sendFeature(report.bytes, label: label)
        printSlots(report)
        return code
    }

    private static func printSlots(_ report: LEDStateReport) {
        Console.out("  " + report.slotValuesDescription)
    }

    private static func warnIfRejected(_ report: LEDStateReport) {
        if report.containsFirmwareRejectedValue {
            Console.out(
                "note: value 3 is rejected by the firmware with a USB STALL; the LEDs keep their previous state.")
        }
    }

    private static func slotName(_ slot: Int) -> String {
        slot == HardwareConstants.recLEDSlot ? "red REC LED" : "amber LED of button \(slot + 1)"
    }

    private static func describe(_ target: LEDSlotTarget) -> String {
        switch target {
        case .all: return "all slots"
        case let .slot(slot): return "slot \(slot)"
        }
    }

    private static func exitCode(_ code: IOReturnCode) -> ProbeExitCode {
        code.isSuccess ? .success : ProbeExitCode(code: code)
    }
}
