// Offline tests for Stage 6.1 `GlobalKeyRecorder` mapping, `MacroRecordingCoordinator`,
// and end-to-end `RuntimeCoordinator` on-the-fly physical `REC` recording.
// Every HID transport, event synthesizer, permission check, global key recorder, and clock is a fake;
// no live `CGEventTap`, USB device, or TCC prompt is ever touched.

import AppKit
import CoreGraphics
import Foundation
import SWSCKit
import Testing

@testable import SWSCRuntime

// MARK: - Fakes

@MainActor
private final class FakeGlobalKeyRecorder: GlobalKeyRecording {
    private(set) var isRecording = false
    var onKeyEvent: (@MainActor (CapturedKeyEvent) -> Void)?
    var onTapDisabled: (@MainActor () -> Void)?

    var startError: GlobalKeyRecorderError?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start() throws(GlobalKeyRecorderError) {
        startCount += 1
        if let startError {
            throw startError
        }
        isRecording = true
    }

    func stop() {
        if isRecording {
            stopCount += 1
            isRecording = false
        }
    }

    func emit(_ event: CapturedKeyEvent) {
        guard isRecording else { return }
        onKeyEvent?(event)
    }
}

@MainActor
private final class RecordingTestScheduler: MacroScheduling {
    final class Work: MacroScheduledWork {
        let id: Int
        let fireAt: ContinuousClock.Instant
        let action: @MainActor () -> Void
        private(set) var isCancelled = false

        init(id: Int, fireAt: ContinuousClock.Instant, action: @escaping @MainActor () -> Void) {
            self.id = id
            self.fireAt = fireAt
            self.action = action
        }

        func cancel() {
            isCancelled = true
        }
    }

    var now: ContinuousClock.Instant
    private var nextID = 0
    private var pending: [Work] = []

    init(start: ContinuousClock.Instant = ContinuousClock.now) {
        self.now = start
    }

    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) -> any MacroScheduledWork {
        nextID += 1
        let work = Work(id: nextID, fireAt: now + max(delay, .zero), action: action)
        pending.append(work)
        return work
    }

    func advance(by duration: Duration) {
        let target = now + duration
        while true {
            pending.removeAll { $0.isCancelled }
            guard
                let next =
                    pending
                    .filter({ $0.fireAt <= target })
                    .min(by: { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) })
            else {
                break
            }
            pending.removeAll { $0.id == next.id }
            now = next.fireAt
            next.action()
        }
        now = target
    }
}

private enum RecFixtures {
    static let p1s0 = LayerKey(position: .position1)
    static let p1s1 = LayerKey(position: .position1, shiftMask: .shift1)
    static let device = FakeHIDTransport.candidate(1)

    static let profile = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000C1"),
        name: "RTS",
        layers: [
            p1s0: Layer(buttons: [
                .button1: ButtonBinding(label: "Hold A", action: .keyHold(KeyCombo(keyCode: 0))),
                .rec: ButtonBinding(label: "Custom REC", action: .keyTap(KeyCombo(keyCode: 15))),
            ])
        ]
    )

    static let otherProfile = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000C2"),
        name: "Other",
        associatedBundleIDs: ["com.example.other"],
        layers: [p1s0: Layer(buttons: [.button3: ButtonBinding(action: .keyTap(KeyCombo(keyCode: 2)))])]
    )

    static let continuousDragProfile = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000C3"),
        name: "Canvas Drag",
        layers: [
            p1s0: Layer(
                buttons: [
                    .button1: ButtonBinding(label: "Hold A", action: .keyHold(KeyCombo(keyCode: 0))),
                    .rec: ButtonBinding(label: "Custom REC", action: .keyTap(KeyCombo(keyCode: 15))),
                ],
                axesOverride: AxisConfig(
                    xy: .continuousMouse(
                        speed: 1.0,
                        invertX: false,
                        invertY: false,
                        curve: .linear,
                        holdMouseButton: .middle
                    )
                )
            )
        ]
    )

    static func frame(
        x: Int = 0, y: Int = 0, rz: Int = 0,
        _ buttons: [PhysicalButton] = [],
        position: ProfileSwitchPosition = .position1
    ) -> [UInt8] {
        func tenBits(_ value: Int) -> UInt64 {
            UInt64(UInt16(bitPattern: Int16(value)) & 0x3FF)
        }
        let mask = buttons.reduce(UInt16(0)) { $0 | $1.buttonMaskBit }
        let payload =
            tenBits(x) | tenBits(y) << 10 | tenBits(rz) << 20
            | UInt64(mask & 0xFFF) << 32 | UInt64(4 - position.rawValue) << 44
        return [0x01] + (0..<6).map { UInt8(truncatingIfNeeded: payload >> UInt64(8 * $0)) }
    }

    static func ledModes(_ report: LEDStateReport?) -> [LEDMode] {
        (report ?? .allOff).slotValues.map { LEDMode(wireValue: $0) ?? .off }
    }
}

