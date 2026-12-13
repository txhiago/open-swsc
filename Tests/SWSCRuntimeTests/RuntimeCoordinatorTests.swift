// Stage 4.5 RuntimeCoordinator and ContinuousAxisTicker, offline.
// Every device, report, notification, permission, and clock is a fake: the HID transport is in-memory,
// synthesized events are recorded (never posted), time is virtual (zero real sleeps), and notifications
// go to an isolated NotificationCenter. No IOKit, no TCC prompt, no System Settings window.

// One suite per coordinator concern; they share the harness below, so they stay in one file.
// swiftlint:disable file_length

import AppKit
import Foundation
import SWSCKit
import Testing

@testable import SWSCRuntime

// MARK: - Fixtures

private enum Keys {
    static let a = KeyCombo(keyCode: 0x00)
    static let s = KeyCombo(keyCode: 0x01)
    static let d = KeyCombo(keyCode: 0x02)
    static let g = KeyCombo(keyCode: 0x05)
    static let q = KeyCombo(keyCode: 0x0C)
    static let e = KeyCombo(keyCode: 0x0E)
}

private enum Apps {
    static let finder = ActiveApplicationInfo(bundleIdentifier: "com.apple.finder", localizedName: "Finder")
    static let game = ActiveApplicationInfo(bundleIdentifier: "com.example.game", localizedName: "Game")
    static let openSWSC = ActiveApplicationInfo(
        bundleIdentifier: ProfileResolver.openSWSCBundleIdentifier,
        localizedName: "OpenSWSC"
    )
    static let key = "app"
}

private enum RuntimeFixtures {
    static let p1s0 = LayerKey(position: .position1)
    static let p1s1 = LayerKey(position: .position1, shiftMask: .shift1)
    static let p1s2 = LayerKey(position: .position1, shiftMask: .shift2)
    static let p2s0 = LayerKey(position: .position2)
    static let p3s0 = LayerKey(position: .position3)

    static let playOnce = MacroDefinition(
        name: "Once", playbackMode: .playOnce,
        steps: [.keyTap(Keys.d), .delay(milliseconds: 100), .keyTap(Keys.d)]
    )
    static let whileHeld = MacroDefinition(
        name: "Held", playbackMode: .repeatWhileHeld,
        steps: [.keyTap(Keys.q), .delay(milliseconds: 50)]
    )
    static let toggle = MacroDefinition(
        name: "Toggle", playbackMode: .toggleRepeat, overlapPolicy: .ignoreWhileRunning,
        steps: [.keyTap(Keys.e), .delay(milliseconds: 100)]
    )

    /// Position 1: key hold, three macro modes, scroll step, click. Shift 1 and Shift 2: `button1` holds `S`.
    /// Position 2: continuous mouse (speed 0.25, holds the left button while deflected).
    /// Position 3: continuous scroll on X/Y and Rz (vertical).
    static let main = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000A1"),
        name: "Main",
        layers: [
            p1s0: Layer(buttons: [
                .button1: ButtonBinding(action: .keyHold(Keys.a)),
                .button2: ButtonBinding(action: .macro(playOnce)),
                .button3: ButtonBinding(action: .macro(whileHeld)),
                .button4: ButtonBinding(action: .macro(toggle)),
                .button5: ButtonBinding(action: .scrollStep(deltaX: 0, deltaY: 3)),
                .button6: ButtonBinding(action: .mouseClick(button: .left, clickCount: 1)),
            ]),
            p1s1: Layer(buttons: [.button1: ButtonBinding(action: .keyHold(Keys.s))]),
            p1s2: Layer(buttons: [.button1: ButtonBinding(action: .keyHold(Keys.s))]),
            p2s0: Layer(
                buttons: [.button4: ButtonBinding(action: .macro(toggle))],
                axesOverride: AxisConfig(
                    xy: .continuousMouse(
                        speed: 0.25, invertX: false, invertY: false, curve: .linear, holdMouseButton: .left)
                )
            ),
            p3s0: Layer(
                axesOverride: AxisConfig(
                    xy: .continuousScroll(speed: 1, invertX: false, invertY: false, curve: .linear),
                    rz: .continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear)
                )),
        ]
    )

    /// Matches `com.example.game`; `button1` holds `G`.
    static let game = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000B2"),
        name: "Game",
        associatedBundleIDs: ["com.example.game"],
        layers: [p1s0: Layer(buttons: [.button1: ButtonBinding(action: .keyHold(Keys.g))])]
    )

    /// An Input Report (same bit packing as `InputReportFixture` in `SWSCKitTests`).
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

    static func modes(_ report: LEDStateReport?) -> [LEDMode] {
        (report ?? .allOff).slotValues.map { LEDMode(wireValue: $0) ?? .off }
    }

    static let device = FakeHIDTransport.candidate(1)
}

/// Fake TCC state for `PermissionsMonitor`.
@MainActor
private final class FakePermissions {
    var inputMonitoring: InputMonitoringAccess = .granted
    var accessibilityTrusted = true
    var openedURLs: [URL] = []
    var inputMonitoringRequests = 0
    var accessibilityRequests = 0

    var hooks: PermissionsMonitor.SystemHooks {
        PermissionsMonitor.SystemHooks(
            checkInputMonitoring: { [unowned self] in inputMonitoring },
            requestInputMonitoring: { [unowned self] in
                inputMonitoringRequests += 1
                return inputMonitoring == .granted
            },
            checkAccessibility: { [unowned self] in accessibilityTrusted },
            requestAccessibility: { [unowned self] in
                accessibilityRequests += 1
                return accessibilityTrusted
            },
            openURL: { [unowned self] url in
                openedURLs.append(url)
                return true
            },
            sleep: { _ in throw CancellationError() }
        )
    }
}

/// Records like `FakeEventSynthesizer`, and refuses every press-type event while Accessibility is revoked
/// (releases are still recorded, as `CGEventSynthesizer` posts them best effort).
@MainActor
private final class RevocableSynthesizer: EventSynthesizing {
    let fake = FakeEventSynthesizer()
    var isRevoked = false
    private(set) var refused: [FakeEventSynthesizer.Call] = []

    var accessibilityStatus: AccessibilityStatus { isRevoked ? .notTrusted : .trusted }
    var calls: [FakeEventSynthesizer.Call] { fake.calls }

    func refreshAccessibilityStatus() -> AccessibilityStatus { accessibilityStatus }

    private func gate(_ call: FakeEventSynthesizer.Call, _ perform: () -> SynthesisOutcome) -> SynthesisOutcome {
        guard !isRevoked else {
            refused.append(call)
            return .accessibilityNotTrusted
        }
        return perform()
    }

    func keyDown(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        gate(.keyDown(keyCode, modifiers)) { fake.keyDown(keyCode, modifiers: modifiers) }
    }

    func keyUp(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        fake.keyUp(keyCode, modifiers: modifiers)
    }

    func keyTap(_ keyCode: UInt16, modifiers: [KeyModifier]) -> SynthesisOutcome {
        gate(.keyTap(keyCode, modifiers)) { fake.keyTap(keyCode, modifiers: modifiers) }
    }

    func mouseDown(_ button: MouseButton) -> SynthesisOutcome {
        gate(.mouseDown(button)) { fake.mouseDown(button) }
    }

    func mouseUp(_ button: MouseButton) -> SynthesisOutcome {
        fake.mouseUp(button)
    }

    func mouseClick(_ button: MouseButton, clickCount: Int) -> SynthesisOutcome {
        gate(.mouseClick(button, clickCount)) { fake.mouseClick(button, clickCount: clickCount) }
    }

    func moveMouse(deltaX: Double, deltaY: Double) -> SynthesisOutcome {
        gate(.moveMouse(deltaX, deltaY)) { fake.moveMouse(deltaX: deltaX, deltaY: deltaY) }
    }

    func scroll(deltaX: Int, deltaY: Int, unit: ScrollUnit) -> SynthesisOutcome {
        gate(.scroll(deltaX, deltaY, unit)) { fake.scroll(deltaX: deltaX, deltaY: deltaY, unit: unit) }
    }

    func releaseAll() -> SynthesisOutcome {
        fake.releaseAll()
    }
}

/// A coordinator wired to fakes, with one virtual clock for the deadline timer, the ticker, and macros.
@MainActor
private final class Harness {
    let transport: FakeHIDTransport
    let synthesizer = RevocableSynthesizer()
    let scheduler = ManualMacroScheduler()
    let center = NotificationCenter()
    let permissions = FakePermissions()
    let permissionsMonitor: PermissionsMonitor
    let frontmostAppMonitor: FrontmostAppMonitor
    let coordinator: RuntimeCoordinator
    let origin = ContinuousClock.now
    private(set) var snapshots: [RuntimeSnapshot] = []
    /// `synthesizer.calls.count` at the last `mark()`.
    private var callMark = 0

