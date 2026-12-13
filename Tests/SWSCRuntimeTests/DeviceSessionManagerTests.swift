import SWSCKit
import SWSCRuntime
import Testing

// Offline tests: every device, report, and hot-plug event comes from `FakeHIDTransport`.

/// Records every callback of a `DeviceSessionManager`.
@MainActor
private final class SessionRecorder {
    struct Disconnection: Equatable {
        let info: HIDDeviceInfo
        let reason: DeviceDisconnectReason
    }

    var states: [DeviceSessionState] = []
    var initialReports: [InputReport] = []
    var inputReports: [InputReport] = []
    var disconnections: [Disconnection] = []
    var warnings: [DeviceSessionWarning] = []

    func attach(to manager: DeviceSessionManager) {
        manager.onStateChange = { state in self.states.append(state) }
        manager.onInitialReport = { report, _ in self.initialReports.append(report) }
        manager.onInputReport = { report, _ in self.inputReports.append(report) }
        manager.onDisconnected = { info, reason in
            self.disconnections.append(Disconnection(info: info, reason: reason))
        }
        manager.onWarning = { warning in self.warnings.append(warning) }
    }
}

@MainActor
private struct SessionFixture {
    let transport: FakeHIDTransport
    let manager: DeviceSessionManager
    let recorder = SessionRecorder()

    // Static fixtures cannot throw; these literals are valid by construction.
    // swiftlint:disable force_try
    nonisolated static let blink = try! BlinkTimingReport(onTime: 20, offTime: 30)
    nonisolated static let ledOn = try! LEDStateReport(slotValues: [1, 0, 2, 0, 0, 0, 1])
    nonisolated static let ledOther = try! LEDStateReport(slotValues: [0, 1, 0, 0, 0, 0, 0])
    // swiftlint:enable force_try

    init(
        devices: [HIDDeviceCandidate] = [],
        openMode: HIDOpenMode = .shared,
        blinkTiming: BlinkTimingReport = Self.blink,
        ledState: LEDStateReport = Self.ledOn
    ) {
        transport = FakeHIDTransport(devices: devices)
        manager = DeviceSessionManager(
            transport: transport,
            openMode: openMode,
            blinkTiming: blinkTiming,
            ledState: ledState
        )
        recorder.attach(to: manager)
    }
}

private let deviceA = FakeHIDTransport.candidate(1)
private let deviceB = FakeHIDTransport.candidate(2)
// Global fixtures cannot throw; these captured frames are valid by construction.
// swiftlint:disable force_try
private let restReport = try! InputReport(bytes: HIDFakeFrames.restInput)
private let button1Report = try! InputReport(bytes: HIDFakeFrames.button1Input)
// swiftlint:enable force_try

private let expectedConnectCalls: [FakeHIDConnection.Call] = [
    .onRemoval,
    .startInputReports,
    .getReport(kind: .input, reportID: 1, length: 7),
    .setReport(SessionFixture.blink.bytes, kind: .feature),
    .setReport(SessionFixture.ledOn.bytes, kind: .feature),
]

@Suite("DeviceSessionManager connect and sync")
@MainActor
struct DeviceSessionConnectTests {
    @Test("start without a device waits and starts monitoring once")
    func startWaits() {
        let fixture = SessionFixture()
        fixture.manager.start()
        fixture.manager.start()

        #expect(fixture.manager.state == .waitingForDevice)
        #expect(fixture.recorder.states == [.waitingForDevice])
        #expect(fixture.transport.startMonitoringCount == 1)
        #expect(fixture.transport.isMonitoring)
        #expect(fixture.transport.openCalls.isEmpty)
    }