// MARK: - LiveGlobalKeyRecorder pure mapping tests

@Suite("GlobalKeyRecorder mapping")
struct GlobalKeyRecorderMappingTests {
    @Test("Maps CGEventFlags to canonical KeyModifier order")
    func modifierMapping() {
        let flags: CGEventFlags = [.maskSecondaryFn, .maskControl, .maskAlternate, .maskShift, .maskCommand]
        #expect(LiveGlobalKeyRecorder.keyModifiers(from: flags) == [.command, .shift, .option, .control, .function])
        #expect(LiveGlobalKeyRecorder.keyModifiers(from: []).isEmpty)
    }

    @Test("Converts keyDown/keyUp events and rejects non-key or out-of-range key codes")
    func eventConversion() {
        let now = ContinuousClock.now
        let down = LiveGlobalKeyRecorder.capturedEvent(
            type: .keyDown, keyCode: 8, flags: [.maskCommand, .maskShift], isAutoRepeat: 0, at: now
        )
        #expect(
            down
                == CapturedKeyEvent(
                    kind: .keyDown, keyCode: 8, modifiers: [.command, .shift], isAutoRepeat: false, instant: now))

        let repeatDown = LiveGlobalKeyRecorder.capturedEvent(
            type: .keyDown, keyCode: 8, flags: [], isAutoRepeat: 1, at: now
        )
        #expect(repeatDown?.isAutoRepeat == true)

        let up = LiveGlobalKeyRecorder.capturedEvent(
            type: .keyUp, keyCode: 8, flags: [.maskCommand], isAutoRepeat: 0, at: now
        )
        #expect(
            up == CapturedKeyEvent(kind: .keyUp, keyCode: 8, modifiers: [.command], isAutoRepeat: false, instant: now))

        #expect(
            LiveGlobalKeyRecorder.capturedEvent(
                type: .flagsChanged, keyCode: 55, flags: .maskCommand, isAutoRepeat: 0, at: now) == nil)
        #expect(
            LiveGlobalKeyRecorder.capturedEvent(type: .keyDown, keyCode: -1, flags: [], isAutoRepeat: 0, at: now) == nil
        )
        #expect(
            LiveGlobalKeyRecorder.capturedEvent(type: .keyDown, keyCode: 70_000, flags: [], isAutoRepeat: 0, at: now)
                == nil)
    }
}

// MARK: - MacroRecordingCoordinator unit tests

@Suite("MacroRecordingCoordinator (offline)")
@MainActor
struct MacroRecordingCoordinatorTests {
    private static let granted = PermissionsSnapshot(inputMonitoring: .granted, accessibility: .trusted)

