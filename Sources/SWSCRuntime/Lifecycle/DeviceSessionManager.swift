import Foundation
import SWSCKit

/// Connection lifecycle state of the controller.
public enum DeviceSessionState: Equatable, Sendable {
    /// `start()` was not called yet, or `stop()` was called.
    case stopped
    /// Monitoring hot-plug events; no controller is open.
    case waitingForDevice
    /// A controller is open and streaming Input Reports.
    case connected(HIDDeviceInfo)
    /// The last attempt failed; see `DeviceSessionManager.retryConnect()`.
    case error(DeviceSessionError)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Why a session (or connection attempt) failed, with the exact `IOReturn` and OpenSWSC guidance.
public enum DeviceSessionError: Error, Equatable, Sendable {
    /// Hot-plug monitoring could not start (`IOHIDManagerOpen` failed).
    case monitoringFailed(code: IOReturnCode?)
    /// `IOHIDDeviceOpen` failed for the controller.
    case openFailed(mode: HIDOpenMode, code: IOReturnCode)
    /// The controller opened, but its Input Report stream could not start.
    case inputReportsFailed(code: IOReturnCode?)

    /// The underlying `IOReturn`, when there is one.
    public var code: IOReturnCode? {
        switch self {
        case let .monitoringFailed(code), let .inputReportsFailed(code):
            return code
        case let .openFailed(_, code):
            return code
        }
    }

    /// A one-line summary including the exact `IOReturn` name and hex value.
    public var message: String {
        let suffix = code.map { ": \($0)" } ?? ""
        switch self {
        case .monitoringFailed:
            return "OpenSWSC could not start watching for the Strategic Commander\(suffix)."
        case let .openFailed(mode, _):
            return "OpenSWSC could not open the Strategic Commander in \(mode.rawValue) mode "
                + "(\(mode.ioKitOptionName))\(suffix)."
        case .inputReportsFailed:
            return "OpenSWSC opened the Strategic Commander but could not read its input\(suffix)."
        }
    }

    /// What the user can do about it.
    public var guidance: String {
        guard let code else {
            return "Unplug the controller, plug it back in, then choose Retry in OpenSWSC."
        }
        return Self.guidance(for: code)
    }