    @Test("attach opens shared, reads the initial state, then writes blink timing and LEDs")
    func attachOpensAndSynchronizes() throws {
        let fixture = SessionFixture()
        fixture.manager.start()
        fixture.transport.attach(deviceA)

        #expect(fixture.transport.openCalls == [.init(token: deviceA.token, mode: .shared)])
        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.recorder.states == [.waitingForDevice, .connected(deviceA.info)])
        #expect(fixture.manager.connectedDevice == deviceA)
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.calls == expectedConnectCalls)
        #expect(connection.blinkWrites == [[0x02, 20, 30]])
        #expect(connection.ledWrites == [SessionFixture.ledOn.bytes])
        #expect(fixture.recorder.initialReports == [restReport])
        #expect(fixture.manager.lastWrittenBlinkTiming == SessionFixture.blink)
        #expect(fixture.manager.lastWrittenLEDState == SessionFixture.ledOn)
        #expect(fixture.recorder.warnings.isEmpty)
    }

    @Test("a device already attached at start is opened immediately")
    func alreadyAttachedDevice() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.recorder.states == [.waitingForDevice, .connected(deviceA.info)])
        #expect(fixture.transport.lastConnection?.calls == expectedConnectCalls)
    }

    @Test("seize mode is used when configured")
    func seizeMode() {
        let fixture = SessionFixture(devices: [deviceA], openMode: .seize)
        fixture.manager.start()
        #expect(fixture.transport.openCalls == [.init(token: deviceA.token, mode: .seize)])
        #expect(fixture.transport.lastConnection?.mode == .seize)
    }

    @Test("a second attached device is ignored while connected")
    func secondDeviceIgnored() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        fixture.transport.attach(deviceB)

        #expect(fixture.transport.openCalls.count == 1)
        #expect(fixture.manager.connectedDevice == deviceA)
    }

    @Test("LED and blink writes are deduplicated per connection")
    func deduplication() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        #expect(fixture.manager.setLEDState(SessionFixture.ledOn) == .skippedDuplicate)
        #expect(fixture.manager.setBlinkTiming(SessionFixture.blink) == .skippedDuplicate)
        #expect(fixture.manager.setLEDState(SessionFixture.ledOther) == .written)
        #expect(fixture.manager.setLEDState(SessionFixture.ledOther) == .skippedDuplicate)
        let faster = try BlinkTimingReport(onTime: 5, offTime: 5)
        #expect(fixture.manager.setBlinkTiming(faster) == .written)
        #expect(fixture.manager.setBlinkTiming(faster) == .skippedDuplicate)

        #expect(connection.ledWrites == [SessionFixture.ledOn.bytes, SessionFixture.ledOther.bytes])
        #expect(connection.blinkWrites == [SessionFixture.blink.bytes, faster.bytes])
        #expect(fixture.manager.desiredLEDState == SessionFixture.ledOther)
        #expect(fixture.manager.blinkTiming == faster)
    }

    @Test("LED changes while waiting are deferred and applied on connect")
    func deferredUntilConnected() throws {
        let fixture = SessionFixture()
        fixture.manager.start()
        #expect(fixture.manager.setLEDState(SessionFixture.ledOther) == .deferred)
        let faster = try BlinkTimingReport(onTime: 7, offTime: 9)
        #expect(fixture.manager.setBlinkTiming(faster) == .deferred)

        fixture.transport.attach(deviceA)
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.blinkWrites == [faster.bytes])
        #expect(connection.ledWrites == [SessionFixture.ledOther.bytes])
    }

    @Test("a failed initial GetReport is a warning; streaming and LED sync continue")
    func initialGetReportFailure() throws {
        let fixture = SessionFixture()
        let failure = HIDTransportError.reportTransferFailed(
            operation: "GetReport", kind: .input, reportID: 1, code: .timeout
        )
        fixture.transport.configureConnection = { $0.getReportResult = .failure(failure) }
        fixture.manager.start()
        fixture.transport.attach(deviceA)
        let connection = try #require(fixture.transport.lastConnection)

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.recorder.initialReports.isEmpty)
        #expect(fixture.recorder.warnings == [.initialStateUnavailable(failure)])
        #expect(connection.blinkWrites.count == 1)
        #expect(connection.ledWrites.count == 1)

        connection.sendInput(HIDFakeFrames.button1Input)
        #expect(fixture.recorder.inputReports == [button1Report])
    }

    @Test("undecodable initial GetReport bytes are a warning")
    func initialGetReportUndecodable() {
        let fixture = SessionFixture()
        fixture.transport.configureConnection = { $0.getReportResult = .success([0x01, 0x00]) }
        fixture.manager.start()
        fixture.transport.attach(deviceA)

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.recorder.initialReports.isEmpty)
        #expect(fixture.recorder.warnings == [.initialStateUndecodable(.invalidLength(expected: 7, actual: 2))])
    }
}

