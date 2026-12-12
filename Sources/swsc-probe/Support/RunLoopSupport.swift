import Foundation

/// Drives the main run loop (which delivers IOKit callbacks and main-queue blocks such as
/// signal handlers) in short slices until a condition is met or a deadline passes.
@MainActor
enum RunLoopDriver {
    enum Outcome {
        case conditionMet
        case deadlineReached
    }

    @discardableResult
    static func run(for seconds: Double?, until condition: () -> Bool) -> Outcome {
        let clock = ContinuousClock()
        let deadline = seconds.map { clock.now + .seconds($0) }
        while !condition() {
            if let deadline, clock.now >= deadline {
                return .deadlineReached
            }
            _ = CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.05, false)
        }
        return .conditionMet
    }
}

/// Turns `SIGINT` (Ctrl-C) and `SIGTERM` into a flag checked from the main run loop, so the
/// device can be closed cleanly (callbacks unregistered, LEDs switched off) instead of the
/// process being killed mid-operation.
@MainActor
final class InterruptMonitor {
    private(set) var isInterrupted = false
    private var sources: [(signal: Int32, source: any DispatchSourceSignal)] = []

    func install() {
        guard sources.isEmpty else { return }
        for signalNumber in [SIGINT, SIGTERM] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.isInterrupted = true
                }
            }
            source.resume()
            sources.append((signalNumber, source))
        }
    }

    func uninstall() {
        for entry in sources {
            entry.source.cancel()
            signal(entry.signal, SIG_DFL)
        }
        sources.removeAll()
    }
}

/// Watches standard input for Enter presses without blocking the main run loop.
@MainActor
final class StdinLineReader {
    private(set) var reachedEndOfInput = false
    private var pendingLines = 0
    private var source: (any DispatchSourceRead)?

    func start() {
        guard source == nil else { return }
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.readAvailableInput()
            }
        }
        source.resume()
        self.source = source
    }

    /// Consumes one pending line, returning `true` if there was one.
    func consumeLine() -> Bool {
        guard pendingLines > 0 else { return false }
        pendingLines -= 1
        return true
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private func readAvailableInput() {
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = buffer.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, $0.count) }
        if count < 0, errno == EINTR || errno == EAGAIN {
            // Interrupted by a signal (e.g. SIGWINCH on terminal resize) or no data yet:
            // not end of input; the read source fires again when data is available.
            return
        }
        guard count > 0 else {
            reachedEndOfInput = true
            stop()
            return
        }
        pendingLines += buffer.prefix(count).filter { $0 == UInt8(ascii: "\n") }.count
    }
}