    /// OpenSWSC-specific guidance for an `IOReturn`. Always names the exact code.
    public static func guidance(for code: IOReturnCode) -> String {
        switch code {
        case .notPermitted, .notPrivileged:
            return "macOS denied OpenSWSC access to the controller (\(code)). Enable OpenSWSC in "
                + "System Settings > Privacy & Security > Input Monitoring, then quit and reopen OpenSWSC."
        case .exclusiveAccess:
            return "Another app has exclusive access to the controller (\(code)). Quit games, HID utilities, or "
                + "swsc-probe runs that may have seized it, then choose Retry in OpenSWSC. If OpenSWSC itself uses "
                + "exclusive (seize) mode, switch it to shared mode."
        case .pipeStalled:
            return "The controller firmware rejected a request with a USB STALL (\(code)). Unplug the controller, "
                + "plug it back in, then choose Retry in OpenSWSC."
        case .noDevice, .notAttached:
            return "The controller disconnected (\(code)). Check the USB cable; OpenSWSC reconnects automatically "
                + "when it is plugged back in."
        default:
            return "OpenSWSC could not access the controller (\(code)). Unplug it, plug it back in, then choose "
                + "Retry in OpenSWSC."
        }
    }
}

extension DeviceSessionError: CustomStringConvertible {
    public var description: String {
        message + "\n" + guidance
    }
}

/// A non-fatal problem; the session keeps running.
public enum DeviceSessionWarning: Equatable, Sendable {
    /// The initial `GetReport(Input, ID 1)` failed; the state arrives with the next Input Report.
    case initialStateUnavailable(HIDTransportError)
    /// The initial `GetReport(Input, ID 1)` returned bytes that are not a valid Input Report.
    case initialStateUndecodable(ReportError)
    /// A Feature Report write failed; it is retried on the next change, reconnect, or wake.
    case reportWriteFailed(reportID: UInt8, code: IOReturnCode)
    /// An LED state with a slot value the firmware rejects (`3`); it was never sent.
    case ledStateRejected(LEDStateReport)
    /// A blink timing outside `HardwareConstants.blinkTimingRange` (`0`); it was never sent.
    case blinkTimingRejected(BlinkTimingReport)
    /// An Input Report callback that failed or carried undecodable bytes; it was not forwarded.
    case inputReportDropped(InputReportEvent.Outcome)
}

/// Why an open connection ended.
public enum DeviceDisconnectReason: Equatable, Sendable {
    /// The controller was unplugged.
    case deviceRemoved
    /// `DeviceSessionManager.stop(turnOffLEDs:)` was called.
    case stopped
    /// The controller is reopened in another `HIDOpenMode`.
    case reopening
}

/// The result of an LED or blink timing request.
public enum ReportWriteOutcome: Equatable, Sendable {
    /// Sent to the controller with `kIOReturnSuccess`.
    case written
    /// Identical to the last report written on this connection; nothing was sent.
    case skippedDuplicate
    /// Stored as desired state and applied on the next connect or wake.
    case deferred
    /// Not a value the firmware accepts; nothing was sent or stored.
    case rejected
    /// `IOHIDDeviceSetReport` failed with this code.
    case failed(IOReturnCode)
}

/// Owns the controller connection: hot-plug, auto-open, initial state sync, LED/blink writes
/// with deduplication, clean detach, sleep/wake, and recovery.
///
/// On every connect it registers the removal handler, starts Input Reports, reads the current
/// controller state with `GetReport(Input, ID 1)` (`onInitialReport`, for
/// `MappingEngine.synchronize(with:at:)`), then writes the blink timing (Feature ID `2`) and
/// the desired LED state (Feature ID `1`). LED states with the firmware-rejected value `3` and
/// blink timings with `0` are never sent.
///
/// All callbacks run on the main actor. Always call `stop(turnOffLEDs:)` before releasing.
@MainActor
public final class DeviceSessionManager {
    public private(set) var state: DeviceSessionState = .stopped
    /// The mode used for the next open (and the current one, when connected).
    public private(set) var openMode: HIDOpenMode
    /// The LED state applied on every connect and wake.
    public private(set) var desiredLEDState: LEDStateReport
    /// The blink timing applied on every connect and wake.
    public private(set) var blinkTiming: BlinkTimingReport
    /// `true` between `prepareForSleep(turnOffLEDs:)` and `handleWake()`; LED writes are deferred.
    public private(set) var isSuspended = false
    /// Last LED state written successfully on the current connection (deduplication cache).
    public private(set) var lastWrittenLEDState: LEDStateReport?
    /// Last blink timing written successfully on the current connection (deduplication cache).
    public private(set) var lastWrittenBlinkTiming: BlinkTimingReport?
    /// Input Report callbacks that were not forwarded (failed or undecodable).
    public private(set) var droppedInputEventCount = 0
    /// The most recent warning.
    public private(set) var lastWarning: DeviceSessionWarning?

    /// Called whenever `state` changes.
    public var onStateChange: (@MainActor (DeviceSessionState) -> Void)?
    /// The controller state read right after connecting and after wake.
    public var onInitialReport: (@MainActor (InputReport, ContinuousClock.Instant) -> Void)?
    /// Every successfully decoded Input Report while connected.
    public var onInputReport: (@MainActor (InputReport, ContinuousClock.Instant) -> Void)?
    /// Called exactly once per connection when it ends, before the next state is published.
    public var onDisconnected: (@MainActor (HIDDeviceInfo, DeviceDisconnectReason) -> Void)?
    /// Non-fatal problems.
    public var onWarning: (@MainActor (DeviceSessionWarning) -> Void)?

    private struct ActiveConnection {
        let id: Int
        let candidate: HIDDeviceCandidate
        let connection: any HIDDeviceConnectionProtocol
    }

    private enum ConnectAttempt {
        case connected
        case failed
        case deviceGone
        /// A re-entrant callback (an unplug, or `stop()` / `setOpenMode(_:)` from a handler)
        /// already ended this connection before it was published as connected.
        case superseded
    }