@Suite("DeviceSessionManager input forwarding")
@MainActor
struct DeviceSessionInputTests {
    @Test("valid reports are forwarded; failed and undecodable callbacks are dropped")
    func forwarding() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        connection.sendInput(HIDFakeFrames.button1Input)
        // A failed callback may carry the stale bytes of the previous report: never decoded.
        connection.sendInput(HIDFakeFrames.button1Input, result: .aborted)
        connection.sendInput([0x01, 0x00, 0x00])
        connection.sendInput(HIDFakeFrames.restInput)

        #expect(fixture.recorder.inputReports == [button1Report, restReport])
        #expect(fixture.manager.droppedInputEventCount == 2)
        #expect(
            fixture.recorder.warnings == [
                .inputReportDropped(.transportError(.aborted)),
                .inputReportDropped(.undecodable(.invalidLength(expected: 7, actual: 3))),
            ])
    }

    @Test("input from a closed connection is never forwarded")
    func staleConnectionInput() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)
        fixture.manager.stop(turnOffLEDs: false)

        connection.sendInput(HIDFakeFrames.button1Input)
        #expect(fixture.recorder.inputReports.isEmpty)
    }
}

@Suite("DeviceSessionManager unplug and reconnect")
@MainActor
struct DeviceSessionHotPlugTests {
    @Test("unplug reported by both sources disconnects once and waits")
    func unplugOnce() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        fixture.transport.remove(deviceA.token)

        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .deviceRemoved)])
        #expect(fixture.manager.state == .waitingForDevice)
        #expect(fixture.manager.connectedDevice == nil)
        #expect(fixture.manager.lastWrittenLEDState == nil)
        #expect(fixture.manager.lastWrittenBlinkTiming == nil)
        #expect(connection.closeCount == 1)
        #expect(connection.calls.suffix(2) == [.stopInputReports, .close])
        #expect(!connection.isReceivingInput)
    }

    @Test("unplug reported only by the monitor is handled the same way")
    func unplugMonitorOnly() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        fixture.transport.remove(deviceA.token, notifyConnection: false)
        connection.simulateRemoval()

        #expect(fixture.recorder.disconnections.count == 1)
        #expect(fixture.manager.state == .waitingForDevice)
        #expect(connection.closeCount == 1)
    }

    @Test("reconnect re-reads the state and re-applies blink timing and LEDs")
    func reconnect() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        fixture.manager.setLEDState(SessionFixture.ledOther)
        fixture.transport.remove(deviceA.token)

        let replugged = FakeHIDTransport.candidate(3)
        fixture.transport.attach(replugged)
        let connection = try #require(fixture.transport.lastConnection)

        #expect(fixture.transport.connections.count == 2)
        #expect(fixture.manager.state == .connected(replugged.info))
        #expect(
            connection.calls == [
                .onRemoval,
                .startInputReports,
                .getReport(kind: .input, reportID: 1, length: 7),
                .setReport(SessionFixture.blink.bytes, kind: .feature),
                .setReport(SessionFixture.ledOther.bytes, kind: .feature),
            ])
        #expect(fixture.recorder.initialReports.count == 2)
        #expect(
            fixture.recorder.states == [
                .waitingForDevice, .connected(deviceA.info), .waitingForDevice, .connected(replugged.info),
            ])
    }

    @Test("after unplug, another matching device that is already attached is opened")
    func failoverToSecondDevice() throws {
        let fixture = SessionFixture(devices: [deviceA, deviceB])
        fixture.manager.start()
        #expect(fixture.manager.connectedDevice == deviceA)

        fixture.transport.remove(deviceA.token)

        #expect(fixture.manager.connectedDevice == deviceB)
        #expect(fixture.manager.state == .connected(deviceB.info))
        #expect(fixture.recorder.disconnections.count == 1)
        #expect(fixture.transport.openCalls.map(\.token) == [deviceA.token, deviceB.token])
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.blinkWrites.count == 1)
        #expect(connection.ledWrites.count == 1)
    }

    @Test("the removed device is not reopened while the monitor still lists it")
    func removedDeviceNotReopened() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        // Only the connection sees the removal; the fake keeps listing the device.
        fixture.transport.lastConnection?.simulateRemoval()

        #expect(fixture.manager.state == .waitingForDevice)
        #expect(fixture.transport.openCalls.count == 1)
    }

    @Test("removal of a device that is not open is ignored")
    func otherDeviceRemoval() {
        let fixture = SessionFixture(devices: [deviceA, deviceB])
        fixture.manager.start()
        fixture.transport.remove(deviceB.token)

        #expect(fixture.manager.connectedDevice == deviceA)
        #expect(fixture.recorder.disconnections.isEmpty)
    }

    @Test("a device that vanishes before it opens leaves the session waiting")
    func vanishedBeforeOpen() {
        let fixture = SessionFixture()
        fixture.transport.openError = .openFailed(mode: .shared, code: .noDevice)
        fixture.manager.start()
        fixture.transport.attach(deviceA)

        #expect(fixture.manager.state == .waitingForDevice)
        #expect(fixture.transport.openCalls.count == 1)
    }

    @Test("stopping from onDisconnected prevents a reconnect")
    func stopFromDisconnectHandler() {
        let fixture = SessionFixture(devices: [deviceA, deviceB])
        fixture.manager.start()
        fixture.manager.onDisconnected = { [manager = fixture.manager] _, _ in
            manager.stop(turnOffLEDs: true)
        }
        fixture.transport.remove(deviceA.token)

        #expect(fixture.manager.state == .stopped)
        #expect(fixture.transport.openCalls.count == 1)
        #expect(!fixture.transport.isMonitoring)
    }
}