    init(
        profiles: [Profile] = [RuntimeFixtures.main],
        settings: AppSettings = AppSettings(),
        initialReport: [UInt8] = RuntimeFixtures.frame(),
        frontmost: ActiveApplicationInfo? = Apps.finder,
        attached: Bool = true,
        output: (any EventSynthesizing)? = nil,
        tickerConfiguration: ContinuousAxisTicker.Configuration = ContinuousAxisTicker.Configuration(
            tickInterval: .milliseconds(10), baseMousePointsPerSecond: 100, baseScrollPixelsPerSecond: 100
        )
    ) {
        transport = FakeHIDTransport(devices: attached ? [RuntimeFixtures.device] : [])
        transport.configureConnection = { $0.getReportResult = .success(initialReport) }
        permissionsMonitor = PermissionsMonitor(hooks: permissions.hooks)
        frontmostAppMonitor = FrontmostAppMonitor(
            notificationCenter: center,
            initialFrontmostApp: { frontmost },
            applicationExtractor: { $0.userInfo?[Apps.key] as? ActiveApplicationInfo }
        )
        let scheduler = scheduler
        let origin = origin
        coordinator = RuntimeCoordinator(
            collection: ProfileCollection(profiles: profiles, settings: settings),
            transport: transport,
            synthesizer: output ?? synthesizer,
            frontmostAppMonitor: frontmostAppMonitor,
            permissionsMonitor: permissionsMonitor,
            scheduler: scheduler,
            now: { origin + scheduler.now },
            tickerConfiguration: tickerConfiguration,
            zeroDelayRepeatInterval: .milliseconds(10),
            permissionPollingInterval: nil
        )
        coordinator.onSnapshotChange = { [unowned self] in snapshots.append($0) }
    }

    /// The connection opened by `start()`; only read after the harness has connected.
    var connection: FakeHIDConnection { transport.lastConnection! }  // swiftlint:disable:this force_unwrapping
    var snapshot: RuntimeSnapshot { coordinator.snapshot }
    var engine: MappingEngine { coordinator.engine }
    var now: ContinuousClock.Instant { origin + scheduler.now }

    func start() {
        coordinator.start()
        mark()
    }

    /// Forgets the calls so far; `newCalls` returns only what happens next.
    func mark() {
        callMark = synthesizer.calls.count
    }

    var newCalls: [FakeEventSynthesizer.Call] {
        Array(synthesizer.calls[callMark...])
    }

    func send(
        x: Int = 0, y: Int = 0, rz: Int = 0,
        _ buttons: [PhysicalButton] = [],
        position: ProfileSwitchPosition = .position1
    ) {
        connection.sendInput(RuntimeFixtures.frame(x: x, y: y, rz: rz, buttons, position: position), at: now)
    }

    /// Sends a literal Input Report.
    func send(bytes: [UInt8]) {
        connection.sendInput(bytes, at: now)
    }

    /// Revokes (or restores) Accessibility in the synthesizer only, so `PermissionsMonitor` sees no change.
    func setSynthesisRevoked(_ revoked: Bool) {
        synthesizer.isRevoked = revoked
    }

    /// Revokes (or restores) Accessibility in both the synthesizer and the permission check.
    func setAccessibilityRevoked(_ revoked: Bool) {
        synthesizer.isRevoked = revoked
        permissions.accessibilityTrusted = !revoked
    }

    func advance(_ milliseconds: Int) {
        scheduler.advance(milliseconds: milliseconds)
    }

    func activate(_ app: ActiveApplicationInfo) {
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil, userInfo: [Apps.key: app])
    }

    func postSleep() {
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
    }

    func postWake() {
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
    }
}

private func keyDown(_ combo: KeyCombo) -> FakeEventSynthesizer.Call { .keyDown(combo.keyCode, combo.modifiers) }
private func keyUp(_ combo: KeyCombo) -> FakeEventSynthesizer.Call { .keyUp(combo.keyCode, combo.modifiers) }
private func keyTap(_ combo: KeyCombo) -> FakeEventSynthesizer.Call { .keyTap(combo.keyCode, combo.modifiers) }

// MARK: - Connection and initial sync

@Suite("RuntimeCoordinator: connection and initial sync")
@MainActor
struct RuntimeCoordinatorConnectionTests {
    @Test(
        "Initial GetReport sync adopts a held Shift, writes blink timing then LEDs, and arms the suppression deadline")
    func initialSync() throws {
        var settings = AppSettings()
        settings.globalTuning.shiftTransitionPuckSuppressionMs = 120
        settings.ledSettings.blinkOnMilliseconds = 200
        settings.ledSettings.blinkOffMilliseconds = 300
        let harness = Harness(settings: settings, initialReport: RuntimeFixtures.frame(x: -400, [.shift2]))
        harness.start()

        let connection = harness.connection
        #expect(connection.mode == .shared)
        #expect(connection.getReportCount == 1)
        let blink = settings.ledSettings.blinkTimingReport
        // Blink timing goes out before the first LED state, and each exactly once.
        #expect(connection.setReports == [blink.bytes, harness.engine.leds.bytes])
        #expect(RuntimeFixtures.modes(harness.engine.leds) == Array(repeating: .solid, count: 6) + [.off])

        let snapshot = harness.snapshot
        #expect(snapshot.isRunning)
        #expect(snapshot.isConnected)
        #expect(snapshot.connectedDevice == RuntimeFixtures.device.info)
        #expect(snapshot.openMode == .shared)
        #expect(snapshot.shiftMask == .shift2)
        #expect(snapshot.activeLayer == RuntimeFixtures.p1s2)
        #expect(snapshot.pressedButtons == [.shift2])
        #expect(snapshot.rawPuck == RawPuckValues(x: -400, y: 0, rz: 0))
        #expect(snapshot.activeProfile == RuntimeFixtures.main)
        #expect(snapshot.profileResolutionReason == .firstProfile)
        #expect(snapshot.frontmostApp == Apps.finder)
        #expect(snapshot.appliedLEDs == harness.engine.leds)
        #expect(snapshot.desiredLEDs == harness.engine.leds)
        #expect(snapshot.appliedBlinkTiming == blink)
        #expect(snapshot.desiredBlinkTiming == blink)
        #expect(snapshot.permissions == PermissionsSnapshot(inputMonitoring: .granted, accessibility: .trusted))
        #expect(snapshot.guidance.isEmpty)
        #expect(harness.snapshots.last == snapshot)

        // The Shift adopted on connect opened the puck suppression window; the timer commits it with no report.
        let deadline = try #require(harness.engine.nextDeadline)
        #expect(harness.coordinator.isDeadlineArmed)
        #expect(harness.scheduler.requestedDelays.last == deadline - harness.now)
        harness.scheduler.advance(by: deadline - harness.now)
        #expect(harness.engine.nextDeadline == nil)
        #expect(!harness.coordinator.isDeadlineArmed)
        #expect(harness.snapshot.conditionedPuck.x == harness.engine.conditionedAxisValue(for: .x))
        #expect(harness.scheduler.pendingCount == 0)
    }

    @Test("Without a controller the runtime waits; attaching one connects and syncs")
    func waitThenAttach() {
        let harness = Harness(attached: false)
        harness.start()
        #expect(harness.snapshot.connectionState == .waitingForDevice)
        #expect(harness.transport.connections.isEmpty)
        harness.transport.attach(RuntimeFixtures.device)
        #expect(harness.snapshot.isConnected)
        #expect(harness.connection.ledWrites == [harness.engine.leds.bytes])
    }

    @Test("A missing Input Monitoring grant shows guidance; granting it reconnects automatically")
    func inputMonitoringRetry() {
        let harness = Harness()
        harness.permissions.inputMonitoring = .denied
        harness.transport.openError = .openFailed(mode: .shared, code: .notPermitted)
        harness.start()
        guard case .error = harness.snapshot.connectionState else {
            Issue.record("expected an error state, got \(harness.snapshot.connectionState)")
            return
        }
        #expect(harness.snapshot.lastTransportError != nil)
        #expect(!harness.snapshot.guidance.isEmpty)

        harness.transport.openError = nil
        harness.permissions.inputMonitoring = .granted
        harness.coordinator.refreshPermissions()
        #expect(harness.snapshot.isConnected)
        #expect(harness.snapshot.lastTransportError == nil)
    }
}

// MARK: - Shift timing

@Suite("RuntimeCoordinator: Shift timing and the deadline timer")
@MainActor
struct RuntimeCoordinatorShiftTests {
    @Test("Shift released before the button: the timer commits the Shift release, the hold ends with its exact keyUp")
    func shiftReleasedFirst() {
        let harness = Harness()
        harness.start()
        harness.send([.shift1])
        harness.advance(10)
        harness.send([.shift1, .button1])
        #expect(harness.newCalls == [keyDown(Keys.s)])

        harness.advance(10)
        harness.send([.button1])
        #expect(harness.coordinator.isDeadlineArmed)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s1)
        // No further report: the 30 ms release debounce commits through the deadline timer alone.
        harness.advance(30)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s0)
        #expect(!harness.coordinator.isDeadlineArmed)
        #expect(harness.newCalls == [keyDown(Keys.s)])