    private let transport: any HIDDeviceTransport
    private let now: @MainActor () -> ContinuousClock.Instant
    private var isMonitoring = false
    private var active: ActiveConnection?
    private var nextConnectionID = 0

    /// A blink timing with `0` falls back to `LEDSettings.default.blinkTimingReport`, and an LED
    /// state with the firmware-rejected value `3` falls back to `LEDStateReport.allOff`.
    public init(
        transport: any HIDDeviceTransport,
        openMode: HIDOpenMode = .shared,
        blinkTiming: BlinkTimingReport = LEDSettings.default.blinkTimingReport,
        ledState: LEDStateReport = .allOff,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.transport = transport
        self.openMode = openMode
        // Values the firmware rejects are never stored: fall back to safe defaults.
        self.blinkTiming = Self.isValid(blinkTiming) ? blinkTiming : LEDSettings.default.blinkTimingReport
        desiredLEDState = ledState.containsFirmwareRejectedValue ? .allOff : ledState
        self.now = now
    }

    /// The attached controller that is open, if any.
    public var connectedDevice: HIDDeviceCandidate? {
        active?.candidate
    }

    // MARK: - Lifecycle

    /// Starts hot-plug monitoring and opens the first matching controller. No-op unless stopped.
    public func start() {
        guard state == .stopped else { return }
        isSuspended = false
        startMonitoringAndConnect()
    }

    /// Retries after a failure (for example once Input Monitoring was granted or another app
    /// released the controller). No-op while connected or stopped.
    public func retryConnect() {
        switch state {
        case .stopped, .connected:
            return
        case .waitingForDevice, .error:
            startMonitoringAndConnect()
        }
    }

    /// Writes `LEDStateReport.allOff` when connected and `turnOffLEDs` is set, closes the
    /// controller, stops monitoring, and goes to `.stopped`. Safe to call more than once.
    public func stop(turnOffLEDs: Bool) {
        if turnOffLEDs, active != nil {
            _ = writeLEDState(.allOff)
        }
        tearDownConnection(reason: .stopped)
        if isMonitoring {
            isMonitoring = false
            transport.stopMonitoring()
        }
        isSuspended = false
        setState(.stopped)
    }

    /// Uses `mode` for future opens and reopens the current controller when it is open in
    /// another mode. After an open failure, retries with the new mode.
    public func setOpenMode(_ mode: HIDOpenMode) {
        guard mode != openMode else { return }
        openMode = mode
        if let current = active {
            guard current.connection.mode != mode else { return }
            tearDownConnection(reason: .reopening)
            guard isMonitoring, active == nil else { return }
            setState(.waitingForDevice)
            connectToAvailableDevice(preferring: current.candidate)
        } else if case .error = state {
            retryConnect()
        }
    }

    // MARK: - Sleep and wake

    /// Call on `NSWorkspace.willSleepNotification`: turns the LEDs off when connected and
    /// `turnOffLEDs` is set, defers LED writes, and clears the write caches.
    public func prepareForSleep(turnOffLEDs: Bool) {
        isSuspended = true
        if turnOffLEDs, active != nil {
            _ = writeLEDState(.allOff)
        }
        resetWriteCaches()
    }

    /// Call on `NSWorkspace.didWakeNotification`: re-reads the controller state and re-applies
    /// blink timing and LEDs when still connected, or reconnects when waiting.
    public func handleWake() {
        isSuspended = false
        if let current = active {
            resetWriteCaches()
            synchronizeDevice(connectionID: current.id)
        } else if state == .waitingForDevice {
            connectToAvailableDevice()
        }
    }

    // MARK: - LED output

    /// Sets the desired LED state and writes it when connected (skipping identical writes).
    /// States with the firmware-rejected value `3` are refused and never sent.
    @discardableResult
    public func setLEDState(_ report: LEDStateReport) -> ReportWriteOutcome {
        guard !report.containsFirmwareRejectedValue else {
            warn(.ledStateRejected(report))
            return .rejected
        }
        desiredLEDState = report
        guard active != nil, !isSuspended else { return .deferred }
        return writeLEDState(report)
    }