@Suite("DeviceSessionManager open mode, sleep, and stop")
@MainActor
struct DeviceSessionModeSleepStopTests {
    @Test("setOpenMode reopens the connected device in the new mode and resyncs")
    func reopenInNewMode() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let shared = try #require(fixture.transport.lastConnection)

        fixture.manager.setOpenMode(.shared)
        #expect(fixture.transport.openCalls.count == 1)

        fixture.manager.setOpenMode(.seize)
        let seized = try #require(fixture.transport.lastConnection)

        #expect(fixture.manager.openMode == .seize)
        #expect(shared.closeCount == 1)
        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .reopening)])
        #expect(
            fixture.transport.openCalls == [
                .init(token: deviceA.token, mode: .shared), .init(token: deviceA.token, mode: .seize),
            ])
        #expect(seized.mode == .seize)
        #expect(seized.calls == expectedConnectCalls)
        #expect(fixture.manager.state == .connected(deviceA.info))
    }

    @Test("setOpenMode while waiting only changes the next open")
    func setOpenModeWhileWaiting() {
        let fixture = SessionFixture()
        fixture.manager.start()
        fixture.manager.setOpenMode(.seize)
        fixture.transport.attach(deviceA)
        #expect(fixture.transport.openCalls == [.init(token: deviceA.token, mode: .seize)])
    }

    @Test("sleep turns LEDs off and defers writes; wake re-reads state and re-applies blink and LEDs")
    func sleepAndWake() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        fixture.manager.prepareForSleep(turnOffLEDs: true)
        #expect(connection.ledWrites.last == LEDStateReport.allOff.bytes)
        #expect(fixture.manager.isSuspended)
        #expect(fixture.manager.lastWrittenLEDState == nil)
        #expect(fixture.manager.lastWrittenBlinkTiming == nil)

        #expect(fixture.manager.setLEDState(SessionFixture.ledOther) == .deferred)
        let writesWhileAsleep = connection.setReports.count

        fixture.manager.handleWake()

        #expect(!fixture.manager.isSuspended)
        #expect(connection.getReportCount == 2)
        #expect(fixture.recorder.initialReports.count == 2)
        #expect(
            Array(connection.setReports.dropFirst(writesWhileAsleep)) == [
                SessionFixture.blink.bytes, SessionFixture.ledOther.bytes,
            ])
        #expect(fixture.manager.lastWrittenLEDState == SessionFixture.ledOther)
    }

    @Test("sleep without turning LEDs off writes nothing")
    func sleepKeepsLEDs() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)
        let writes = connection.setReports.count

        fixture.manager.prepareForSleep(turnOffLEDs: false)
        #expect(connection.setReports.count == writes)
        fixture.manager.handleWake()
        #expect(connection.setReports.count == writes + 2)
    }

    @Test("wake after an unplug during sleep reconnects to an attached device")
    func wakeReconnects() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        fixture.manager.prepareForSleep(turnOffLEDs: true)
        fixture.transport.remove(deviceA.token)
        fixture.transport.attach(deviceB)

        // Attached while suspended: opened, but LED writes wait for wake.
        #expect(fixture.manager.connectedDevice == deviceB)
        #expect(fixture.transport.lastConnection?.setReports.isEmpty == true)

        fixture.manager.handleWake()
        #expect(
            fixture.transport.lastConnection?.setReports == [
                SessionFixture.blink.bytes, SessionFixture.ledOn.bytes,
            ])
    }

    @Test("stop writes allOff, closes, stops monitoring, and is idempotent")
    func stopTurnsLEDsOff() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        fixture.manager.stop(turnOffLEDs: true)
        fixture.manager.stop(turnOffLEDs: true)

        #expect(connection.ledWrites.last == LEDStateReport.allOff.bytes)
        #expect(
            connection.calls.suffix(3) == [
                .setReport(LEDStateReport.allOff.bytes, kind: .feature), .stopInputReports, .close,
            ])
        #expect(connection.closeCount == 1)
        #expect(fixture.manager.state == .stopped)
        #expect(fixture.transport.stopMonitoringCount == 1)
        #expect(!fixture.transport.isMonitoring)
        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .stopped)])
        // The desired state survives for the next start.
        #expect(fixture.manager.desiredLEDState == SessionFixture.ledOn)
    }

    @Test("stop without turning LEDs off writes nothing")
    func stopKeepsLEDs() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)
        let writes = connection.setReports.count

        fixture.manager.stop(turnOffLEDs: false)
        #expect(connection.setReports.count == writes)
        #expect(connection.closeCount == 1)
    }

    @Test("start after stop reconnects and resyncs")
    func restart() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        fixture.manager.stop(turnOffLEDs: true)
        fixture.manager.start()

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.transport.connections.count == 2)
        #expect(fixture.transport.lastConnection?.calls == expectedConnectCalls)
    }
}

