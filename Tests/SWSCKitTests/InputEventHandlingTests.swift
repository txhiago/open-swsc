import Testing

@testable import SWSCKit

/// Input report callbacks with a failure status must never be decoded, printed as reports,
/// or fed into the deadzone statistics: IOKit may hand over an empty or stale buffer.
@Suite("Input report event handling")
struct InputEventHandlingTests {
    private static let failureCodes: [IOReturnCode] = [.aborted, .overrun, .error, .notResponding]

    private func event(_ bytes: [UInt8], result: IOReturnCode = .success) -> InputReportEvent {
        InputReportEvent(rawBytes: bytes, receivedAt: .now, result: result)
    }

    // MARK: InputReportEvent.outcome

    @Test func successfulCallbackDecodes() throws {
        let bytes = InputReportFixture.bytes(x: -3, y: 4, rz: 5, buttonMask: 0x001, profile: 2)
        let decoded = event(bytes)
        #expect(decoded.outcome == .report(try InputReport(bytes: bytes)))
        #expect(decoded.report?.x == -3)
    }

    @Test func successfulCallbackWithBadBytesIsUndecodable() {
        let decoded = event([0x01, 0x00])
        #expect(decoded.outcome == .undecodable(.invalidLength(expected: 7, actual: 2)))
        #expect(decoded.report == nil)
    }

    @Test(arguments: failureCodes)
    func failedCallbackIsNeverDecoded(code: IOReturnCode) {
        // A perfectly valid (stale) buffer must still be ignored when the status is a failure.
        let stale = event(InputReportFixture.bytes(x: 100, y: -100, rz: 7), result: code)
        #expect(stale.outcome == .transportError(code))
        #expect(stale.report == nil)
        #expect(stale.rawBytes.count == 7)

        let empty = event([], result: code)
        #expect(empty.outcome == .transportError(code))
    }

    // MARK: DeadzoneSampler

    @Test(arguments: failureCodes)
    func deadzoneIgnoresFailedCallbacks(code: IOReturnCode) {
        var sampler = DeadzoneSampler()
        let outcome = sampler.add(event(InputReportFixture.bytes(x: 400, y: 400, rz: 400), result: code))

        #expect(outcome == .transportError(code))
        #expect(sampler.analyzer.sampleCount == 0)
        #expect(sampler.analyzer.summary() == nil)
        #expect(sampler.transportErrorCount == 1)
        #expect(sampler.inputReportCount == 0)
        #expect(sampler.undecodableCount == 0)
    }

    @Test func deadzoneSamplesOnlyValidReports() throws {
        var sampler = DeadzoneSampler()
        sampler.addSeed(try InputReport(bytes: InputReportFixture.bytes(x: 1)))
        sampler.add(event(InputReportFixture.bytes(x: -1)))
        sampler.add(event(InputReportFixture.bytes(x: 2)))
        sampler.add(event(InputReportFixture.bytes(x: 500), result: .aborted))  // stale outlier
        sampler.add(event([], result: .overrun))
        sampler.add(event([0x02, 0, 0, 0, 0, 0, 0]))  // wrong report ID

        #expect(sampler.analyzer.sampleCount == 3)
        #expect(sampler.seedCount == 1)
        #expect(sampler.inputReportCount == 2)
        #expect(sampler.transportErrorCount == 2)
        #expect(sampler.undecodableCount == 1)

        let x = try #require(sampler.analyzer.summary()).x
        #expect(x.min == -1)
        #expect(x.max == 2)  // the stale 500 never reached the statistics
    }

    // MARK: MonitorEventFilter

    @Test func monitorReportsFailedCallbacksWithoutDecoding() {
        var filter = MonitorEventFilter(printMode: .all)
        let decision = filter.consider(event(InputReportFixture.bytes(x: 9), result: .aborted))

        #expect(decision == .transportError(.aborted))
        #expect(filter.receivedCount == 1)
        #expect(filter.transportErrorCount == 1)
        #expect(filter.undecodableCount == 0)
        #expect(filter.reportCount == 0)
        #expect(filter.previous == nil)
    }

    @Test func failedCallbackDoesNotAffectChangeDetection() throws {
        var filter = MonitorEventFilter(printMode: .changes)
        let first = InputReportFixture.bytes(x: 1)

        #expect(filter.consider(event(first)) == .print(try InputReport(bytes: first)))
        // A stale buffer with different values arrives with a failure status: ignored.
        #expect(filter.consider(event(InputReportFixture.bytes(x: 50), result: .overrun)) == .transportError(.overrun))
        // The next identical valid report is still "unchanged" compared with the last valid one.
        #expect(filter.consider(event(first)) == .skip)
        #expect(filter.previous == (try InputReport(bytes: first)))
    }

    @Test func monitorCountsUndecodableReports() {
        var filter = MonitorEventFilter(printMode: .changes)
        #expect(filter.consider(event([0x01])) == .undecodable(.invalidLength(expected: 7, actual: 1)))
        #expect(filter.undecodableCount == 1)
        #expect(filter.transportErrorCount == 0)
        #expect(filter.previous == nil)
    }

    @Test func monitorPrintModes() throws {
        let base = InputReportFixture.bytes(x: 0, buttonMask: 0)
        let moved = InputReportFixture.bytes(x: 10, buttonMask: 0)
        let pressed = InputReportFixture.bytes(x: 10, buttonMask: 0x004)

        var changes = MonitorEventFilter(printMode: .changes)
        #expect(changes.consider(event(base)) == .print(try InputReport(bytes: base)))
        #expect(changes.consider(event(base)) == .skip)
        #expect(changes.consider(event(moved)) == .print(try InputReport(bytes: moved)))

        var buttonsOnly = MonitorEventFilter(printMode: .buttonsOnly)
        #expect(buttonsOnly.consider(event(base)) == .print(try InputReport(bytes: base)))
        #expect(buttonsOnly.consider(event(moved)) == .skip)
        #expect(buttonsOnly.consider(event(pressed)) == .print(try InputReport(bytes: pressed)))

        var all = MonitorEventFilter(printMode: .all)
        #expect(all.consider(event(base)) == .print(try InputReport(bytes: base)))
        #expect(all.consider(event(base)) == .print(try InputReport(bytes: base)))
        #expect(all.reportCount == 2)
    }
}