        harness.advance(10)
        harness.send()
        #expect(harness.newCalls == [keyDown(Keys.s), keyUp(Keys.s)])
        #expect(harness.synthesizer.fake.tracker.isIdle)
        #expect(harness.scheduler.pendingCount == 0)
    }

    @Test("A bouncy Shift 2 keeps its layer; the final release commits from the timer with no further report")
    func bouncyShift2() {
        let harness = Harness()
        harness.start()
        harness.send([.shift2])
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s2)
        // Bounce: the contact opens for 10 ms (< 30 ms release debounce), then closes again.
        harness.advance(10)
        harness.send()
        #expect(harness.coordinator.isDeadlineArmed)
        harness.advance(5)
        harness.send([.button1])
        #expect(harness.newCalls == [keyDown(Keys.s)])
        harness.advance(5)
        harness.send([.shift2, .button1])
        #expect(!harness.coordinator.isDeadlineArmed)
        #expect(harness.scheduler.pendingCount == 0)
        harness.advance(100)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s2)

        harness.send([.button1])
        #expect(harness.coordinator.isDeadlineArmed)
        let published = harness.snapshots.count
        harness.advance(30)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s0)
        #expect(harness.snapshots.count == published + 1)
        harness.send()
        #expect(harness.newCalls == [keyDown(Keys.s), keyUp(Keys.s)])
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }
}

// MARK: - Continuous axes

@Suite("RuntimeCoordinator: continuous axes")
@MainActor
struct RuntimeCoordinatorContinuousTests {
    @Test("Continuous mouse drags with holdMouseButton, accumulates fractions, and centering leaves nothing pending")
    func mouseDrag() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position2))
        harness.start()
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p2s0)
        #expect(harness.scheduler.pendingCount == 0)

        harness.send(x: 511, y: 511, position: .position2)
        #expect(harness.newCalls == [.mouseDown(.left)])
        #expect(harness.coordinator.ticker.isRunning)
        #expect(harness.snapshot.continuousAxes.heldMouseButton == .left)
        // 0.25 speed x 100 points/s = 0.25 point per 10 ms tick: one whole point every fourth tick.
        harness.advance(30)
        #expect(harness.newCalls == [.mouseDown(.left)])
        harness.advance(10)
        #expect(harness.newCalls == [.mouseDown(.left), .moveMouse(1, 1)])
        harness.advance(40)
        #expect(harness.newCalls == [.mouseDown(.left), .moveMouse(1, 1), .moveMouse(1, 1)])
        #expect(harness.synthesizer.fake.tracker.dragButton == .left)

        harness.send(position: .position2)
        #expect(harness.newCalls.last == .mouseUp(.left))
        #expect(!harness.coordinator.ticker.isRunning)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.synthesizer.fake.tracker.isIdle)
        harness.advance(100)
        #expect(harness.newCalls.count == 4)
    }

    @Test("Continuous X/Y and Rz scroll are summed in pixels; reversing direction and centering stop cleanly")
    func scroll() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position3))
        harness.start()
        // Puck forward and twist counter-clockwise both scroll up (deltaY > 0).
        harness.send(y: -512, rz: -512, position: .position3)
        harness.advance(30)
        #expect(harness.newCalls == Array(repeating: .scroll(0, 2, .pixel), count: 3))

        harness.mark()
        harness.send(x: 511, y: 511, position: .position3)
        harness.advance(20)
        #expect(harness.newCalls == Array(repeating: .scroll(1, -1, .pixel), count: 2))

        harness.mark()
        harness.send(position: .position3)
        #expect(harness.scheduler.pendingCount == 0)
        harness.advance(100)
        #expect(harness.newCalls.isEmpty)
    }
}

// MARK: - Macros

@Suite("RuntimeCoordinator: macros and LEDs")
@MainActor
struct RuntimeCoordinatorMacroTests {
    @Test("playOnce, repeatWhileHeld, and toggleRepeat run on the shared clock and blink their LEDs")
    func macroModes() throws {
        let harness = Harness()
        harness.start()

        // playOnce: the first tap is synchronous, the second after 100 ms; the LED blinks meanwhile.
        harness.send([.button2])
        #expect(harness.newCalls == [keyTap(Keys.d)])
        #expect(harness.snapshot.activeMacroButtons == [.button2])
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[1] == .fastBlink)
        harness.send()
        harness.advance(100)
        #expect(harness.newCalls == [keyTap(Keys.d), keyTap(Keys.d)])
        #expect(harness.snapshot.activeMacroButtons.isEmpty)
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[1] == .solid)

        // repeatWhileHeld: repeats every 50 ms until the button is released.
        harness.mark()
        harness.send([.button3])
        harness.advance(100)
        #expect(harness.newCalls == Array(repeating: keyTap(Keys.q), count: 3))
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[2] == .fastBlink)
        harness.send()
        harness.advance(200)
        #expect(harness.newCalls.count == 3)
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[2] == .solid)

        // toggleRepeat: keeps running after release until the next press.
        harness.mark()
        harness.send([.button4])
        harness.send()
        harness.advance(200)
        #expect(harness.newCalls == Array(repeating: keyTap(Keys.e), count: 3))
        #expect(harness.snapshot.activeMacroButtons == [.button4])
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[3] == .fastBlink)
        harness.send([.button4])
        harness.send()
        harness.advance(500)
        #expect(harness.newCalls.count == 3)
        #expect(harness.snapshot.activeMacroButtons.isEmpty)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(
            RuntimeFixtures.modes(try harness.connection.ledWrites.last.map { try LEDStateReport(bytes: $0) })
                == Array(repeating: .solid, count: 6) + [.off])
    }

    @Test("Unplugging cancels macros, stops the ticker, releases every hold, and reconnects cleanly")
    func unplug() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position2))
        harness.start()
        harness.send(x: 511, [.button4], position: .position2)
        #expect(harness.newCalls == [keyTap(Keys.e), .mouseDown(.left)])
        #expect(harness.coordinator.macroRunner.isRunning)
        #expect(harness.coordinator.ticker.isRunning)

        harness.mark()
        harness.transport.remove(RuntimeFixtures.device.token)
        #expect(harness.newCalls == [.mouseUp(.left), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(!harness.coordinator.ticker.isRunning)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.synthesizer.fake.tracker.isIdle)
        #expect(harness.snapshot.connectionState == .waitingForDevice)
        #expect(harness.snapshot.activeMacroButtons.isEmpty)
        #expect(harness.snapshot.pressedButtons.isEmpty)
        #expect(!harness.snapshot.continuousAxes.isActive)
        #expect(harness.snapshot.continuousAxes.heldMouseButton == nil)
        #expect(harness.snapshot.rawPuck == .zero)
        harness.advance(500)
        #expect(harness.newCalls == [.mouseUp(.left), .releaseAll])

        // Plugging it back in with the puck still deflected re-engages the drag without firing buttons.
        harness.transport.configureConnection = {
            $0.getReportResult = .success(RuntimeFixtures.frame(x: 511, [.button4], position: .position2))
        }
        harness.transport.attach(RuntimeFixtures.device)
        #expect(harness.snapshot.isConnected)
        #expect(harness.newCalls.suffix(1) == [.mouseDown(.left)])
        #expect(!harness.newCalls.contains(keyTap(Keys.e)))
    }
}

// MARK: - Sleep and wake

@Suite("RuntimeCoordinator: sleep and wake")
@MainActor
struct RuntimeCoordinatorSleepTests {
    @Test(
        "Sleep releases everything and follows turnOffLEDsOnQuitOrSleep; wake resyncs blink timing and LEDs",
        arguments: [true, false])
    func sleepWake(_ turnOff: Bool) {
        var settings = AppSettings()
        settings.ledSettings.turnOffLEDsOnQuitOrSleep = turnOff
        let harness = Harness(settings: settings)
        harness.start()
        let mapped = harness.engine.leds
        harness.send([.button1])
        harness.send([.button1, .button4])
        #expect(harness.newCalls == [keyDown(Keys.a), keyTap(Keys.e)])
        let writesBefore = harness.connection.ledWrites.count

        harness.mark()
        harness.postSleep()
        #expect(harness.newCalls == [keyUp(Keys.a), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.snapshot.isSuspendedForSleep)
        let sleepWrites = Array(harness.connection.ledWrites.dropFirst(writesBefore))
        if turnOff {
            #expect(sleepWrites.last == LEDStateReport.allOff.bytes)
        } else {
            #expect(!sleepWrites.contains(LEDStateReport.allOff.bytes))
        }

        // Reports during sleep are ignored.
        harness.mark()
        harness.send([.button6])
        harness.advance(1_000)
        #expect(harness.newCalls.isEmpty)

        let blinkWrites = harness.connection.blinkWrites.count
        let getReports = harness.connection.getReportCount
        harness.permissions.accessibilityTrusted = true
        harness.postWake()
        #expect(!harness.snapshot.isSuspendedForSleep)
        #expect(harness.connection.getReportCount == getReports + 1)
        #expect(harness.connection.blinkWrites.count == blinkWrites + 1)
        #expect(harness.connection.ledWrites.last == mapped.bytes)
        #expect(harness.snapshot.appliedLEDs == mapped)
        #expect(harness.snapshot.appliedBlinkTiming == settings.ledSettings.blinkTimingReport)
        #expect(harness.newCalls == [.releaseAll])
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }
}