    /// Sets the blink timing and writes it when connected (skipping identical writes).
    /// Timings outside `HardwareConstants.blinkTimingRange` (`0`) are refused and never sent.
    @discardableResult
    public func setBlinkTiming(_ report: BlinkTimingReport) -> ReportWriteOutcome {
        guard Self.isValid(report) else {
            warn(.blinkTimingRejected(report))
            return .rejected
        }
        blinkTiming = report
        guard active != nil, !isSuspended else { return .deferred }
        return writeBlinkTiming(report)
    }

    // MARK: - Connecting

    private func startMonitoringAndConnect() {
        if !isMonitoring {
            do {
                try transport.startMonitoring(
                    onAttached: { [weak self] candidate in self?.handleAttached(candidate) },
                    onRemoved: { [weak self] token in self?.handleRemoved(token) }
                )
                isMonitoring = true
            } catch {
                setState(.error(.monitoringFailed(code: error.code)))
                return
            }
        }
        setState(.waitingForDevice)
        connectToAvailableDevice()
    }

    private var canConnect: Bool {
        guard isMonitoring, active == nil else { return false }
        switch state {
        case .waitingForDevice, .error:
            return true
        case .stopped, .connected:
            return false
        }
    }

    /// Opens the first attached controller (`preferred` first), skipping any that vanished
    /// before they could be opened. Stops at the first success or real failure.
    private func connectToAvailableDevice(
        preferring preferred: HIDDeviceCandidate? = nil,
        excluding excluded: HIDDeviceToken? = nil
    ) {
        var candidates = transport.attachedDevices().filter { $0.token != excluded && $0.token != preferred?.token }
        if let preferred, preferred.token != excluded {
            candidates.insert(preferred, at: 0)
        }
        for candidate in candidates {
            guard canConnect else { return }
            switch connect(to: candidate) {
            case .connected, .failed:
                return
            case .deviceGone, .superseded:
                // Try the next candidate unless a callback stopped or reconnected the session
                // (checked by `canConnect`).
                continue
            }
        }
    }

    private func connect(to candidate: HIDDeviceCandidate) -> ConnectAttempt {
        let connection: any HIDDeviceConnectionProtocol
        do {
            connection = try transport.open(candidate.token, mode: openMode)
        } catch {
            switch error {
            case .deviceRemoved, .deviceNotFound:
                return .deviceGone
            case let .openFailed(_, code) where code == .noDevice || code == .notAttached:
                return .deviceGone
            case let .openFailed(mode, code):
                setState(.error(.openFailed(mode: mode, code: code)))
            case .reportTransferFailed, .connectionClosed:
                setState(.error(.openFailed(mode: openMode, code: error.code ?? .error)))
            }
            return .failed
        }

        nextConnectionID += 1
        let id = nextConnectionID
        active = ActiveConnection(id: id, candidate: candidate, connection: connection)
        resetWriteCaches()
        connection.onRemoval { [weak self] in
            self?.handleConnectionRemoved(connectionID: id)
        }
        do {
            try connection.startInputReports { [weak self] event in
                self?.handleInput(event, connectionID: id)
            }
        } catch {
            // A re-entrant removal or stop already closed it and published the next state.
            guard isCurrent(id) else { return .superseded }
            active = nil
            connection.close()
            setState(.error(.inputReportsFailed(code: error.code)))
            return .failed
        }

        // Callbacks delivered while starting Input Reports may have ended this connection.
        guard isCurrent(id) else { return .superseded }
        setState(.connected(connection.info))
        // `onStateChange` may have stopped or reopened the session.
        guard isCurrent(id) else { return .superseded }
        synchronizeDevice(connectionID: id)
        return .connected
    }

    /// Reads the current controller state, then writes the blink timing and the desired LEDs.
    private func synchronizeDevice(connectionID id: Int) {
        guard let current = active, current.id == id else { return }
        let result = current.connection.getReport(
            kind: .input,
            reportID: HardwareConstants.inputReportID,
            length: HardwareConstants.inputReportLength
        )
        switch result {
        case let .success(bytes):
            do {
                let report = try InputReport(bytes: bytes)
                onInitialReport?(report, now())
            } catch {
                warn(.initialStateUndecodable(error))
            }
        case let .failure(error):
            warn(.initialStateUnavailable(error))
        }

        guard isCurrent(id), !isSuspended else { return }
        _ = writeBlinkTiming(blinkTiming)
        guard isCurrent(id), !isSuspended else { return }
        _ = writeLEDState(desiredLEDState)
    }