    @Test("Permissions guard blocks entry when Input Monitoring or Accessibility is missing")
    func permissionsGuard() {
        let recorder = FakeGlobalKeyRecorder()
        let scheduler = RecordingTestScheduler()
        let coordinator = MacroRecordingCoordinator(recorder: recorder, scheduler: scheduler, now: { scheduler.now })

        let deniedInput = PermissionsSnapshot(inputMonitoring: .denied, accessibility: .trusted)
        #expect(
            !coordinator.handleRecPress(
                activeProfileID: RecFixtures.profile.id,
                permissions: deniedInput,
                synthesizerAccessibility: .trusted,
                at: scheduler.now
            ))
        #expect(!coordinator.isActive)
        #expect(coordinator.ledOverride == nil)
        #expect(recorder.startCount == 0)
        #expect(
            coordinator.snapshot.lastNotice
                == .cancelled(
                    reason: .permissionsMissing(
                        missingInputMonitoring: true, missingAccessibility: false
                    )))

        let deniedAx = PermissionsSnapshot(inputMonitoring: .granted, accessibility: .notTrusted)
        #expect(
            !coordinator.handleRecPress(
                activeProfileID: RecFixtures.profile.id,
                permissions: deniedAx,
                synthesizerAccessibility: .notTrusted,
                at: scheduler.now
            ))
        #expect(
            coordinator.snapshot.lastNotice
                == .cancelled(
                    reason: .permissionsMissing(
                        missingInputMonitoring: false, missingAccessibility: true
                    )))

        coordinator.dismissNotice()
        #expect(coordinator.snapshot.lastNotice == nil)
    }

    @Test("Handles GlobalKeyRecorder.start() failure and commit failure cleanly")
    func recorderAndSaveFailures() {
        let recorder = FakeGlobalKeyRecorder()
        recorder.startError = .eventTapCreationFailed
        let scheduler = RecordingTestScheduler()
        let coordinator = MacroRecordingCoordinator(recorder: recorder, scheduler: scheduler, now: { scheduler.now })

        #expect(
            coordinator.handleRecPress(
                activeProfileID: RecFixtures.profile.id,
                permissions: Self.granted,
                synthesizerAccessibility: .trusted,
                at: scheduler.now
            ))
        #expect(coordinator.snapshot.phase == .awaitingTarget(profileID: RecFixtures.profile.id))

        #expect(!coordinator.handleButtonPress(.button2, in: RecFixtures.p1s0, at: scheduler.now))
        #expect(!coordinator.isActive)
        #expect(!recorder.isRecording)
        #expect(coordinator.ledOverride == nil)
        #expect(!coordinator.isTimeoutArmed)
        #expect(
            coordinator.snapshot.lastNotice
                == .cancelled(
                    reason: .recorderStartFailed(GlobalKeyRecorderError.eventTapCreationFailed.description)
                ))

        // Now allow start, but fail persistence on commit.
        recorder.startError = nil
        coordinator.onCommitMacro = { _, _ in .failed("Disk full") }
        _ = coordinator.handleRecPress(
            activeProfileID: RecFixtures.profile.id,
            permissions: Self.granted,
            synthesizerAccessibility: .trusted,
            at: scheduler.now
        )
        _ = coordinator.handleButtonPress(.button2, in: RecFixtures.p1s0, at: scheduler.now)
        #expect(recorder.isRecording)
        recorder.emit(CapturedKeyEvent(kind: .keyDown, keyCode: 0, instant: scheduler.now))
        recorder.emit(CapturedKeyEvent(kind: .keyUp, keyCode: 0, instant: scheduler.now + .milliseconds(20)))
        #expect(
            !coordinator.handleRecPress(
                activeProfileID: RecFixtures.profile.id,
                permissions: Self.granted,
                synthesizerAccessibility: .trusted,
                at: scheduler.now + .milliseconds(40)
            ))
        #expect(!recorder.isRecording)
        #expect(coordinator.snapshot.lastNotice == .cancelled(reason: .saveFailed("Disk full")))
    }

    @Test("Timeout and Escape cancel cleanly via virtual scheduler and fake recorder")
    func timeoutAndEscape() {
        let recorder = FakeGlobalKeyRecorder()
        let scheduler = RecordingTestScheduler()
        let coordinator = MacroRecordingCoordinator(
            settings: MacroRecordingSettings(cancelOnEscape: true, timeoutSeconds: 10),
            recorder: recorder,
            scheduler: scheduler,
            now: { scheduler.now }
        )

        _ = coordinator.handleRecPress(
            activeProfileID: RecFixtures.profile.id,
            permissions: Self.granted,
            synthesizerAccessibility: .trusted,
            at: scheduler.now
        )
        #expect(coordinator.isTimeoutArmed)
        scheduler.advance(by: .seconds(10))
        #expect(!coordinator.isActive)
        #expect(coordinator.snapshot.lastNotice == .cancelled(reason: .timeout))

        // Start recording, send a keystroke at 6s (resets timeout to 16s), then press Escape at 12s.
        _ = coordinator.handleRecPress(
            activeProfileID: RecFixtures.profile.id,
            permissions: Self.granted,
            synthesizerAccessibility: .trusted,
            at: scheduler.now
        )
        _ = coordinator.handleButtonPress(.button1, in: RecFixtures.p1s0, at: scheduler.now)
        scheduler.advance(by: .seconds(6))
        recorder.emit(CapturedKeyEvent(kind: .keyDown, keyCode: 0, instant: scheduler.now))
        scheduler.advance(by: .seconds(6))
        #expect(coordinator.isActive)  // Would have timed out at 10s if timer hadn't reset.
        recorder.emit(
            CapturedKeyEvent(kind: .keyDown, keyCode: MacroRecordingStateMachine.escapeKeyCode, instant: scheduler.now))
        #expect(!coordinator.isActive)
        #expect(!recorder.isRecording)
        #expect(coordinator.snapshot.lastNotice == .cancelled(reason: .userCancelledWithEscape))
    }
}

