// Offline stand-ins for every system dependency `AppModel` reaches through `RuntimeCoordinator`.
// Nothing here touches IOKit, the physical controller, CGEvent posting, TCC, SMAppService, or
// `~/Library/Application Support`: devices are in memory, time is virtual, and files live in a temp dir.

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime

// MARK: - HID transport

/// Input Report ID 1 frames for the fake controller (same bit packing as the real device).
enum CoreFrames {
    /// A frame at rest with the profile switch at `position` and the given buttons pressed.
    static func frame(_ buttons: [PhysicalButton] = [], position: ProfileSwitchPosition = .position1) -> [UInt8] {
        let mask = buttons.reduce(UInt16(0)) { $0 | $1.buttonMaskBit }
        // The switch is inverted on the wire (`raw = 4 - position`).
        let payload = UInt64(mask & 0xFFF) << 32 | UInt64(4 - position.rawValue) << 44
        return [0x01] + (0..<6).map { UInt8(truncatingIfNeeded: payload >> UInt64(8 * $0)) }
    }
}

/// A simulated hot-plug transport with at most one attached controller.
@MainActor
final class FakeHIDTransport: HIDDeviceTransport {
    static let device = HIDDeviceCandidate(
        token: HIDDeviceToken(rawValue: 0x1001),
        info: HIDDeviceInfo(
            vendorID: HardwareConstants.vendorID,
            productID: HardwareConstants.productID,
            product: "SideWinder Strategic Commander",
            locationID: 0x0014_0001
        )
    )

    private(set) var devices: [HIDDeviceCandidate]
    /// Thrown by `open` while set.
    var openError: HIDTransportError?
    /// What each new connection returns from its initial `GetReport`.
    var initialReport: [UInt8] = CoreFrames.frame()
    private(set) var connections: [FakeHIDConnection] = []
    private(set) var isMonitoring = false

    init(attached: Bool) {
        devices = attached ? [Self.device] : []
    }

    var lastConnection: FakeHIDConnection? { connections.last }

    func startMonitoring(
        onAttached: @escaping @MainActor (HIDDeviceCandidate) -> Void,
        onRemoved: @escaping @MainActor (HIDDeviceToken) -> Void
    ) throws(HIDTransportError) {
        isMonitoring = true
    }

    func stopMonitoring() {
        isMonitoring = false
    }

    func attachedDevices() -> [HIDDeviceCandidate] {
        devices
    }

    func open(_ token: HIDDeviceToken, mode: HIDOpenMode) throws(HIDTransportError) -> any HIDDeviceConnectionProtocol {
        if let openError { throw openError }
        guard let candidate = devices.first(where: { $0.token == token }) else {
            throw HIDTransportError.deviceRemoved
        }
        let connection = FakeHIDConnection(info: candidate.info, mode: mode, initialReport: initialReport)
        connections.append(connection)
        return connection
    }
}

/// A simulated open controller that records LED writes and delivers Input Reports on demand.
@MainActor
final class FakeHIDConnection: HIDDeviceConnectionProtocol {
    let info: HIDDeviceInfo
    let mode: HIDOpenMode
    private let initialReport: [UInt8]
    private(set) var setReports: [[UInt8]] = []
    private(set) var isOpen = true
    private var inputHandler: (@MainActor (InputReportEvent) -> Void)?

    init(info: HIDDeviceInfo, mode: HIDOpenMode, initialReport: [UInt8]) {
        self.info = info
        self.mode = mode
        self.initialReport = initialReport
    }

    func onRemoval(_ handler: @escaping @MainActor () -> Void) {}

    func startInputReports(_ handler: @escaping @MainActor (InputReportEvent) -> Void) throws(HIDTransportError) {
        guard isOpen else { throw HIDTransportError.connectionClosed }
        inputHandler = handler
    }

    func stopInputReports() {
        inputHandler = nil
    }

    func getReport(kind: HIDReportKind, reportID: UInt8, length: Int) -> Result<[UInt8], HIDTransportError> {
        isOpen ? .success(initialReport) : .failure(.connectionClosed)
    }

    @discardableResult
    func setReport(_ bytes: [UInt8], kind: HIDReportKind) -> IOReturnCode {
        setReports.append(bytes)
        return isOpen ? .success : .notOpen
    }

    func close() {
        isOpen = false
        inputHandler = nil
    }

    /// Delivers one Input Report callback, as IOKit would.
    func sendInput(_ bytes: [UInt8]) {
        inputHandler?(InputReportEvent(rawBytes: bytes, receivedAt: .now, result: .success))
    }
}

