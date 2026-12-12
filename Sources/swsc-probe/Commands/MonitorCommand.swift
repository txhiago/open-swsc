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
            interrupt.isInterrupted || session.connection.isRemoved
        }

        let removed = session.connection.isRemoved
        session.close()

        let reason = removed ? "device disconnected" : (outcome == .deadlineReached ? "duration elapsed" : "interrupted")
        Console.out(
            "Stopped (\(reason)). Received \(printer.receivedCount) reports, printed \(printer.printedCount), "
                + "decode errors \(printer.errorCount)."
        )
        if printer.receivedCount == 0 {
            Console.out("No reports received. The device usually only reports when a control changes; move the puck or press a button.")
        }
        return removed ? .unavailable : .success
    }
}

@MainActor
final class MonitorPrinter {
    private let options: MonitorOptions
    private let start = ContinuousClock.now
    private var previous: InputReport?
    private(set) var receivedCount = 0
    private(set) var printedCount = 0
    private(set) var errorCount = 0

    init(options: MonitorOptions) {
        self.options = options
    }

    func handle(_ event: InputReportEvent) {
        receivedCount += 1
        let elapsed = event.receivedAt - start
        let timestamp = "[" + Console.pad(Console.fixed(Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18, decimals: 3), 9) + "s]"

        if !event.result.isSuccess {
            Console.out("\(timestamp) report callback status: \(event.result)")
        }

        switch event.report {
        case let .failure(error):
            errorCount += 1
            printedCount += 1
            Console.out("\(timestamp) undecodable report: \(error) raw: \(HexFormatting.string(event.rawBytes))")
        case let .success(report):
            defer { previous = report }
            guard shouldPrint(report) else { return }
            printedCount += 1
            Console.out("\(timestamp) \(report.summary(includeRaw: options.includeRaw))")
        }
    }

    private func shouldPrint(_ report: InputReport) -> Bool {
        guard let previous else { return true }
        switch options.printMode {
        case .all: return true
        case .changes: return !report.hasSameControlState(as: previous)
        case .buttonsOnly: return !report.hasSameButtonState(as: previous)
        }
    }
}