// MARK: - End-to-end RuntimeCoordinator integration tests

@Suite("RuntimeCoordinator: on-the-fly REC workflow")
@MainActor
struct RuntimeCoordinatorRecordingTests {
    @MainActor
    private final class Harness {
        let transport = FakeHIDTransport()
        let synthesizer = FakeEventSynthesizer()
        let recorder = FakeGlobalKeyRecorder()
        let scheduler = RecordingTestScheduler()
        let workspaceCenter = NotificationCenter()
        let permissionsMonitor: PermissionsMonitor
        let coordinator: RuntimeCoordinator

        private var inputMonitoringValue: InputMonitoringAccess = .granted
        private var accessibilityTrustedValue = true
        private var callMark = 0
        private var transitionMark = 0

        init(settings: AppSettings = .default, profiles: [Profile] = [RecFixtures.profile, RecFixtures.otherProfile]) {
            var inputMonitoringBox: InputMonitoringAccess = .granted
            var accessibilityBox = true
            let hooks = PermissionsMonitor.SystemHooks(
                checkInputMonitoring: { inputMonitoringBox },
                requestInputMonitoring: { inputMonitoringBox == .granted },
                checkAccessibility: { accessibilityBox },
                requestAccessibility: { accessibilityBox },
                openURL: { _ in true }
            )
            permissionsMonitor = PermissionsMonitor(hooks: hooks)
            let appMonitor = FrontmostAppMonitor(
                notificationCenter: workspaceCenter,
                initialFrontmostApp: {
                    ActiveApplicationInfo(bundleIdentifier: "com.example.rts", localizedName: "RTS")
                },
                applicationExtractor: { $0.userInfo?["app"] as? ActiveApplicationInfo }
            )
            coordinator = RuntimeCoordinator(
                collection: ProfileCollection(profiles: profiles, settings: settings),
                transport: transport,
                synthesizer: synthesizer,
                frontmostAppMonitor: appMonitor,
                permissionsMonitor: permissionsMonitor,
                globalKeyRecorder: recorder,
                scheduler: scheduler,
                now: { [scheduler] in scheduler.now },
                permissionPollingInterval: nil
            )
            self.setInputMonitoring = { inputMonitoringBox = $0 }
            self.setAccessibility = {
                accessibilityBox = $0
                self.synthesizer.accessibilityStatus = $0 ? .trusted : .notTrusted
            }
            self.synthesizer.accessibilityStatus = .trusted
        }

