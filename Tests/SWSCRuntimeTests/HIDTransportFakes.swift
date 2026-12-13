import SWSCKit
import SWSCRuntime

// Reusable in-memory HID transport for runtime tests. Nothing here touches IOKit or the
// physical controller: attach, removal, input, and report transfers are all simulated.

/// Byte vectors used by the fake transport.
enum HIDFakeFrames {
    /// Input Report ID 1 at rest, profile switch raw `3` (captured from the real device).
    static let restInput: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30]
    /// Input Report ID 1 with HID Button 1 pressed, profile switch raw `3`.
    static let button1Input: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x01, 0x30]
}

/// A simulated hot-plug transport.
@MainActor
final class FakeHIDTransport: HIDDeviceTransport {
    struct OpenCall: Equatable {
        let token: HIDDeviceToken
        let mode: HIDOpenMode
    }

    /// Currently attached devices, in the order `attachedDevices()` reports them.
    private(set) var devices: [HIDDeviceCandidate] = []
    /// Thrown by the next `startMonitoring` calls while set.
    var startMonitoringError: HIDTransportError?
    /// Thrown by `open` while set (for every token).
    var openError: HIDTransportError?
    /// Configures each new connection before it is returned from `open`.
    var configureConnection: (@MainActor (FakeHIDConnection) -> Void)?

    private(set) var isMonitoring = false
    private(set) var startMonitoringCount = 0
    private(set) var stopMonitoringCount = 0
    private(set) var openCalls: [OpenCall] = []
    /// Every connection returned by `open`, oldest first.
    private(set) var connections: [FakeHIDConnection] = []

    private var attachHandler: (@MainActor (HIDDeviceCandidate) -> Void)?
    private var removalHandler: (@MainActor (HIDDeviceToken) -> Void)?

    init(devices: [HIDDeviceCandidate] = []) {
        self.devices = devices
    }

    /// The most recently opened connection.
    var lastConnection: FakeHIDConnection? {
        connections.last
    }

    /// A candidate with a distinct token and location ID.
    nonisolated static func candidate(_ index: UInt, product: String = "SideWinder Strategic Commander")
        -> HIDDeviceCandidate
    {
        HIDDeviceCandidate(
            token: HIDDeviceToken(rawValue: 0x1000 + index),
            info: HIDDeviceInfo(
                vendorID: HardwareConstants.vendorID,
                productID: HardwareConstants.productID,
                product: product,
                locationID: 0x0014_0000 + Int(index)
            )
        )
    }

    func startMonitoring(
        onAttached: @escaping @MainActor (HIDDeviceCandidate) -> Void,
        onRemoved: @escaping @MainActor (HIDDeviceToken) -> Void
    ) throws(HIDTransportError) {
        startMonitoringCount += 1
        if let startMonitoringError { throw startMonitoringError }
        attachHandler = onAttached
        removalHandler = onRemoved
        isMonitoring = true
    }

    func stopMonitoring() {
        stopMonitoringCount += 1
        isMonitoring = false
        attachHandler = nil
        removalHandler = nil
    }

    func attachedDevices() -> [HIDDeviceCandidate] {
        devices
    }

    func open(_ token: HIDDeviceToken, mode: HIDOpenMode) throws(HIDTransportError) -> any HIDDeviceConnectionProtocol {
        openCalls.append(OpenCall(token: token, mode: mode))
        if let openError { throw openError }
        guard let candidate = devices.first(where: { $0.token == token }) else {
            throw HIDTransportError.deviceRemoved
        }
        let connection = FakeHIDConnection(token: token, info: candidate.info, mode: mode)
        configureConnection?(connection)
        connections.append(connection)
        return connection
    }

    /// Plugs in `candidate` and reports it to the monitor handler (when monitoring).
    func attach(_ candidate: HIDDeviceCandidate) {
        devices.append(candidate)
        if isMonitoring {
            attachHandler?(candidate)
        }
    }

    /// Unplugs `token`. Like IOKit, the open connection sees the removal first, then the monitor.
    /// Pass `notifyConnection: false` or `notifyMonitor: false` to simulate a single source.
    func remove(_ token: HIDDeviceToken, notifyConnection: Bool = true, notifyMonitor: Bool = true) {
        devices.removeAll { $0.token == token }
        if notifyConnection {
            for connection in connections where connection.token == token {
                connection.simulateRemoval()
            }
        }
        if notifyMonitor, isMonitoring {
            removalHandler?(token)
        }
    }
}