// MARK: - Profiles

@Suite("RuntimeCoordinator: profile switching")
@MainActor
struct RuntimeCoordinatorProfileTests {
    @Test("Frontmost-app switching releases holds; held buttons stay inert in the new profile")
    func autoSwitch() {
        let harness = Harness(profiles: [RuntimeFixtures.main, RuntimeFixtures.game])
        harness.start()
        harness.send([.button1])
        #expect(harness.newCalls == [keyDown(Keys.a)])

        harness.activate(Apps.game)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        #expect(harness.snapshot.profileResolutionReason == .appMatch(bundleID: "com.example.game"))
        #expect(harness.snapshot.frontmostApp == Apps.game)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a), .releaseAll])

        harness.send([.button1])
        harness.send()
        harness.send([.button1])
        #expect(harness.newCalls.suffix(1) == [keyDown(Keys.g)])
        harness.send()
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }

    @Test("ignoreSelfAppForAutoSwitch keeps the profile while OpenSWSC is frontmost; turning it off re-resolves")
    func ignoreSelf() {
        let harness = Harness(profiles: [RuntimeFixtures.main, RuntimeFixtures.game], frontmost: Apps.game)
        harness.start()
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        harness.activate(Apps.openSWSC)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        #expect(harness.snapshot.profileResolutionReason == .preservedForSelfApp)

        var settings = harness.coordinator.settings
        settings.ignoreSelfAppForAutoSwitch = false
        harness.coordinator.updateSettings(settings)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.main)
        #expect(harness.snapshot.profileResolutionReason == .firstProfile)

        settings.defaultProfileID = RuntimeFixtures.game.id
        harness.coordinator.updateSettings(settings)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        #expect(harness.snapshot.profileResolutionReason == .defaultProfile)
    }

    @Test("A manual pin overrides automatic switching until cleared; unknown pins are refused")
    func manualPin() {
        let harness = Harness(profiles: [RuntimeFixtures.main, RuntimeFixtures.game])
        harness.start()
        harness.send([.button1])
        #expect(harness.coordinator.setManualProfilePin(RuntimeFixtures.game.id))
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        #expect(harness.snapshot.manualPinnedProfileID == RuntimeFixtures.game.id)
        #expect(harness.snapshot.profileResolutionReason == .manualPin)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a), .releaseAll])

        harness.activate(Apps.finder)
        harness.activate(Apps.game)
        harness.activate(Apps.finder)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.game)
        #expect(!harness.coordinator.setManualProfilePin(UUID()))
        #expect(harness.snapshot.manualPinnedProfileID == RuntimeFixtures.game.id)

        harness.coordinator.setManualProfilePin(nil)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.main)
        #expect(harness.snapshot.manualPinnedProfileID == nil)
    }

    @Test("updateProfiles: editing the active profile is a boundary; removing a pinned profile clears the pin")
    func updateProfiles() {
        let harness = Harness(profiles: [RuntimeFixtures.main, RuntimeFixtures.game])
        harness.start()
        harness.coordinator.setManualProfilePin(RuntimeFixtures.game.id)
        harness.send([.button1])
        #expect(harness.newCalls.suffix(1) == [keyDown(Keys.g)])

        var edited = RuntimeFixtures.game
        edited.name = "Game 2"
        harness.mark()
        harness.coordinator.updateProfiles([RuntimeFixtures.main, edited])
        #expect(harness.snapshot.activeProfile?.name == "Game 2")
        #expect(harness.newCalls == [keyUp(Keys.g), .releaseAll])

        harness.coordinator.updateProfiles([RuntimeFixtures.main])
        #expect(harness.snapshot.manualPinnedProfileID == nil)
        #expect(harness.snapshot.activeProfile == RuntimeFixtures.main)
    }
}

// MARK: - Accessibility

@Suite("RuntimeCoordinator: Accessibility revocation")
@MainActor
struct RuntimeCoordinatorAccessibilityTests {
    @Test("A refused event runs the safety cleanup once and shows guidance; a later grant resumes output")
    func refusedEvent() throws {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position3))
        harness.start()
        harness.send(y: -512, position: .position3)
        harness.advance(10)
        #expect(harness.newCalls == [.scroll(0, 1, .pixel)])

        // Revoked: the next tick is refused, so the cleanup stops the ticker and releases everything.
        harness.synthesizer.isRevoked = true
        harness.permissions.accessibilityTrusted = false
        harness.advance(10)
        #expect(harness.synthesizer.refused == [.scroll(0, 1, .pixel)])
        #expect(harness.newCalls == [.scroll(0, 1, .pixel), .releaseAll])
        #expect(!harness.coordinator.ticker.isRunning)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.snapshot.isAccessibilityBlocked)
        let guidance = try #require(PermissionsMonitor.accessibilityGuidance(for: .notTrusted))
        #expect(harness.snapshot.guidance.contains(guidance))
        harness.advance(100)
        #expect(harness.synthesizer.refused.count == 1)

        // The polled permission confirms the revocation: no second cleanup.
        harness.coordinator.refreshPermissions()
        #expect(harness.newCalls.count == 2)

        // Granted again: the deflected puck resumes scrolling.
        harness.synthesizer.isRevoked = false
        harness.permissions.accessibilityTrusted = true
        harness.coordinator.refreshPermissions()
        #expect(!harness.snapshot.isAccessibilityBlocked)
        #expect(harness.snapshot.guidance.isEmpty)
        harness.advance(10)
        #expect(harness.newCalls.suffix(1) == [.scroll(0, 1, .pixel)])
    }

    @Test("Revocation seen by the permission check releases holds exactly; held buttons stay inert")
    func permissionCheck() {
        let harness = Harness()
        harness.start()
        harness.send([.button1])
        harness.send([.button1, .button4])
        #expect(harness.newCalls == [keyDown(Keys.a), keyTap(Keys.e)])

        harness.synthesizer.isRevoked = true
        harness.permissions.accessibilityTrusted = false
        harness.coordinator.refreshPermissions()
        #expect(harness.newCalls == [keyDown(Keys.a), keyTap(Keys.e), keyUp(Keys.a), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.snapshot.isAccessibilityBlocked)
        #expect(harness.synthesizer.fake.tracker.isIdle)

        // Restored while button 1 is still held: it stays inert until released.
        harness.synthesizer.isRevoked = false
        harness.permissions.accessibilityTrusted = true
        harness.coordinator.refreshPermissions()
        harness.mark()
        harness.send([.button1])
        #expect(harness.newCalls.isEmpty)
        harness.send()
        harness.send([.button1])
        #expect(harness.newCalls == [keyDown(Keys.a)])
    }
}

// MARK: - Settings, pause, stop