        private var setInputMonitoring: (InputMonitoringAccess) -> Void = { _ in }
        private var setAccessibility: (Bool) -> Void = { _ in }

        var newCalls: [FakeEventSynthesizer.Call] {
            Array(synthesizer.calls[callMark...])
        }

        var newNonReleaseCalls: [FakeEventSynthesizer.Call] {
            newCalls.filter { $0 != .releaseAll }
        }

        var newTransitions: [OutputTransition] {
            Array(synthesizer.transitions[transitionMark...])
        }

        func mark() {
            callMark = synthesizer.calls.count
            transitionMark = synthesizer.transitions.count
        }

        func updatePermissions(inputMonitoring: InputMonitoringAccess, accessibility: Bool) {
            inputMonitoringValue = inputMonitoring
            accessibilityTrustedValue = accessibility
            setInputMonitoring(inputMonitoring)
            setAccessibility(accessibility)
            _ = coordinator.refreshPermissions()
        }

        func startAndConnect(initialButtons: [PhysicalButton] = []) {
            let initial = RecFixtures.frame(initialButtons)
            transport.configureConnection = { $0.getReportResult = .success(initial) }
            coordinator.start()
            transport.attach(RecFixtures.device)
            mark()
        }

        func send(_ buttons: [PhysicalButton], x: Int = 0, y: Int = 0, position: ProfileSwitchPosition = .position1) {
            transport.lastConnection?.sendInput(
                RecFixtures.frame(x: x, y: y, buttons, position: position),
                at: scheduler.now
            )
        }

        func advance(_ duration: Duration) {
            scheduler.advance(by: duration)
        }
    }

    @Test("Full physical REC -> Shift+Button -> keystrokes -> REC -> immediate macro playback loop")
    func fullEndToEndRecordingAndPlayback() {
        let harness = Harness()
        harness.startAndConnect()

        // Hold Button 1 first so we verify REC entry cleanly releases active holds.
        harness.send([.button1])
        #expect(harness.newCalls == [.keyDown(0, [])])

        // 1. Press REC -> releases Button 1 hold, enters awaitingTarget, red LED fastBlink + amber 1...6 solid.
        harness.send([.button1, .rec])
        #expect(harness.coordinator.snapshot.macroRecording.phase == .awaitingTarget(profileID: RecFixtures.profile.id))
        #expect(harness.synthesizer.tracker.isIdle)
        #expect(
            RecFixtures.ledModes(harness.coordinator.snapshot.appliedLEDs) == [
                .solid, .solid, .solid, .solid, .solid, .solid, .fastBlink,
            ])
        #expect(!harness.recorder.isRecording)
        // Blink test is refused while recording is active.
        #expect(!harness.coordinator.startBlinkTest())

        // Release both buttons.
        harness.send([])