// MARK: - Event synthesis

/// Records synthesis requests instead of posting `CGEvent`s.
@MainActor
final class FakeEventSynthesizer: EventSynthesizing {
    var accessibilityStatus: AccessibilityStatus = .trusted
    private(set) var callCount = 0
    private(set) var releaseAllCount = 0

    func refreshAccessibilityStatus() -> AccessibilityStatus { accessibilityStatus }

    func keyDown(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome { record() }
    func keyUp(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome { record() }
    func keyTap(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome { record() }
    func mouseDown(_ button: MouseButton) -> SynthesisOutcome { record() }
    func mouseUp(_ button: MouseButton) -> SynthesisOutcome { record() }
    func mouseClick(_ button: MouseButton, clickCount: Int) -> SynthesisOutcome { record() }
    func moveMouse(deltaX: Double, deltaY: Double) -> SynthesisOutcome { record() }
    func scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit) -> SynthesisOutcome { record() }

    func releaseAll() -> SynthesisOutcome {
        releaseAllCount += 1
        return .noChange
    }

    private func record() -> SynthesisOutcome {
        callCount += 1
        return .posted(eventCount: 1)
    }
}

// MARK: - Virtual clock

/// A `MacroScheduling` driven by a virtual clock; nothing runs until `advance(by:)`.
@MainActor
final class ManualScheduler: MacroScheduling {
    final class Work: MacroScheduledWork {
        let deadline: Duration
        let sequence: Int
        var action: (@MainActor () -> Void)?

        init(deadline: Duration, sequence: Int, action: @escaping @MainActor () -> Void) {
            self.deadline = deadline
            self.sequence = sequence
            self.action = action
        }

        func cancel() {
            action = nil
        }
    }

    private(set) var now: Duration = .zero
    private var queue: [Work] = []
    private var nextSequence = 0

    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) -> any MacroScheduledWork {
        let work = Work(deadline: now + delay, sequence: nextSequence, action: action)
        nextSequence += 1
        queue.append(work)
        return work
    }

    /// Moves the virtual clock forward, running due work in deadline order (including work it schedules).
    func advance(by delay: Duration) {
        let target = now + delay
        while let next =
            queue
            .filter({ $0.action != nil && $0.deadline <= target })
            .min(by: { ($0.deadline, $0.sequence) < ($1.deadline, $1.sequence) })
        {
            queue.removeAll { $0 === next }
            now = next.deadline
            let action = next.action
            next.action = nil
            action?()
        }
        queue.removeAll { $0.action == nil }
        now = target
    }
}

// MARK: - Global key recorder

/// A `GlobalKeyRecording` that never installs a `CGEventTap`.
@MainActor
final class FakeGlobalKeyRecorder: GlobalKeyRecording {
    private(set) var isRecording = false
    var onKeyEvent: (@MainActor (CapturedKeyEvent) -> Void)?
    var onTapDisabled: (@MainActor () -> Void)?

    func start() throws(GlobalKeyRecorderError) {
        isRecording = true
    }

    func stop() {
        isRecording = false
    }
}

// MARK: - Permissions

/// Fake TCC state for `PermissionsMonitor` (never prompts, never opens System Settings).
@MainActor
final class FakePermissions {
    var inputMonitoring: InputMonitoringAccess = .granted
    var accessibilityTrusted = true
    private(set) var openedURLs: [URL] = []
    private(set) var inputMonitoringRequests = 0
    private(set) var accessibilityRequests = 0

    var hooks: PermissionsMonitor.SystemHooks {
        PermissionsMonitor.SystemHooks(
            checkInputMonitoring: { [self] in inputMonitoring },
            requestInputMonitoring: { [self] in
                inputMonitoringRequests += 1
                return inputMonitoring == .granted
            },
            checkAccessibility: { [self] in accessibilityTrusted },
            requestAccessibility: { [self] in
                accessibilityRequests += 1
                return accessibilityTrusted
            },
            openURL: { [self] url in
                openedURLs.append(url)
                return true
            },
            sleep: { _ in throw CancellationError() }
        )
    }
}

// MARK: - Launch at Login

/// A `LoginItemManaging` fake that never calls `SMAppService`.
@MainActor
final class FakeLoginItemManager: LoginItemManaging {
    var status: LoginItemStatus
    private(set) var lastError: LoginItemError?
    var onChange: (@MainActor (LoginItemStatus) -> Void)?

