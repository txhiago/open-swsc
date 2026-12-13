import SWSCKit

/// `swsc-probe monitor`: prints decoded Input Reports until Ctrl-C or `--duration`.
@MainActor
enum MonitorCommand {
    static func run(_ options: MonitorOptions) -> ProbeExitCode {
        let session: DeviceSession
        switch DeviceSession.open(mode: options.openMode) {
        case let .opened(opened): session = opened
        case let .failed(code): return code
        }

        let interrupt = InterruptMonitor()
        interrupt.install()
        defer { interrupt.uninstall() }

        let printer = MonitorPrinter(options: options)
        do {
            try session.connection.startInputReports { event in
                printer.handle(event)
            }
        } catch {
            session.close()
            Console.error("error: \(error)")
            return ProbeExitCode(error)
        }

        let limit = options.duration.map { " for \(Console.fixed($0, decimals: 1)) s" } ?? ""
        Console.out("Listening\(limit) (mode: \(options.printMode.rawValue)). Press Ctrl-C to stop.")
        let outcome = RunLoopDriver.run(for: options.duration) {
            interrupt.isInterrupted || session.connection.isRemoved || Console.isStandardOutputClosed
        }

        let removed = session.connection.isRemoved
        session.close()

        let reason =
            removed
            ? "device disconnected"
            : outcome == .deadlineReached
                ? "duration elapsed"
                : Console.isStandardOutputClosed ? "output closed" : "interrupted"
        Console.out(
            "Stopped (\(reason)). Received \(printer.receivedCount) reports, printed \(printer.printedCount), "
                + "decode errors \(printer.undecodableCount), failed callbacks \(printer.transportErrorCount)."
        )
        if printer.receivedCount == 0 {
            Console.out(
                "No reports received. The device usually only reports when a control changes; move the puck or press a button."
            )
        }
        return removed ? .unavailable : .success
    }
}

/// Prints the decisions of `MonitorEventFilter` (which holds the testable logic).
@MainActor
final class MonitorPrinter {
    private let includeRaw: Bool
    private let start = ContinuousClock.now
    private var filter: MonitorEventFilter
    private(set) var printedCount = 0

    var receivedCount: Int { filter.receivedCount }
    var undecodableCount: Int { filter.undecodableCount }
    var transportErrorCount: Int { filter.transportErrorCount }

    init(options: MonitorOptions) {
        includeRaw = options.includeRaw
        filter = MonitorEventFilter(printMode: options.printMode)
    }

    func handle(_ event: InputReportEvent) {
        let elapsed = event.receivedAt - start
        let timestamp =
            "["
            + Console.pad(
                Console.fixed(
                    Double(elapsed.components.seconds)
                        + Double(elapsed.components.attoseconds) / 1e18, decimals: 3), 9) + "s]"

        switch filter.consider(event) {
        case let .transportError(code):
            // The buffer of a failed callback is empty or stale: report the status only.
            printedCount += 1
            Console.out("\(timestamp) report callback failed: \(code) (buffer ignored)")
        case let .undecodable(error):
            printedCount += 1
            Console.out("\(timestamp) undecodable report: \(error) raw: \(HexFormatting.string(event.rawBytes))")
        case let .print(report):
            printedCount += 1
            Console.out("\(timestamp) \(report.summary(includeRaw: includeRaw))")
        case .skip:
            break
        }
    }
}
