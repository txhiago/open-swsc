import SWSCKit

/// `swsc-probe deadzone`: samples the resting puck and suggests per-axis deadzones.
@MainActor
enum DeadzoneCommand {
    /// Below this many samples the statistics are flagged as low-confidence.
    static let lowSampleThreshold = 10

    static func run(_ options: DeadzoneOptions) -> ProbeExitCode {
        let session: DeviceSession
        switch DeviceSession.open(mode: options.openMode) {
        case let .opened(opened): session = opened
        case let .failed(code): return code
        }

        let interrupt = InterruptMonitor()
        interrupt.install()
        defer { interrupt.uninstall() }

        let collector = DeadzoneCollector(includeRaw: options.includeRaw)
        Console.out("Do not touch the puck. Sampling for \(Console.fixed(options.seconds, decimals: 1)) s (Ctrl-C to stop early)...")

        // Seed with the current state: the device may only send reports when something changes.
        switch session.connection.getReport(kind: .input, reportID: HardwareConstants.inputReportID, length: HardwareConstants.inputReportLength) {
        case let .success(bytes):
            if let report = try? InputReport(bytes: bytes) {
                collector.addSeed(report)
                Console.out("Initial state (GetReport): \(report.summary(includeRaw: options.includeRaw))")
            } else {
                Console.out("Initial state (GetReport) could not be decoded: \(HexFormatting.string(bytes))")
            }
        case let .failure(error):
            Console.out("Initial state (GetReport) unavailable: \(error)")
        }

        do {
            try session.connection.startInputReports { event in
                collector.handle(event)
            }
        } catch {
            session.close()
            Console.error("error: \(error)")
            return ProbeExitCode(error)
        }

        RunLoopDriver.run(for: options.seconds) {
            interrupt.isInterrupted || session.connection.isRemoved
        }
        let removed = session.connection.isRemoved
        let interrupted = interrupt.isInterrupted
        session.close()

        if removed {
            Console.error("error: \(HIDTransportError.deviceRemoved)")
        } else if interrupted {
            Console.out("Interrupted; showing the samples collected so far.")
        }

        Console.out("Samples: \(collector.analyzer.sampleCount) (\(collector.callbackCount) from input reports, "
            + "\(collector.seedCount) from GetReport, \(collector.errorCount) undecodable).")

        guard let summary = collector.analyzer.summary() else {
            Console.out("No samples were collected, so no deadzone can be suggested.")
            Console.out("Check the Input Monitoring permission (swsc-probe info), or try again with --seize.")
            return removed ? .unavailable : .noData
        }

        printTable(summary)
        if summary.sampleCount < lowSampleThreshold {
            Console.out("")
            Console.out("Only \(summary.sampleCount) sample(s). The device usually reports only on change, so a low count")
            Console.out("at rest suggests little or no jitter; the suggestion still covers the observed resting offset.")
        }
        return removed ? .unavailable : .success
    }

    private static func printTable(_ summary: DeadzoneAnalyzer.Summary) {
        let headers = ["Axis", "Samples", "Min", "Max", "Mean", "PeakToPeak", "Max|v|", "Max|v-mean|", "Deadzone"]
        let widths = [4, 8, 6, 6, 8, 11, 7, 12, 9]
        func row(_ columns: [String]) -> String {
            zip(columns, widths).map { Console.pad($0, $1) }.joined(separator: " ")
        }
        Console.out("")
        Console.out(row(headers))
        for axis in DeadzoneAnalyzer.Axis.allCases {
            let stats = summary.statistics(for: axis)
            Console.out(row([
                axis.rawValue,
                String(stats.sampleCount),
                String(stats.min),
                String(stats.max),
                Console.fixed(stats.mean),
                String(stats.peakToPeak),
                String(stats.maxAbsFromZero),
                Console.fixed(stats.maxAbsFromMean),
                String(stats.suggestedDeadzone),
            ]))
        }
        Console.out("")
        let margin = DeadzoneAnalyzer().minimumMargin
        Console.out("Deadzone = min(511, Max|v| + max(\(margin), PeakToPeak)), as a radius around 0 in axis units (-512...511).")
    }
}

@MainActor
final class DeadzoneCollector {
    private(set) var analyzer = DeadzoneAnalyzer()
    private(set) var callbackCount = 0
    private(set) var seedCount = 0
    private(set) var errorCount = 0
    private let includeRaw: Bool

    init(includeRaw: Bool) {
        self.includeRaw = includeRaw
    }

    func addSeed(_ report: InputReport) {
        seedCount += 1
        analyzer.add(report)
    }

    func handle(_ event: InputReportEvent) {
        switch event.report {
        case let .success(report):
            callbackCount += 1
            analyzer.add(report)
            if includeRaw {
                Console.out(report.summary(includeRaw: true))
            }
        case let .failure(error):
            errorCount += 1
            if includeRaw {
                Console.out("undecodable report: \(error) raw: \(HexFormatting.string(event.rawBytes))")
            }
        }
    }
}