@Suite("RuntimeCoordinator: settings, pause, and stop")
@MainActor
struct RuntimeCoordinatorSettingsTests {
    @Test("updateSettings applies LED policy and blink timing live")
    func ledSettings() throws {
        let harness = Harness()
        harness.start()
        var settings = harness.coordinator.settings
        settings.ledSettings.policy = .alwaysOff
        harness.coordinator.updateSettings(settings)
        #expect(harness.connection.ledWrites.last == LEDStateReport.allOff.bytes)

        settings.ledSettings.policy = .mappedIndicators
        settings.ledSettings.blinkOnMilliseconds = 100
        settings.ledSettings.blinkOffMilliseconds = 1_000
        let writes = harness.connection.setReports.count
        harness.coordinator.updateSettings(settings)
        let newWrites = Array(harness.connection.setReports.dropFirst(writes))
        #expect(newWrites == [settings.ledSettings.blinkTimingReport.bytes, harness.engine.leds.bytes])
        #expect(harness.snapshot.appliedBlinkTiming == settings.ledSettings.blinkTimingReport)
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs) == Array(repeating: .solid, count: 6) + [.off])
    }

    @Test("updateSettings: hidOpenMode reopens the controller; globalTuning keeps holds; recButtonMode releases them")
    func modeAndTuning() {
        let harness = Harness()
        harness.start()
        harness.send([.button1])
        var settings = harness.coordinator.settings

        settings.globalTuning.xyDiscreteEngage = 300
        harness.coordinator.updateSettings(settings)
        #expect(harness.engine.globalTuning.xyDiscreteEngage == 300)
        #expect(harness.newCalls == [keyDown(Keys.a)])

        settings.recButtonMode = .regularButton
        harness.coordinator.updateSettings(settings)
        #expect(harness.engine.recButtonMode == .regularButton)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a), .releaseAll])

        settings.hidOpenMode = .seize
        harness.coordinator.updateSettings(settings)
        #expect(harness.transport.openCalls.map(\.mode) == [.shared, .seize])
        #expect(harness.transport.connections.first?.closeCount == 1)
        #expect(harness.connection.mode == .seize)
        #expect(harness.connection.getReportCount == 1)
        #expect(harness.snapshot.openMode == .seize)
        #expect(harness.snapshot.isConnected)
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }

    @Test("setPaused releases holds and turns button LEDs off; resuming restores them")
    func pause() {
        let harness = Harness()
        harness.start()
        let mapped = harness.engine.leds
        harness.send([.button1])
        harness.send([.button1, .button3])
        #expect(harness.coordinator.macroRunner.isRunning)

        harness.mark()
        harness.coordinator.setPaused(true)
        #expect(harness.snapshot.isPaused)
        #expect(harness.newCalls == [keyUp(Keys.a), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.connection.ledWrites.last == LEDStateReport.allOff.bytes)
        harness.send()
        harness.send([.button6])
        harness.advance(500)
        #expect(harness.newCalls == [keyUp(Keys.a), .releaseAll])

        harness.coordinator.togglePaused()
        #expect(!harness.snapshot.isPaused)
        #expect(harness.connection.ledWrites.last == mapped.bytes)
        harness.mark()
        harness.send()
        harness.send([.button6])
        #expect(harness.newCalls == [.mouseClick(.left, 1)])
    }

    @Test(
        "stop() releases everything, turns the LEDs off, closes the controller, and is idempotent",
        arguments: [true, false])
    func stop(_ turnOff: Bool) {
        var settings = AppSettings()
        settings.ledSettings.turnOffLEDsOnQuitOrSleep = turnOff
        let harness = Harness(settings: settings, initialReport: RuntimeFixtures.frame(position: .position2))
        harness.start()
        harness.send(x: 511, [.button4], position: .position2)
        #expect(harness.coordinator.ticker.isRunning)
        let connection = harness.connection

        harness.mark()
        harness.coordinator.stop()
        #expect(harness.newCalls == [.mouseUp(.left), .releaseAll])
        #expect(connection.closeCount == 1)
        #expect((connection.ledWrites.last == LEDStateReport.allOff.bytes) == turnOff)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.synthesizer.fake.tracker.isIdle)

        let final = harness.snapshot
        #expect(!final.isRunning)
        #expect(final.connectionState == .stopped)
        #expect(final.rawPuck == .zero)
        #expect(final.pressedButtons.isEmpty)
        #expect(!final.continuousAxes.isActive)
        #expect(final.continuousAxes.heldMouseButton == nil)
        #expect(final.activeMacroButtons.isEmpty)
        #expect(harness.snapshots.last == final)

        let published = harness.snapshots.count
        let writes = connection.setReports.count
        harness.coordinator.stop()
        #expect(harness.snapshots.count == published)
        #expect(connection.setReports.count == writes)
        #expect(harness.newCalls == [.mouseUp(.left), .releaseAll])

        // Restartable.
        harness.coordinator.start()
        #expect(harness.snapshot.isRunning)
        #expect(harness.snapshot.isConnected)
    }

    @Test("Permission actions go through the monitor (fake hooks only)")
    func permissionActions() {
        let harness = Harness()
        harness.coordinator.requestInputMonitoring()
        harness.coordinator.requestAccessibility()
        #expect(harness.coordinator.openInputMonitoringSettings())
        #expect(harness.coordinator.openAccessibilitySettings())
        #expect(harness.permissions.inputMonitoringRequests == 1)
        #expect(harness.permissions.accessibilityRequests == 1)
        #expect(harness.permissions.openedURLs.count == 2)
        #expect(harness.snapshot.permissions == PermissionsSnapshot(inputMonitoring: .granted, accessibility: .trusted))
    }
}

// MARK: - Snapshot publishing

@Suite("RuntimeCoordinator: snapshot publishing")
@MainActor
struct RuntimeCoordinatorSnapshotTests {
    @Test("Snapshots are deduplicated and never published twice in a row")
    func deduplicated() {
        let harness = Harness()
        harness.start()
        harness.send()
        harness.send()
        harness.coordinator.setPaused(false)
        harness.coordinator.refreshPermissions()
        for (previous, next) in zip(harness.snapshots, harness.snapshots.dropFirst()) {
            #expect(previous != next)
        }
        #expect(harness.snapshots.last == harness.snapshot)
    }

    @Test("onSnapshotChange may stop the runtime re-entrantly")
    func reentrantStop() {
        let harness = Harness()
        var observed: [RuntimeSnapshot] = []
        harness.coordinator.onSnapshotChange = { [coordinator = harness.coordinator] snapshot in
            observed.append(snapshot)
            if snapshot.isConnected {
                coordinator.stop()
            }
        }
        harness.coordinator.start()
        #expect(!harness.snapshot.isRunning)
        #expect(harness.snapshot.connectionState == .stopped)
        #expect(observed.last == harness.snapshot)
        #expect(harness.transport.lastConnection?.closeCount == 1)
        #expect(harness.scheduler.pendingCount == 0)
    }

    @Test("onSnapshotChange may pause re-entrantly while a hold is active")
    func reentrantPause() {
        let harness = Harness()
        harness.start()
        harness.coordinator.onSnapshotChange = { [coordinator = harness.coordinator] snapshot in
            if snapshot.pressedButtons.contains(.button1) {
                coordinator.setPaused(true)
            }
        }
        harness.send([.button1])
        #expect(harness.snapshot.isPaused)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a), .releaseAll])
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }
}

// MARK: - Accessibility state machine

@Suite("RuntimeCoordinator: Accessibility state machine")
@MainActor
struct RuntimeCoordinatorAccessibilityStateTests {
    @Test("Transient revocation seen only by a tick: re-granted before any poll, refreshPermissions() resumes")
    func transientRevocation() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position3))
        harness.start()
        harness.send(y: -512, position: .position3)
        harness.advance(10)
        #expect(harness.newCalls == [.scroll(0, 1, .pixel)])

        // Revoked between two polls: only the tick notices; the monitored permission never changes.
        harness.setSynthesisRevoked(true)
        harness.advance(10)
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(!harness.coordinator.ticker.isRunning)
        #expect(harness.snapshot.permissions.accessibility == .trusted)

        // Re-granted before the next poll: the monitor still reports `.trusted` (no `onChange`), and the
        // explicit refresh reconciles from the live status.
        harness.setSynthesisRevoked(false)
        let published = harness.snapshots.count
        harness.coordinator.refreshPermissions()
        #expect(!harness.coordinator.isAccessibilityBlocked)
        #expect(!harness.snapshot.isAccessibilityBlocked)
        #expect(harness.snapshot.guidance.isEmpty)
        #expect(harness.coordinator.ticker.isRunning)
        #expect(harness.snapshots.count > published)
        harness.mark()
        harness.advance(20)
        #expect(harness.newCalls == [.scroll(0, 1, .pixel), .scroll(0, 1, .pixel)])
        #expect(harness.synthesizer.refused == [.scroll(0, 1, .pixel)])
    }

    @Test("stop() + start() (or a refresh before start()) while Accessibility stays denied keeps output blocked")
    func restartWhileDenied() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(y: -512, position: .position3))
        harness.setAccessibilityRevoked(true)
        // Before start(): the refresh only records the permission.
        harness.coordinator.refreshPermissions()
        #expect(!harness.coordinator.isAccessibilityBlocked)
        harness.start()
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(harness.snapshot.isConnected)
        #expect(harness.snapshot.isAccessibilityBlocked)
        #expect(!harness.coordinator.ticker.isRunning)
        #expect(harness.scheduler.pendingCount == 0)

        harness.coordinator.stop()
        #expect(!harness.coordinator.isAccessibilityBlocked)
        harness.coordinator.start()
        harness.mark()
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(harness.snapshot.isAccessibilityBlocked)
        #expect(!harness.snapshot.guidance.isEmpty)
        #expect(!harness.coordinator.ticker.isRunning)
        harness.coordinator.refreshPermissions()
        harness.send(y: -512, [.button6], position: .position3)
        harness.advance(200)
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(harness.newCalls.isEmpty)
        #expect(harness.synthesizer.refused.isEmpty)

        // Granted: the still-deflected puck scrolls again.
        harness.setAccessibilityRevoked(false)
        harness.coordinator.refreshPermissions()
        #expect(!harness.coordinator.isAccessibilityBlocked)
        harness.advance(10)
        #expect(harness.newCalls.suffix(1) == [.scroll(0, 1, .pixel)])
    }

    @Test("Revocation during a continuous holdMouseButton drag: nothing is re-pressed; re-grant restores the drag")
    func dragRevocation() throws {
        let (output, poster, access) = makeSynthesizer()
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position2), output: output)
        harness.start()
        harness.send(x: 511, y: 511, position: .position2)
        harness.advance(40)
        #expect(output.tracker.dragButton == .left)
        let events = poster.take()
        #expect(events.map(\.kind).contains(.mouseDown(.left, clickState: 1)))
        #expect(events.last?.kind == .mouseDragged(.left, deltaX: 1, deltaY: 1))

        // Revoked: the refused drag runs the cleanup; the resync's re-press is not dispatched.
        access.isTrusted = false
        harness.advance(40)
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(poster.take().map(\.kind) == [.mouseUp(.left, clickState: 1)])
        #expect(output.tracker.isIdle)
        #expect(output.tracker.dragButton == nil)
        #expect(harness.snapshot.continuousAxes.heldMouseButton == nil)
        #expect(!harness.coordinator.ticker.isRunning)

        // Still deflected while blocked: no press, no motion.
        harness.send(x: 400, y: 511, position: .position2)
        harness.send(x: 511, y: 511, position: .position2)
        harness.advance(100)
        #expect(poster.take().isEmpty)
        #expect(output.tracker.isIdle)
        #expect(harness.snapshot.continuousAxes.heldMouseButton == nil)

        // Re-granted between polls: the resync presses the button again and dragging resumes.
        access.isTrusted = true
        harness.coordinator.refreshPermissions()
        #expect(!harness.coordinator.isAccessibilityBlocked)
        #expect(output.tracker.dragButton == .left)
        #expect(harness.snapshot.continuousAxes.heldMouseButton == .left)
        harness.advance(40)
        let resumed = poster.take().map(\.kind)
        #expect(resumed.first == .mouseDown(.left, clickState: 1))
        #expect(resumed.last == .mouseDragged(.left, deltaX: 1, deltaY: 1))
        #expect(!resumed.contains { if case .mouseMoved = $0 { true } else { false } })

        harness.send(position: .position2)
        #expect(poster.take().map(\.kind) == [.mouseUp(.left, clickState: 1)])
        #expect(output.tracker.isIdle)
    }

    @Test("A press after a re-grant resumes before the next poll and refreshes the monitored permission")
    func pressProbe() {
        let harness = Harness()
        harness.start()
        harness.setAccessibilityRevoked(true)
        harness.coordinator.refreshPermissions()
        #expect(harness.snapshot.permissions.accessibility == .notTrusted)
        harness.mark()
        harness.send([.button6])
        harness.send()
        #expect(harness.newCalls.isEmpty)
        #expect(harness.synthesizer.refused.isEmpty)

        // Re-granted, no poll yet: the next press notices, clears the guidance, and stays inert itself.
        harness.setAccessibilityRevoked(false)
        harness.send([.button6])
        #expect(!harness.coordinator.isAccessibilityBlocked)
        #expect(harness.snapshot.permissions.accessibility == .trusted)
        #expect(!harness.snapshot.isAccessibilityBlocked)
        #expect(harness.snapshot.guidance.isEmpty)
        #expect(harness.newCalls == [.releaseAll])
        harness.send()
        harness.send([.button6])
        #expect(harness.newCalls == [.releaseAll, .mouseClick(.left, 1)])
    }

    @Test("A macro step refused after a delay cleans up the other holds at once, not at the next poll")
    func macroDelayRevocation() {
        let harness = Harness()
        harness.start()
        harness.send([.button1])
        harness.send([.button1, .button2])
        #expect(harness.newCalls == [keyDown(Keys.a), keyTap(Keys.d)])

        harness.setSynthesisRevoked(true)
        harness.advance(100)
        #expect(harness.synthesizer.refused == [keyTap(Keys.d)])
        #expect(harness.newCalls == [keyDown(Keys.a), keyTap(Keys.d), keyUp(Keys.a), .releaseAll])
        #expect(harness.coordinator.isAccessibilityBlocked)
        #expect(harness.synthesizer.fake.tracker.isIdle)
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.snapshot.activeMacroButtons.isEmpty)
        #expect(harness.scheduler.pendingCount == 0)
    }
}

