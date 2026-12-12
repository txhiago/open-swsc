/// Pure, testable event handling behind `swsc-probe monitor` and `swsc-probe deadzone`.
///
/// Both types consume `InputReportEvent.outcome`, so a callback with a failure status
/// (`kIOReturnAborted`, `kIOReturnOverrun`, ...) is counted as a transport error and its
/// buffer is never decoded, printed as a report, or fed into statistics.

/// Decides what `swsc-probe monitor` prints for each input report event.
public struct MonitorEventFilter: Sendable {
    /// What to do with one event.
    public enum Decision: Equatable, Sendable {
        /// Print the decoded report.
        case print(InputReport)
        /// The report is valid but unchanged for the current print mode.
        case skip
        /// The bytes are not a valid Input Report ID 1.
        case undecodable(ReportError)
        /// The callback reported a failure status; the buffer was ignored.
        case transportError(IOReturnCode)
    }

    public let printMode: MonitorPrintMode
    /// Every event seen, including failed callbacks.
    public private(set) var receivedCount = 0
    /// Valid reports seen.
    public private(set) var reportCount = 0
    /// Successful callbacks whose bytes did not decode.
    public private(set) var undecodableCount = 0
    /// Callbacks with a failure status.
    public private(set) var transportErrorCount = 0
    /// The last valid report, used for change detection.
    public private(set) var previous: InputReport?

    public init(printMode: MonitorPrintMode) {
        self.printMode = printMode
    }

    public mutating func consider(_ event: InputReportEvent) -> Decision {
        receivedCount += 1
        switch event.outcome {
        case let .transportError(code):
            transportErrorCount += 1
            return .transportError(code)
        case let .undecodable(error):
            undecodableCount += 1
            return .undecodable(error)
        case let .report(report):
            reportCount += 1
            defer { previous = report }
            return shouldPrint(report) ? .print(report) : .skip
        }
    }

    private func shouldPrint(_ report: InputReport) -> Bool {
        guard let previous else { return true }
        switch printMode {
        case .all: return true
        case .changes: return !report.hasSameControlState(as: previous)
        case .buttonsOnly: return !report.hasSameButtonState(as: previous)
        }
    }
}

/// Feeds `swsc-probe deadzone` samples into a `DeadzoneAnalyzer`, accepting only valid reports.
public struct DeadzoneSampler: Sendable {
    public private(set) var analyzer: DeadzoneAnalyzer
    /// Samples taken from input report callbacks.
    public private(set) var inputReportCount = 0
    /// Samples taken from the initial `GetReport`.
    public private(set) var seedCount = 0
    /// Successful callbacks whose bytes did not decode (not sampled).
    public private(set) var undecodableCount = 0
    /// Callbacks with a failure status (not sampled).
    public private(set) var transportErrorCount = 0

    public init(analyzer: DeadzoneAnalyzer = DeadzoneAnalyzer()) {
        self.analyzer = analyzer
    }

    /// Adds the report returned by the initial `GetReport`.
    public mutating func addSeed(_ report: InputReport) {
        seedCount += 1
        analyzer.add(report)
    }

    /// Adds `event` to the statistics only if it carries a valid report; returns its outcome.
    @discardableResult
    public mutating func add(_ event: InputReportEvent) -> InputReportEvent.Outcome {
        switch event.outcome {
        case let .report(report):
            inputReportCount += 1
            analyzer.add(report)
        case .undecodable:
            undecodableCount += 1
        case .transportError:
            transportErrorCount += 1
        }
        return event.outcome
    }
}