/// A simulated open device that records every call.
@MainActor
final class FakeHIDConnection: HIDDeviceConnectionProtocol {
    enum Call: Equatable {
        case onRemoval
        case startInputReports
        case stopInputReports
        case getReport(kind: HIDReportKind, reportID: UInt8, length: Int)
        case setReport([UInt8], kind: HIDReportKind)
        case close
    }

    let token: HIDDeviceToken
    let info: HIDDeviceInfo
    let mode: HIDOpenMode

    /// What `getReport` returns.
    var getReportResult: Result<[UInt8], HIDTransportError> = .success(HIDFakeFrames.restInput)
    /// What `setReport` returns, by Report ID (`bytes[0]`); missing IDs succeed.
    var setReportCodes: [UInt8: IOReturnCode] = [:]
    /// Thrown by `startInputReports` while set.
    var startInputReportsError: HIDTransportError?
    /// Runs inside a successful `startInputReports`, after the handler is registered, to
    /// simulate callbacks that IOKit delivers before `startInputReports` returns.
    var duringStartInputReports: (@MainActor (FakeHIDConnection) -> Void)?

    private(set) var calls: [Call] = []
    private(set) var isOpen = true
    private(set) var isRemoved = false
    private(set) var isReceivingInput = false
    private var inputHandler: (@MainActor (InputReportEvent) -> Void)?
    private var removalHandler: (@MainActor () -> Void)?

    init(token: HIDDeviceToken, info: HIDDeviceInfo, mode: HIDOpenMode) {
        self.token = token
        self.info = info
        self.mode = mode
    }

    /// Every `setReport` call (successful or not), in order.
    var setReports: [[UInt8]] {
        calls.compactMap { call in
            if case let .setReport(bytes, _) = call { return bytes }
            return nil
        }
    }

    /// `setReport` calls carrying Feature Report ID 1 (LED state).
    var ledWrites: [[UInt8]] {
        setReports.filter { $0.first == HardwareConstants.ledStateReportID }
    }

    /// `setReport` calls carrying Feature Report ID 2 (blink timing).
    var blinkWrites: [[UInt8]] {
        setReports.filter { $0.first == HardwareConstants.blinkTimingReportID }
    }

    var getReportCount: Int {
        calls.filter { if case .getReport = $0 { return true } else { return false } }.count
    }

    var closeCount: Int {
        calls.filter { $0 == .close }.count
    }

    func onRemoval(_ handler: @escaping @MainActor () -> Void) {
        calls.append(.onRemoval)
        removalHandler = handler
    }

    func startInputReports(_ handler: @escaping @MainActor (InputReportEvent) -> Void) throws(HIDTransportError) {
        calls.append(.startInputReports)
        guard isOpen else { throw HIDTransportError.connectionClosed }
        if let startInputReportsError { throw startInputReportsError }
        inputHandler = handler
        isReceivingInput = true
        duringStartInputReports?(self)
    }

    func stopInputReports() {
        calls.append(.stopInputReports)
        inputHandler = nil
        isReceivingInput = false
    }

    func getReport(kind: HIDReportKind, reportID: UInt8, length: Int) -> Result<[UInt8], HIDTransportError> {
        calls.append(.getReport(kind: kind, reportID: reportID, length: length))
        guard isOpen else { return .failure(.connectionClosed) }
        return getReportResult
    }

    @discardableResult
    func setReport(_ bytes: [UInt8], kind: HIDReportKind) -> IOReturnCode {
        calls.append(.setReport(bytes, kind: kind))
        guard isOpen else { return .notOpen }
        guard let reportID = bytes.first else { return .badArgument }
        return setReportCodes[reportID] ?? .success
    }

    func close() {
        calls.append(.close)
        isOpen = false
        isReceivingInput = false
        inputHandler = nil
        removalHandler = nil
    }

    /// Delivers one Input Report callback, as IOKit would.
    func sendInput(_ bytes: [UInt8], result: IOReturnCode = .success, at instant: ContinuousClock.Instant = .now) {
        guard isOpen, isReceivingInput, let inputHandler else { return }
        inputHandler(InputReportEvent(rawBytes: bytes, receivedAt: instant, result: result))
    }

    /// Delivers the device removal callback, as IOKit would (once, while open).
    func simulateRemoval() {
        guard isOpen, !isRemoved else { return }
        isRemoved = true
        removalHandler?()
    }
}