// MARK: - LED seeding and LED writes at boundaries

@Suite("RuntimeCoordinator: LED seeding and boundary writes")
@MainActor
struct RuntimeCoordinatorLEDTests {
    @Test("The desired LEDs show the active profile before start() and while waiting for the controller")
    func waitingLEDs() {
        let harness = Harness(attached: false)
        #expect(harness.snapshot.desiredLEDs == harness.engine.leds)
        #expect(harness.snapshot.desiredLEDs != .allOff)
        harness.start()
        #expect(harness.snapshot.connectionState == .waitingForDevice)
        #expect(harness.snapshot.desiredLEDs == harness.engine.leds)
        #expect(harness.snapshot.appliedLEDs == nil)
    }

    @Test("A failed initial GetReport still writes the profile's LEDs, also after stop() and a restart")
    func getReportFails() {
        var settings = AppSettings()
        settings.ledSettings.turnOffLEDsOnQuitOrSleep = true
        let harness = Harness(settings: settings)
        harness.transport.configureConnection = { $0.getReportResult = .failure(.connectionClosed) }
        harness.start()
        #expect(harness.snapshot.isConnected)
        #expect(harness.connection.getReportCount == 1)
        #expect(harness.connection.ledWrites == [harness.engine.leds.bytes])
        #expect(harness.snapshot.appliedLEDs == harness.engine.leds)

        harness.coordinator.stop()
        #expect(harness.connection.ledWrites.last == LEDStateReport.allOff.bytes)
        harness.coordinator.start()
        #expect(harness.connection.ledWrites == [harness.engine.leds.bytes])
        #expect(harness.snapshot.appliedLEDs == harness.engine.leds)
    }

    @Test("Sleep and stop() with turnOffLEDsOnQuitOrSleep write only allOff (no base-layer flash first)")
    func noIntermediateWrite() {
        var settings = AppSettings()
        settings.ledSettings.turnOffLEDsOnQuitOrSleep = true
        let harness = Harness(settings: settings)
        harness.start()
        let mapped = harness.engine.leds
        // A running macro blinks its LED, so the boundary's own LED state differs from what is shown.
        harness.send([.button1])
        harness.send([.button1, .button3])
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[2] == .fastBlink)

        var writes = harness.connection.ledWrites.count
        harness.postSleep()
        #expect(Array(harness.connection.ledWrites.dropFirst(writes)) == [LEDStateReport.allOff.bytes])
        #expect(harness.newCalls.suffix(2) == [keyUp(Keys.a), .releaseAll])
        #expect(harness.snapshot.desiredLEDs == mapped)

        harness.postWake()
        #expect(harness.connection.ledWrites.last == mapped.bytes)
        harness.send([.button3])
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs)[2] == .fastBlink)

        writes = harness.connection.ledWrites.count
        let connection = harness.connection
        harness.coordinator.stop()
        #expect(Array(connection.ledWrites.dropFirst(writes)) == [LEDStateReport.allOff.bytes])
        #expect(harness.synthesizer.fake.tracker.isIdle)
        #expect(!harness.coordinator.macroRunner.isRunning)
    }

    @Test("startBlinkTest blinks all 7 LEDs with firmware-valid value 2, supports restart, and restores engine LEDs")
    func blinkTestLifecycle() {
        let harness = Harness()
        // Ignored before start().
        #expect(!harness.coordinator.startBlinkTest(duration: .seconds(3)))
        #expect(!harness.snapshot.isBlinkTestActive)

        harness.start()
        let normalLEDs = harness.engine.leds
        // Zero/negative duration is refused.
        #expect(!harness.coordinator.startBlinkTest(duration: .zero))
        #expect(!harness.coordinator.startBlinkTest(duration: .milliseconds(-50)))
        #expect(!harness.snapshot.isBlinkTestActive)

        #expect(harness.coordinator.startBlinkTest(duration: .milliseconds(3_000)))
        #expect(harness.coordinator.isBlinkTestActive)
        #expect(harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == RuntimeCoordinator.blinkTestLEDState)
        #expect(RuntimeFixtures.modes(harness.snapshot.appliedLEDs) == Array(repeating: .fastBlink, count: 7))
        #expect(!(harness.snapshot.appliedLEDs?.containsFirmwareRejectedValue ?? true))

        // Adjusting blink timing while testing writes Feature Report ID 2 without dropping the blink test.
        var updated = harness.coordinator.settings
        updated.ledSettings.blinkOnMilliseconds = 150
        updated.ledSettings.blinkOffMilliseconds = 600
        let writesBefore = harness.connection.setReports.count
        harness.coordinator.updateSettings(updated)
        #expect(
            Array(harness.connection.setReports.dropFirst(writesBefore)) == [
                updated.ledSettings.blinkTimingReport.bytes
            ])
        #expect(harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == RuntimeCoordinator.blinkTestLEDState)

        // Restarting extends the deadline cleanly; old timer is ignored.
        harness.advance(2_000)
        #expect(harness.snapshot.isBlinkTestActive)
        #expect(harness.coordinator.startBlinkTest(duration: .milliseconds(3_000)))
        harness.advance(2_000)
        #expect(harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == RuntimeCoordinator.blinkTestLEDState)

        // Expiring restores the normal engine LEDs and leaves no timer pending.
        harness.advance(1_000)
        #expect(!harness.coordinator.isBlinkTestActive)
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == normalLEDs)
        #expect(harness.connection.ledWrites.last == normalLEDs.bytes)
        #expect(harness.scheduler.pendingCount == 0)
    }

    @Test("stopBlinkTest, pause, unplug, sleep, and stop() cancel an active blink test cleanly")
    func blinkTestCancellation() {
        var settings = AppSettings()
        settings.ledSettings.turnOffLEDsOnQuitOrSleep = true
        let harness = Harness(settings: settings)
        harness.start()
        let normalLEDs = harness.engine.leds

        // Manual stop restores engine LEDs.
        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.coordinator.stopBlinkTest()
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == normalLEDs)
        #expect(harness.scheduler.pendingCount == 0)

        // Pause cancels the blink test and turns LEDs off; cannot start while paused.
        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.coordinator.setPaused(true)
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == .allOff)
        #expect(!harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.coordinator.setPaused(false)

        // Unplug cancels the blink test; cannot start while disconnected.
        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.transport.remove(RuntimeFixtures.device.token)
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(harness.scheduler.pendingCount == 0)
        #expect(!harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.transport.attach(RuntimeFixtures.device)
        #expect(harness.snapshot.appliedLEDs == normalLEDs)

        // Sleep with turnOffLEDsOnQuitOrSleep writes only allOff (no base-layer flash) and wake restores normal LEDs.
        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        var writes = harness.connection.ledWrites.count
        harness.postSleep()
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(Array(harness.connection.ledWrites.dropFirst(writes)) == [LEDStateReport.allOff.bytes])
        #expect(!harness.coordinator.startBlinkTest(duration: .seconds(3)))
        harness.postWake()
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(harness.snapshot.appliedLEDs == normalLEDs)

        // stop() with turnOffLEDsOnQuitOrSleep writes only allOff and leaves no pending timer.
        #expect(harness.coordinator.startBlinkTest(duration: .seconds(3)))
        writes = harness.connection.ledWrites.count
        let connection = harness.connection
        harness.coordinator.stop()
        #expect(!harness.snapshot.isBlinkTestActive)
        #expect(Array(connection.ledWrites.dropFirst(writes)) == [LEDStateReport.allOff.bytes])
        #expect(harness.scheduler.pendingCount == 0)
    }
}