@Suite("DeviceSessionManager firmware value guards")
@MainActor
struct DeviceSessionGuardTests {
    @Test("LED value 3 is rejected and never sent")
    func ledValueThreeRejected() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)
        let rejected = LEDStateReport(payload: 0b11)
        #expect(rejected.containsFirmwareRejectedValue)

        #expect(fixture.manager.setLEDState(rejected) == .rejected)

        #expect(fixture.manager.desiredLEDState == SessionFixture.ledOn)
        #expect(fixture.recorder.warnings == [.ledStateRejected(rejected)])
        #expect(connection.ledWrites == [SessionFixture.ledOn.bytes])
        for bytes in connection.ledWrites {
            #expect(try !LEDStateReport(bytes: bytes).containsFirmwareRejectedValue)
        }
    }

    @Test("an initial LED state with value 3 falls back to allOff")
    func initialLEDValueThree() throws {
        let fixture = SessionFixture(devices: [deviceA], ledState: LEDStateReport(payload: 0b11 << 4))
        #expect(fixture.manager.desiredLEDState == .allOff)
        fixture.manager.start()
        #expect(fixture.transport.lastConnection?.ledWrites == [LEDStateReport.allOff.bytes])
    }

    @Test("blink timing 0 is rejected and never sent")
    func blinkZeroRejected() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.start()
        let zero = try BlinkTimingReport(onTime: 0, offTime: 10, allowZero: true)

        #expect(fixture.manager.setBlinkTiming(zero) == .rejected)
        #expect(fixture.manager.blinkTiming == SessionFixture.blink)
        #expect(fixture.transport.lastConnection?.blinkWrites == [SessionFixture.blink.bytes])
        #expect(fixture.recorder.warnings == [.blinkTimingRejected(zero)])
    }

    @Test("an initial blink timing with 0 falls back to the default", arguments: [(0, 10), (10, 0), (0, 0)])
    func initialBlinkZero(onTime: UInt8, offTime: UInt8) throws {
        let zero = try BlinkTimingReport(onTime: onTime, offTime: offTime, allowZero: true)
        let fallback = LEDSettings.default.blinkTimingReport
        let fixture = SessionFixture(devices: [deviceA], blinkTiming: zero)
        #expect(fixture.manager.blinkTiming == fallback)

        fixture.manager.start()

        #expect(fixture.transport.lastConnection?.blinkWrites == [fallback.bytes])
        #expect(fixture.manager.lastWrittenBlinkTiming == fallback)
        #expect(fixture.recorder.warnings.isEmpty)
    }
}