    // MARK: - Events

    private func handleAttached(_ candidate: HIDDeviceCandidate) {
        guard canConnect else { return }
        if case .error = state {
            setState(.waitingForDevice)
        }
        connectToAvailableDevice(preferring: candidate)
    }

    private func handleRemoved(_ token: HIDDeviceToken) {
        guard let current = active, current.candidate.token == token else { return }
        handleActiveDeviceRemoved()
    }

    private func handleConnectionRemoved(connectionID id: Int) {
        guard isCurrent(id) else { return }
        handleActiveDeviceRemoved()
    }

    private func handleActiveDeviceRemoved() {
        guard let current = active else { return }
        tearDownConnection(reason: .deviceRemoved)
        // `onDisconnected` may have stopped or restarted the session.
        guard isMonitoring, active == nil, state.isConnected else { return }
        setState(.waitingForDevice)
        // The removed device may still be listed until the monitor sees the removal too.
        connectToAvailableDevice(excluding: current.candidate.token)
    }

    private func handleInput(_ event: InputReportEvent, connectionID id: Int) {
        guard isCurrent(id) else { return }
        if let report = event.report {
            onInputReport?(report, event.receivedAt)
        } else {
            droppedInputEventCount += 1
            warn(.inputReportDropped(event.outcome))
        }
    }

    // MARK: - Helpers

    private func isCurrent(_ id: Int) -> Bool {
        active?.id == id
    }

    private func tearDownConnection(reason: DeviceDisconnectReason) {
        guard let current = active else { return }
        // Cleared first, so a re-entrant removal or stop finds nothing to tear down and
        // `onDisconnected` fires exactly once per connection.
        active = nil
        resetWriteCaches()
        current.connection.stopInputReports()
        current.connection.close()
        onDisconnected?(current.candidate.info, reason)
    }

    private func resetWriteCaches() {
        lastWrittenLEDState = nil
        lastWrittenBlinkTiming = nil
    }

    private func writeLEDState(_ report: LEDStateReport) -> ReportWriteOutcome {
        guard !report.containsFirmwareRejectedValue else {
            warn(.ledStateRejected(report))
            return .rejected
        }
        guard let current = active else { return .deferred }
        guard lastWrittenLEDState != report else { return .skippedDuplicate }
        let code = current.connection.setReport(report.bytes, kind: .feature)
        guard code.isSuccess else {
            lastWrittenLEDState = nil
            warn(.reportWriteFailed(reportID: HardwareConstants.ledStateReportID, code: code))
            return .failed(code)
        }
        lastWrittenLEDState = report
        return .written
    }

    private func writeBlinkTiming(_ report: BlinkTimingReport) -> ReportWriteOutcome {
        guard Self.isValid(report) else {
            warn(.blinkTimingRejected(report))
            return .rejected
        }
        guard let current = active else { return .deferred }
        guard lastWrittenBlinkTiming != report else { return .skippedDuplicate }
        let code = current.connection.setReport(report.bytes, kind: .feature)
        guard code.isSuccess else {
            lastWrittenBlinkTiming = nil
            warn(.reportWriteFailed(reportID: HardwareConstants.blinkTimingReportID, code: code))
            return .failed(code)
        }
        lastWrittenBlinkTiming = report
        return .written
    }

    private static func isValid(_ report: BlinkTimingReport) -> Bool {
        HardwareConstants.blinkTimingRange.contains(report.onTime)
            && HardwareConstants.blinkTimingRange.contains(report.offTime)
    }

    private func setState(_ newState: DeviceSessionState) {
        guard newState != state else { return }
        state = newState
        onStateChange?(newState)
    }

    private func warn(_ warning: DeviceSessionWarning) {
        lastWarning = warning
        onWarning?(warning)
    }
}