// MARK: - Captured frames, switch boundaries, and lifetime

/// Literal frames captured from the real controller (`docs/mssc-hardware-reference.md` Section 6 and
/// `CapturedHardwareFixturesTests.swift` in `SWSCKitTests`).
private enum CapturedFrames {
    static let center: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30]
    static let button1: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x01, 0x30]
    static let xLeft: [UInt8] = [0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x30]
    /// `Shift 3` pressed with the incidental thumb nudge (`X = -242`).
    static let shift3Nudge: [UInt8] = [0x01, 0x0E, 0x03, 0x00, 0x00, 0x00, 0x34]
    /// The profile switch is inverted on the wire: raw `3`, `2`, `1` are physical positions 1, 2, 3.
    static let position1: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x30]
    static let position2: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20]
    static let position3: [UInt8] = [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10]
}

@Suite("RuntimeCoordinator: captured frames, switch boundaries, and lifetime")
@MainActor
struct RuntimeCoordinatorEndToEndTests {
    private static let p1s3 = LayerKey(position: .position1, shiftMask: .shift3)

    /// Position 1: `button1` holds `A`, puck left taps `D`. Shift 3: `button1` holds `S`, puck left taps `Q`.
    /// Position 2: `button1` holds `G`. Position 3: `button1` holds `E`.
    private static let replayProfile = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-0000000000C3"),
        name: "Replay",
        layers: [
            RuntimeFixtures.p1s0: Layer(
                buttons: [.button1: ButtonBinding(action: .keyHold(Keys.a))],
                axesOverride: AxisConfig(
                    xy: .discreteDirections(left: .keyTap(Keys.d), right: nil, forward: nil, back: nil))
            ),
            p1s3: Layer(
                buttons: [.button1: ButtonBinding(action: .keyHold(Keys.s))],
                axesOverride: AxisConfig(
                    xy: .discreteDirections(left: .keyTap(Keys.q), right: nil, forward: nil, back: nil))
            ),
            RuntimeFixtures.p2s0: Layer(buttons: [.button1: ButtonBinding(action: .keyHold(Keys.g))]),
            RuntimeFixtures.p3s0: Layer(buttons: [.button1: ButtonBinding(action: .keyHold(Keys.e))]),
        ]
    )

    @Test("Replaying literal captured frames: buttons, the Shift 3 thumb nudge, puck left, and the inverted switch")
    func capturedReplay() {
        let harness = Harness(profiles: [Self.replayProfile], initialReport: CapturedFrames.center)
        harness.start()
        #expect(harness.snapshot.profileSwitchPosition == .position1)

        harness.send(bytes: CapturedFrames.button1)
        harness.send(bytes: CapturedFrames.center)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a)])

        // The Shift 3 press nudges X to -242: the layer changes, but the nudge stays under the default
        // discrete engage threshold, so puck left (`Q` in this layer) does not fire.
        harness.send(bytes: CapturedFrames.shift3Nudge)
        #expect(harness.snapshot.activeLayer == Self.p1s3)
        #expect(harness.snapshot.shiftMask == .shift3)
        #expect(harness.snapshot.rawPuck == RawPuckValues(x: -242, y: 0, rz: 0))
        #expect(harness.snapshot.engagedDirections.isEmpty)
        harness.send(bytes: CapturedFrames.center)
        harness.advance(30)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p1s0)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a)])

        // Full puck left engages the direction in the base layer.
        harness.send(bytes: CapturedFrames.xLeft)
        harness.send(bytes: CapturedFrames.center)
        #expect(harness.newCalls == [keyDown(Keys.a), keyUp(Keys.a), keyTap(Keys.d)])

        // Raw 2, 1, 3 on the wire are physical positions 2, 3, 1, each with its own LEDs and bindings.
        harness.mark()
        harness.send(bytes: CapturedFrames.position2)
        #expect(harness.snapshot.profileSwitchPosition == .position2)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p2s0)
        harness.send(bytes: CapturedFrames.position3)
        #expect(harness.snapshot.profileSwitchPosition == .position3)
        #expect(harness.snapshot.activeLayer == RuntimeFixtures.p3s0)
        harness.send(bytes: CapturedFrames.position1)
        #expect(harness.snapshot.profileSwitchPosition == .position1)
        #expect(harness.newCalls == [.releaseAll, .releaseAll, .releaseAll])
        #expect(harness.connection.ledWrites.last == harness.engine.leds.bytes)
        harness.send(bytes: CapturedFrames.button1)
        harness.send(bytes: CapturedFrames.center)
        #expect(harness.newCalls.suffix(2) == [keyDown(Keys.a), keyUp(Keys.a)])
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }

    @Test("A physical profile switch move releases holds, cancels macros, and restarts the ticker remainders")
    func physicalSwitchMove() {
        let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position1))
        harness.start()
        // Position 1: hold A and run the repeatWhileHeld macro.
        harness.send([.button1])
        harness.send([.button1, .button3])
        #expect(harness.coordinator.macroRunner.isRunning)
        harness.mark()
        harness.send([.button1, .button3], position: .position2)
        #expect(harness.newCalls == [keyUp(Keys.a), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.snapshot.activeMacroButtons.isEmpty)
        #expect(harness.synthesizer.fake.tracker.isIdle)
        harness.advance(200)
        #expect(harness.newCalls == [keyUp(Keys.a), .releaseAll])
        harness.send(position: .position2)

        // Position 2: drag for 30 ms, leaving a 0.75-point remainder on each axis.
        harness.send(x: 511, y: 511, position: .position2)
        harness.send(x: 511, y: 511, [.button4], position: .position2)
        harness.send(x: 511, y: 511, position: .position2)
        harness.advance(30)
        #expect(harness.coordinator.macroRunner.isRunning)
        harness.mark()
        // Position 3 with the puck still deflected: the drag button is released, the toggle macro is
        // cancelled, and scrolling starts fresh.
        harness.send(x: 511, y: 511, position: .position3)
        #expect(harness.newCalls == [.mouseUp(.left), .releaseAll])
        #expect(!harness.coordinator.macroRunner.isRunning)
        #expect(harness.synthesizer.fake.tracker.isIdle)
        harness.advance(10)
        #expect(harness.newCalls.suffix(1) == [.scroll(1, -1, .pixel)])

        // Back to position 2: the old 0.75 remainder is gone, so the first move needs four full ticks.
        harness.mark()
        harness.send(x: 511, y: 511, position: .position2)
        #expect(harness.newCalls == [.releaseAll, .mouseDown(.left)])
        harness.advance(30)
        #expect(harness.newCalls == [.releaseAll, .mouseDown(.left)])
        harness.advance(10)
        #expect(harness.newCalls.suffix(1) == [.moveMouse(1, 1)])
        harness.coordinator.stop()
        #expect(harness.synthesizer.fake.tracker.isIdle)
    }

    @Test("A stopped coordinator and its components are released (no retain cycle)")
    func noLeak() {
        weak var weakCoordinator: RuntimeCoordinator?
        weak var weakTicker: ContinuousAxisTicker?
        weak var weakRunner: MacroRunner?
        weak var weakSession: DeviceSessionManager?
        do {
            let harness = Harness(initialReport: RuntimeFixtures.frame(position: .position2))
            harness.start()
            harness.send(x: 511, [.button4], position: .position2)
            harness.advance(20)
            harness.coordinator.stop()
            weakCoordinator = harness.coordinator
            weakTicker = harness.coordinator.ticker
            weakRunner = harness.coordinator.macroRunner
            weakSession = harness.coordinator.session
        }
        #expect(weakCoordinator == nil)
        #expect(weakTicker == nil)
        #expect(weakRunner == nil)
        #expect(weakSession == nil)
    }
}