@Suite("DeviceSessionManager re-entrant callbacks while connecting")
@MainActor
struct DeviceSessionReentrancyTests {
    @Test("stop() from onInitialReport stays stopped and skips the blink and LED sync")
    func stopFromInitialReport() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.onInitialReport = { _, _ in fixture.manager.stop(turnOffLEDs: true) }

        fixture.manager.start()

        #expect(fixture.manager.state == .stopped)
        #expect(fixture.recorder.states == [.waitingForDevice, .connected(deviceA.info), .stopped])
        #expect(fixture.manager.connectedDevice == nil)
        let connection = try #require(fixture.transport.lastConnection)
        #expect(
            connection.calls == [
                .onRemoval,
                .startInputReports,
                .getReport(kind: .input, reportID: 1, length: 7),
                .setReport(LEDStateReport.allOff.bytes, kind: .feature),
                .stopInputReports,
                .close,
            ])
        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .stopped)])
    }

    @Test("setOpenMode(_:) from onInitialReport reopens once and only the new connection syncs")
    func setOpenModeFromInitialReport() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.onInitialReport = { _, _ in fixture.manager.setOpenMode(.seize) }

        fixture.manager.start()

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.manager.openMode == .seize)
        #expect(
            fixture.transport.openCalls == [
                .init(token: deviceA.token, mode: .shared), .init(token: deviceA.token, mode: .seize),
            ])
        #expect(
            fixture.recorder.states == [
                .waitingForDevice, .connected(deviceA.info), .waitingForDevice, .connected(deviceA.info),
            ])
        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .reopening)])
        try #require(fixture.transport.connections.count == 2)
        let first = fixture.transport.connections[0]
        #expect(first.setReports.isEmpty)
        #expect(first.closeCount == 1)
        #expect(fixture.transport.connections[1].calls == expectedConnectCalls)
    }

    @Test("stop() from an Input Report delivered while starting input is not overwritten by connected")
    func stopFromInputDuringStart() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.configureConnection = { connection in
            connection.duringStartInputReports = { $0.sendInput(HIDFakeFrames.button1Input) }
        }
        fixture.manager.onInputReport = { _, _ in fixture.manager.stop(turnOffLEDs: false) }

        fixture.manager.start()

        #expect(fixture.manager.state == .stopped)
        #expect(fixture.recorder.states == [.waitingForDevice, .stopped])
        #expect(fixture.manager.connectedDevice == nil)
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.getReportCount == 0)
        #expect(connection.setReports.isEmpty)
        #expect(connection.closeCount == 1)
    }

    @Test("an unplug delivered while starting input leaves the session waiting, not connected")
    func removalDuringStart() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.configureConnection = { connection in
            connection.duringStartInputReports = { _ in fixture.transport.remove(deviceA.token) }
        }

        fixture.manager.start()

        #expect(fixture.manager.state == .waitingForDevice)
        #expect(fixture.recorder.states == [.waitingForDevice])
        #expect(fixture.manager.connectedDevice == nil)
        #expect(fixture.recorder.disconnections == [.init(info: deviceA.info, reason: .deviceRemoved)])
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.getReportCount == 0)
        #expect(connection.setReports.isEmpty)
    }

    @Test("an unplug while starting input falls over to another attached device")
    func removalDuringStartFailsOver() throws {
        let fixture = SessionFixture(devices: [deviceA, deviceB])
        fixture.transport.configureConnection = { connection in
            guard connection.token == deviceA.token else { return }
            connection.duringStartInputReports = { _ in fixture.transport.remove(deviceA.token) }
        }

        fixture.manager.start()

        #expect(fixture.manager.state == .connected(deviceB.info))
        #expect(fixture.manager.connectedDevice == deviceB)
        #expect(fixture.recorder.states == [.waitingForDevice, .connected(deviceB.info)])
        try #require(fixture.transport.connections.map(\.token) == [deviceA.token, deviceB.token])
        #expect(fixture.transport.connections[0].setReports.isEmpty)
        #expect(fixture.transport.connections[1].calls == expectedConnectCalls)
    }

    @Test("stop() from onStateChange(connected) skips the initial sync")
    func stopFromConnectedStateChange() throws {
        let fixture = SessionFixture(devices: [deviceA])
        var states: [DeviceSessionState] = []
        fixture.manager.onStateChange = { state in
            states.append(state)
            if state.isConnected { fixture.manager.stop(turnOffLEDs: false) }
        }

        fixture.manager.start()

        #expect(fixture.manager.state == .stopped)
        #expect(states == [.waitingForDevice, .connected(deviceA.info), .stopped])
        let connection = try #require(fixture.transport.lastConnection)
        #expect(connection.getReportCount == 0)
        #expect(connection.setReports.isEmpty)
        #expect(fixture.recorder.initialReports.isEmpty)
    }
}