        // 2. Hold Shift 1 and press Button 2 -> starts GlobalKeyRecorder, red LED solid + Button 2 amber fastBlink.
        harness.send([.shift1])
        harness.send([.shift1, .button2])
        let expectedTarget = MacroRecordingTarget(
            profileID: RecFixtures.profile.id, layer: RecFixtures.p1s1, button: .button2)
        #expect(harness.coordinator.snapshot.macroRecording.phase == .recording(target: expectedTarget, stepCount: 0))
        #expect(harness.recorder.isRecording)
        #expect(
            RecFixtures.ledModes(harness.coordinator.snapshot.appliedLEDs) == [
                .off, .fastBlink, .off, .off, .off, .off, .solid,
            ])
        harness.send([])

        // While recording, pressing Button 1 does NOT synthesize any output.
        harness.mark()
        harness.send([.button1])
        harness.send([])
        #expect(harness.newCalls.isEmpty)

        // 3. Capture Cmd+C (keyCode 8) held 40ms.
        harness.recorder.emit(
            CapturedKeyEvent(kind: .keyDown, keyCode: 8, modifiers: [.command], instant: harness.scheduler.now))
        harness.advance(.milliseconds(40))
        harness.recorder.emit(
            CapturedKeyEvent(kind: .keyUp, keyCode: 8, modifiers: [.command], instant: harness.scheduler.now))
        #expect(harness.coordinator.snapshot.macroRecording.phase == .recording(target: expectedTarget, stepCount: 3))

        // 4. Press REC to save -> stops recorder, updates profile, turns red LED off, lights Button 2 amber on Shift 1.
        harness.send([.rec])
        #expect(!harness.recorder.isRecording)
        #expect(harness.coordinator.snapshot.macroRecording.phase == .idle)
        #expect(
            harness.coordinator.snapshot.macroRecording.lastNotice
                == .saved(
                    target: expectedTarget, macroName: "Recorded Button 2", stepCount: 3
                ))
        // Red REC LED is off (0), Button 1 amber is solid (1) on Base layer.
        #expect(
            RecFixtures.ledModes(harness.coordinator.snapshot.appliedLEDs) == [
                .solid, .off, .off, .off, .off, .off, .off,
            ])

        // Release REC (kept inert; no stray output).
        harness.mark()
        harness.send([])
        #expect(harness.newCalls.isEmpty)

        // 5. Immediately play back the freshly recorded macro on Shift 1 + Button 2!
        harness.send([.shift1])
        // Button 2 amber LED is now solid on Shift 1!
        #expect(
            RecFixtures.ledModes(harness.coordinator.snapshot.appliedLEDs) == [
                .solid, .solid, .off, .off, .off, .off, .off,
            ])
        harness.send([.shift1, .button2])
        #expect(harness.newCalls == [.keyDown(8, [.command])])
        harness.advance(.milliseconds(40))
        #expect(
            harness.newCalls == [
                .keyDown(8, [.command]),
                .keyUp(8, [.command]),
            ])
        #expect(harness.synthesizer.tracker.isIdle)
    }

    @Test("Disconnect, sleep, pause, profile switch, and recButtonMode change cancel recording safely")
    func safetyCancellations() throws {
        // Disconnect during recording
        do {
            let harness = Harness()
            harness.startAndConnect()
            harness.send([.rec])
            harness.send([])
            harness.send([.button1])
            #expect(harness.recorder.isRecording)

            harness.transport.remove(RecFixtures.device.token)
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .deviceDisconnected))
        }

        // Sleep during recording with turnOffLEDsOnQuitOrSleep = true writes allOff cleanly without intermediate flash
        do {
            let harness = Harness()
            harness.startAndConnect()
            harness.send([.rec])
            harness.send([])
            harness.send([.button1])
            let writesBeforeSleep = try #require(harness.transport.lastConnection).setReports.count

            harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .systemSleep))
            let sleepWrites = Array(
                try #require(harness.transport.lastConnection).setReports.dropFirst(writesBeforeSleep))
            #expect(sleepWrites == [LEDStateReport.allOff.bytes])
        }

        // Pause and active profile change cancel recording
        do {
            let harness = Harness()
            harness.startAndConnect()
            harness.send([.rec])
            #expect(harness.coordinator.snapshot.macroRecording.isActive)
            harness.coordinator.setPaused(true)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .paused))
            harness.coordinator.setPaused(false)

            harness.send([])
            harness.send([.rec])
            harness.send([])
            harness.send([.button2])
            #expect(harness.recorder.isRecording)
            harness.workspaceCenter.post(
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                userInfo: ["app": ActiveApplicationInfo(bundleIdentifier: "com.example.other", localizedName: "Other")]
            )
            #expect(!harness.recorder.isRecording)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .profileChanged))
        }

        // Switching recButtonMode to regularButton cancels recording and allows regular REC action
        do {
            let harness = Harness()
            harness.startAndConnect()
            harness.send([.rec])
            #expect(harness.coordinator.snapshot.macroRecording.isActive)

            var settings = harness.coordinator.settings
            settings.recButtonMode = .regularButton
            harness.coordinator.updateSettings(settings)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .recModeChanged))

            harness.send([])
            harness.mark()
            harness.send([.rec])
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.newCalls == [.keyTap(15, [])])
        }
    }

    @Test("Starting recording cancels an active blink test, and missing permissions refuse entry")
    func blinkTestAndPermissionsIntegration() {
        let harness = Harness()
        harness.startAndConnect()

        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        #expect(harness.coordinator.snapshot.isBlinkTestActive)

        harness.send([.rec])
        #expect(!harness.coordinator.snapshot.isBlinkTestActive)
        #expect(harness.coordinator.snapshot.macroRecording.phase == .awaitingTarget(profileID: RecFixtures.profile.id))

        harness.coordinator.cancelMacroRecording()
        #expect(!harness.coordinator.snapshot.macroRecording.isActive)
        harness.send([])

        // Revoke Input Monitoring -> REC refuses entry and surfaces notice without changing LEDs.
        harness.updatePermissions(inputMonitoring: .denied, accessibility: true)
        harness.send([.rec])
        #expect(!harness.coordinator.snapshot.macroRecording.isActive)
        #expect(
            harness.coordinator.snapshot.macroRecording.lastNotice
                == .cancelled(
                    reason: .permissionsMissing(missingInputMonitoring: true, missingAccessibility: false)
                ))
    }

    @Test(
        "Safety boundaries during recording with deflected continuous-drag puck emit zero phantom clicks or LED flashes"
    )
    func boundaryOrderingWithDeflectedContinuousDragPuck() throws {  // swiftlint:disable:this function_body_length
        func beginRecordingWithDeflectedPuck(settings: AppSettings = .default) -> Harness {
            let harness = Harness(
                settings: settings,
                profiles: [RecFixtures.continuousDragProfile, RecFixtures.otherProfile]
            )
            harness.startAndConnect()
            // Deflect puck past deadzone first so continuous middle-mouse drag engages, then enter recording.
            harness.send([], x: 300)
            #expect(harness.newCalls.contains(.mouseDown(.middle)))
            harness.send([.rec], x: 300)
            harness.send([], x: 300)
            harness.send([.button2], x: 300)
            harness.send([], x: 300)
            #expect(harness.recorder.isRecording)
            #expect(harness.synthesizer.tracker.isIdle)
            harness.mark()
            return harness
        }

        // 1a. stop() with turnOffLEDsOnQuitOrSleep = true -> single allOff LED write, zero clicks, .stopped notice.
        do {
            let harness = beginRecordingWithDeflectedPuck()
            let writesBefore = try #require(harness.transport.lastConnection).setReports.count

            harness.coordinator.stop()
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .stopped))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
            let writes = Array(try #require(harness.transport.lastConnection).setReports.dropFirst(writesBefore))
            #expect(writes == [LEDStateReport.allOff.bytes])
        }

        // 1b. stop() with turnOffLEDsOnQuitOrSleep = false -> zero clicks, .stopped notice.
        do {
            var settings = AppSettings.default
            settings.ledSettings.turnOffLEDsOnQuitOrSleep = false
            let harness = beginRecordingWithDeflectedPuck(settings: settings)

            harness.coordinator.stop()
            #expect(!harness.recorder.isRecording)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .stopped))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
        }

        // 2. setPaused(true) -> zero clicks AND single allOff USB write (no intermediate normal-LED flash).
        do {
            let harness = beginRecordingWithDeflectedPuck()
            let writesBefore = try #require(harness.transport.lastConnection).setReports.count

            harness.coordinator.setPaused(true)
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .paused))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
            let writes = Array(try #require(harness.transport.lastConnection).setReports.dropFirst(writesBefore))
            #expect(writes == [LEDStateReport.allOff.bytes])
        }

        // 3a. willSleepNotification (turnOffLEDsOnQuitOrSleep = true) -> zero clicks, single allOff, ticker stays stopped.
        do {
            let harness = beginRecordingWithDeflectedPuck()
            let writesBefore = try #require(harness.transport.lastConnection).setReports.count

            harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            harness.advance(.milliseconds(50))
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .systemSleep))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
            let writes = Array(try #require(harness.transport.lastConnection).setReports.dropFirst(writesBefore))
            #expect(writes == [LEDStateReport.allOff.bytes])
        }

        // 3b. willSleepNotification (turnOffLEDsOnQuitOrSleep = false) -> zero clicks, ticker stays stopped.
        do {
            var settings = AppSettings.default
            settings.ledSettings.turnOffLEDsOnQuitOrSleep = false
            let harness = beginRecordingWithDeflectedPuck(settings: settings)

            harness.workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            harness.advance(.milliseconds(50))
            #expect(!harness.recorder.isRecording)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .systemSleep))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
        }

        // 4. USB disconnect -> zero clicks, .deviceDisconnected notice.
        do {
            let harness = beginRecordingWithDeflectedPuck()

            harness.transport.remove(RecFixtures.device.token)
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .deviceDisconnected))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
        }

        // 5. Profile switch to non-drag profile -> zero clicks, single LED write matching incoming profile only.
        do {
            let harness = beginRecordingWithDeflectedPuck()
            let writesBefore = try #require(harness.transport.lastConnection).setReports.count

            harness.workspaceCenter.post(
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                userInfo: ["app": ActiveApplicationInfo(bundleIdentifier: "com.example.other", localizedName: "Other")]
            )
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .profileChanged))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
            let expectedIncomingLEDs = LEDPolicyEvaluator.report(
                from: [.off, .off, .solid, .off, .off, .off, .off]
            )
            let writes = Array(try #require(harness.transport.lastConnection).setReports.dropFirst(writesBefore))
            #expect(writes == [expectedIncomingLEDs.bytes])
        }

        // 6. Switching recButtonMode to .regularButton -> engages continuous drag once without press/release bounce.
        do {
            let harness = beginRecordingWithDeflectedPuck()
            var settings = harness.coordinator.settings
            settings.recButtonMode = .regularButton

            harness.coordinator.updateSettings(settings)
            #expect(!harness.recorder.isRecording)
            #expect(harness.coordinator.snapshot.macroRecording.lastNotice == .cancelled(reason: .recModeChanged))
            #expect(harness.newNonReleaseCalls == [.mouseDown(.middle)])
        }

        // 7. Accessibility revocation during recording -> zero mouseDown/mouseUp calls, .permissionsMissing notice.
        do {
            let harness = beginRecordingWithDeflectedPuck()

            harness.updatePermissions(inputMonitoring: .granted, accessibility: false)
            #expect(!harness.recorder.isRecording)
            #expect(!harness.coordinator.snapshot.macroRecording.isActive)
            #expect(
                harness.coordinator.snapshot.macroRecording.lastNotice
                    == .cancelled(
                        reason: .permissionsMissing(missingInputMonitoring: false, missingAccessibility: true)
                    ))
            #expect(harness.newNonReleaseCalls.isEmpty)
            #expect(harness.newTransitions.isEmpty)
            #expect(harness.synthesizer.tracker.isIdle)
        }
    }
}