    /// Returned by the next `setEnabled` calls while set (the status stays unchanged).
    var setEnabledFailure: LoginItemError?
    /// The status the next `refresh()` observes.
    var statusOnRefresh: LoginItemStatus?
    var openSettingsResult = true
    private(set) var setEnabledCalls: [Bool] = []
    private(set) var refreshCount = 0
    private(set) var openSettingsCount = 0

    init(status: LoginItemStatus = .notRegistered, lastError: LoginItemError? = nil) {
        self.status = status
        self.lastError = lastError
    }

    func refresh() -> LoginItemStatus {
        refreshCount += 1
        if let statusOnRefresh {
            status = statusOnRefresh
        }
        lastError = nil
        return status
    }

    func setEnabled(_ enabled: Bool) -> Bool {
        setEnabledCalls.append(enabled)
        if let setEnabledFailure {
            lastError = setEnabledFailure
            return false
        }
        lastError = nil
        let newStatus: LoginItemStatus = enabled ? .enabled : .notRegistered
        if newStatus != status {
            status = newStatus
            onChange?(newStatus)
        }
        return true
    }

    func openLoginItemsSettings() -> Bool {
        openSettingsCount += 1
        return openSettingsResult
    }

    /// Simulates a change made outside OpenSWSC (for example in System Settings).
    func simulateExternalChange(to newStatus: LoginItemStatus, error: LoginItemError? = nil) {
        status = newStatus
        lastError = error
        onChange?(newStatus)
    }
}

// MARK: - Temporary store

/// A unique, empty directory under the system temporary directory. Remove it with `defer { dir.remove() }`.
struct TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSWSCCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// A `ProfileStore` rooted inside this directory (never `~/Library/Application Support`).
    var store: ProfileStore {
        ProfileStore(rootDirectory: url.appendingPathComponent("store", isDirectory: true))
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - AppModel harness

/// An `AppModel` whose runtime is a `RuntimeCoordinator` wired entirely to the fakes above.
@MainActor
final class AppModelHarness {
    let store: ProfileStore
    let transport: FakeHIDTransport
    let synthesizer = FakeEventSynthesizer()
    let scheduler = ManualScheduler()
    let recorder = FakeGlobalKeyRecorder()
    let permissions = FakePermissions()
    let loginItems: FakeLoginItemManager
    let center = NotificationCenter()
    let coordinator: RuntimeCoordinator
    let model: AppModel
    /// The collection `AppModel` handed to its coordinator factory.
    let initialCollection: ProfileCollection

    init(
        store: ProfileStore,
        attached: Bool = true,
        loginItems: FakeLoginItemManager = FakeLoginItemManager()
    ) {
        self.store = store
        self.loginItems = loginItems
        let transport = FakeHIDTransport(attached: attached)
        self.transport = transport
        let synthesizer = synthesizer
        let scheduler = scheduler
        let recorder = recorder
        let permissionsMonitor = PermissionsMonitor(hooks: permissions.hooks)
        let frontmostAppMonitor = FrontmostAppMonitor(
            notificationCenter: center,
            initialFrontmostApp: { ActiveApplicationInfo(bundleIdentifier: "com.apple.finder") },
            applicationExtractor: { _ in nil }
        )
        let origin = ContinuousClock.now
        var made: (RuntimeCoordinator, ProfileCollection)?
        model = AppModel(
            store: store,
            makeCoordinator: { collection in
                let coordinator = RuntimeCoordinator(
                    collection: collection,
                    transport: transport,
                    synthesizer: synthesizer,
                    frontmostAppMonitor: frontmostAppMonitor,
                    permissionsMonitor: permissionsMonitor,
                    globalKeyRecorder: recorder,
                    scheduler: scheduler,
                    now: { origin + scheduler.now },
                    permissionPollingInterval: nil
                )
                made = (coordinator, collection)
                return coordinator
            },
            loginItemManager: loginItems
        )
        guard let made else {
            preconditionFailure("AppModel.init did not build its RuntimeCoordinator")
        }
        (coordinator, initialCollection) = made
    }

    /// The connection opened by `start()`, if any.
    var connection: FakeHIDConnection? { transport.lastConnection }
}

// MARK: - Store seeding helpers

enum StoreSeed {
    /// Writes raw bytes to `url`, creating its parent directory.
    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Replaces `url` with a directory so the store's atomic `rename(2)` onto it fails.
    static func blockWrites(at url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent("keep"))
    }
}