@Suite("DeviceSessionManager errors and recovery")
@MainActor
struct DeviceSessionErrorTests {
    @Test("kIOReturnNotPermitted surfaces Input Monitoring guidance and recovers with retryConnect")
    func notPermitted() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.openError = .openFailed(mode: .shared, code: .notPermitted)
        fixture.manager.start()

        let expected = DeviceSessionError.openFailed(mode: .shared, code: .notPermitted)
        #expect(fixture.manager.state == .error(expected))
        #expect(expected.code == .notPermitted)
        #expect(expected.message.contains("kIOReturnNotPermitted (0xe00002e2)"))
        #expect(expected.guidance.contains("OpenSWSC"))
        #expect(expected.guidance.contains("Input Monitoring"))
        #expect(expected.guidance.contains("kIOReturnNotPermitted (0xe00002e2)"))

        fixture.manager.retryConnect()
        #expect(fixture.manager.state == .error(expected))
        #expect(fixture.transport.openCalls.count == 2)

        fixture.transport.openError = nil
        fixture.manager.retryConnect()
        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.transport.startMonitoringCount == 1)
        #expect(fixture.transport.lastConnection?.calls == expectedConnectCalls)
    }

    @Test("kIOReturnExclusiveAccess suggests shared mode; switching mode retries")
    func exclusiveAccess() {
        let fixture = SessionFixture(devices: [deviceA], openMode: .seize)
        fixture.transport.openError = .openFailed(mode: .seize, code: .exclusiveAccess)
        fixture.manager.start()

        let expected = DeviceSessionError.openFailed(mode: .seize, code: .exclusiveAccess)
        #expect(fixture.manager.state == .error(expected))
        #expect(expected.guidance.contains("kIOReturnExclusiveAccess (0xe00002c5)"))
        #expect(expected.guidance.contains("OpenSWSC"))
        #expect(expected.guidance.contains("shared mode"))

        fixture.transport.openError = nil
        fixture.manager.setOpenMode(.shared)
        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.transport.openCalls.last == .init(token: deviceA.token, mode: .shared))
    }

    @Test("a USB STALL on an LED write is a warning and the write is retried")
    func pipeStalledWrite() throws {
        let fixture = SessionFixture()
        fixture.transport.configureConnection = { $0.setReportCodes[HardwareConstants.ledStateReportID] = .pipeStalled }
        fixture.manager.start()
        fixture.transport.attach(deviceA)
        let connection = try #require(fixture.transport.lastConnection)

        #expect(fixture.manager.state == .connected(deviceA.info))
        #expect(fixture.recorder.warnings == [.reportWriteFailed(reportID: 1, code: .pipeStalled)])
        #expect(fixture.manager.lastWrittenLEDState == nil)
        #expect(fixture.manager.lastWrittenBlinkTiming == SessionFixture.blink)

        connection.setReportCodes = [:]
        #expect(fixture.manager.setLEDState(SessionFixture.ledOn) == .written)
        #expect(connection.ledWrites == [SessionFixture.ledOn.bytes, SessionFixture.ledOn.bytes])
    }

    @Test("kUSBHostReturnPipeStalled guidance names the code and OpenSWSC")
    func pipeStalledGuidance() {
        let error = DeviceSessionError.openFailed(mode: .shared, code: .pipeStalled)
        #expect(error.guidance.contains("kUSBHostReturnPipeStalled (0xe0005000)"))
        #expect(error.guidance.contains("OpenSWSC"))
        #expect(error.description.contains(error.message))
    }

    @Test("a failed monitor start is an error; retryConnect starts monitoring again")
    func monitoringFailure() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.startMonitoringError = .openFailed(mode: .shared, code: .notPermitted)
        fixture.manager.start()

        #expect(fixture.manager.state == .error(.monitoringFailed(code: .notPermitted)))
        #expect(fixture.transport.openCalls.isEmpty)

        fixture.transport.startMonitoringError = nil
        fixture.manager.retryConnect()
        #expect(fixture.transport.startMonitoringCount == 2)
        #expect(fixture.manager.state == .connected(deviceA.info))
    }

    @Test("a failed Input Report start closes the device and reports the error")
    func inputReportsFailure() throws {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.configureConnection = {
            $0.startInputReportsError = .reportTransferFailed(
                operation: "startInputReports", kind: .input, reportID: 1, code: .notPermitted
            )
        }
        fixture.manager.start()
        let connection = try #require(fixture.transport.lastConnection)

        #expect(fixture.manager.state == .error(.inputReportsFailed(code: .notPermitted)))
        #expect(connection.closeCount == 1)
        #expect(fixture.recorder.disconnections.isEmpty)
        #expect(connection.setReports.isEmpty)
    }

    @Test("an attach while in an error state retries automatically")
    func attachRetriesAfterError() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.transport.openError = .openFailed(mode: .shared, code: .exclusiveAccess)
        fixture.manager.start()
        #expect(fixture.manager.state == .error(.openFailed(mode: .shared, code: .exclusiveAccess)))

        fixture.transport.openError = nil
        fixture.transport.attach(deviceB)
        #expect(fixture.manager.connectedDevice == deviceB)
    }

    @Test("retryConnect does nothing while connected or stopped")
    func retryNoOps() {
        let fixture = SessionFixture(devices: [deviceA])
        fixture.manager.retryConnect()
        #expect(fixture.manager.state == .stopped)
        #expect(fixture.transport.startMonitoringCount == 0)

        fixture.manager.start()
        fixture.manager.retryConnect()
        #expect(fixture.transport.openCalls.count == 1)
    }
}