// MARK: - ContinuousAxisTicker

/// Extra time added to the ticker's clock, simulating a stalled main thread.
@MainActor
private final class StallOffset {
    var offset = Duration.zero
}

@Suite("ContinuousAxisTicker")
@MainActor
struct ContinuousAxisTickerTests {
    private static let config = ContinuousAxisTicker.Configuration(
        tickInterval: .milliseconds(10), baseMousePointsPerSecond: 100, baseScrollPixelsPerSecond: 100
    )

    private func makeTicker(
        _ configuration: ContinuousAxisTicker.Configuration = Self.config
    ) -> (ContinuousAxisTicker, RevocableSynthesizer, ManualMacroScheduler) {
        let synthesizer = RevocableSynthesizer()
        let scheduler = ManualMacroScheduler()
        let origin = ContinuousClock.now
        let ticker = ContinuousAxisTicker(
            synthesizer: synthesizer, scheduler: scheduler, configuration: configuration,
            now: { origin + scheduler.now }
        )
        return (ticker, synthesizer, scheduler)
    }

    private func mouse(_ x: Double, _ y: Double, speed: Double = 1) -> ContinuousAxesSnapshot {
        ContinuousAxesSnapshot(
            mouse: ContinuousMouseOutput(velocityX: x, velocityY: y, speed: speed, holdMouseButton: nil))
    }

    @Test("Defaults: ~60 Hz, 900 points/s and pixels/s; intervals are clamped to 1 ms")
    func configuration() {
        let defaults = ContinuousAxisTicker.Configuration.default
        #expect(defaults.tickInterval == .nanoseconds(16_666_667))
        #expect(defaults.baseMousePointsPerSecond == 900)
        #expect(defaults.baseScrollPixelsPerSecond == 900)
        #expect(ContinuousAxisTicker.Configuration(tickInterval: .microseconds(10)).tickInterval == .milliseconds(1))
        #expect(ContinuousAxisTicker.Configuration(baseMousePointsPerSecond: -.infinity).baseMousePointsPerSecond == 0)
    }

    @Test("Demand only: no tick while idle; going idle or stop() cancels the pending tick immediately")
    func demandOnly() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        ticker.update(.idle)
        #expect(scheduler.pendingCount == 0)
        ticker.update(mouse(0, 0))
        #expect(scheduler.pendingCount == 0)
        ticker.update(mouse(1, 0))
        #expect(scheduler.pendingCount == 1)
        ticker.update(mouse(1, 0))
        #expect(scheduler.pendingCount == 1)
        scheduler.advance(milliseconds: 20)
        #expect(synthesizer.calls == [.moveMouse(1, 0), .moveMouse(1, 0)])
        ticker.update(.idle)
        #expect(scheduler.pendingCount == 0)
        #expect(!ticker.isRunning)
        ticker.update(mouse(0, -1))
        ticker.stop()
        #expect(scheduler.pendingCount == 0)
        #expect(ticker.axes == .idle)
        scheduler.advance(milliseconds: 100)
        #expect(synthesizer.calls.count == 2)
    }

    @Test("Fractions accumulate per axis; reversing or zeroing an axis clears only its remainder")
    func remainders() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        // 0.4 point per tick on X, 0.3 on Y (down).
        ticker.update(mouse(0.4, 0.3))
        scheduler.advance(milliseconds: 30)
        #expect(synthesizer.calls == [.moveMouse(1, 0)])
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls == [.moveMouse(1, 0), .moveMouse(0, 1)])
        // X rest is 0.6, Y rest is 0.2. Reversing X drops its rest (no -1 after two ticks); Y keeps its rest.
        ticker.update(mouse(-0.4, 0.3))
        scheduler.advance(milliseconds: 20)
        #expect(synthesizer.calls.count == 2)
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls.suffix(1) == [.moveMouse(-1, 1)])
        // X rest is -0.2, Y rest is 0.1. Zeroing Y clears its rest even though X keeps the ticker running,
        // so Y needs four more ticks (not three) to reach a whole point.
        ticker.update(mouse(-0.4, 0))
        ticker.update(mouse(-0.4, 0.3))
        scheduler.advance(milliseconds: 30)
        #expect(synthesizer.calls.suffix(1) == [.moveMouse(-1, 0)])
        #expect(synthesizer.calls.count == 4)
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls.suffix(1) == [.moveMouse(0, 1)])
    }

    @Test("Scroll directions: forward scrolls up, right scrolls right; X/Y and Rz scroll are summed in pixels")
    func scrollDirections() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        ticker.update(
            ContinuousAxesSnapshot(
                xyScroll: ContinuousScrollOutput(velocityX: 1, velocityY: -1, speed: 2),
                rzScroll: ContinuousScrollOutput(velocityX: 0, velocityY: -1, speed: 1)
            ))
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls == [.scroll(2, 3, .pixel)])
    }

    @Test("A stalled tick is capped at maximumTickElapsed")
    func stallCap() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        #expect(ticker.maximumTickElapsed == .milliseconds(100))
        let origin = ContinuousClock.now
        let stall = StallOffset()
        let stalled = ContinuousAxisTicker(
            synthesizer: synthesizer, scheduler: scheduler, configuration: Self.config,
            now: { origin + scheduler.now + stall.offset }
        )
        stalled.update(mouse(1, 0))
        stall.offset = .seconds(5)
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls == [.moveMouse(10, 0)])
        stalled.stop()
        ticker.stop()
    }

    @Test("A refused move calls onAccessibilityNotTrusted; stopping from the callback ends ticking")
    func notTrusted() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        var callbacks = 0
        ticker.onAccessibilityNotTrusted = { [unowned ticker] in
            callbacks += 1
            ticker.stop()
        }
        synthesizer.isRevoked = true
        ticker.update(
            ContinuousAxesSnapshot(
                mouse: ContinuousMouseOutput(velocityX: 1, velocityY: 0, speed: 1, holdMouseButton: nil),
                xyScroll: ContinuousScrollOutput(velocityX: 1, velocityY: 0, speed: 1)
            ))
        scheduler.advance(milliseconds: 100)
        #expect(callbacks == 1)
        #expect(synthesizer.refused == [.moveMouse(1, 0)])
        #expect(scheduler.pendingCount == 0)
    }

    @Test("A zero net rate stays idle: speed 0, a zero base rate, or X/Y and Rz scroll that cancel out")
    func zeroNetRate() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        ticker.update(mouse(1, 1, speed: 0))
        #expect(scheduler.pendingCount == 0)
        ticker.update(
            ContinuousAxesSnapshot(
                xyScroll: ContinuousScrollOutput(velocityX: 0, velocityY: 1, speed: 1),
                rzScroll: ContinuousScrollOutput(velocityX: 0, velocityY: -1, speed: 1)
            ))
        #expect(ticker.axes.isActive)
        #expect(scheduler.pendingCount == 0)
        ticker.update(mouse(1, 0))
        #expect(scheduler.pendingCount == 1)
        ticker.update(mouse(1, 0, speed: 0))
        #expect(scheduler.pendingCount == 0)
        #expect(!ticker.isRunning)

        let (noMouse, noMouseSynthesizer, noMouseScheduler) = makeTicker(
            ContinuousAxisTicker.Configuration(
                tickInterval: .milliseconds(10), baseMousePointsPerSecond: 0, baseScrollPixelsPerSecond: 100
            ))
        noMouse.update(mouse(1, 1))
        #expect(noMouseScheduler.pendingCount == 0)
        noMouseScheduler.advance(milliseconds: 100)
        scheduler.advance(milliseconds: 100)
        #expect(synthesizer.calls.isEmpty)
        #expect(noMouseSynthesizer.calls.isEmpty)
    }

    @Test("update(_:) from onAccessibilityNotTrusted drops the rest of that tick (no scroll with stale rates)")
    func reentrantUpdate() {
        let (ticker, synthesizer, scheduler) = makeTicker()
        var callbacks = 0
        ticker.onAccessibilityNotTrusted = { [unowned ticker] in
            callbacks += 1
            synthesizer.isRevoked = false
            ticker.update(
                ContinuousAxesSnapshot(xyScroll: ContinuousScrollOutput(velocityX: -1, velocityY: 0, speed: 1)))
        }
        synthesizer.isRevoked = true
        ticker.update(
            ContinuousAxesSnapshot(
                mouse: ContinuousMouseOutput(velocityX: 1, velocityY: 0, speed: 1, holdMouseButton: nil),
                xyScroll: ContinuousScrollOutput(velocityX: 1, velocityY: 0, speed: 1)
            ))
        scheduler.advance(milliseconds: 10)
        #expect(callbacks == 1)
        #expect(synthesizer.refused == [.moveMouse(1, 0)])
        // The old scroll (+1) is not posted after the callback.
        #expect(synthesizer.calls.isEmpty)
        #expect(scheduler.pendingCount == 1)
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls == [.scroll(-1, 0, .pixel)])
        #expect(scheduler.pendingCount == 1)
        ticker.stop()
    }
}
