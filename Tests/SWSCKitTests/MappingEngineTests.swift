// Stage 3.3: MappingEngine, LayerResolver, and LEDPolicyEvaluator.
// Offline only: every input is a captured or synthetic Input Report; the clock is injected.

import Foundation
import Testing

@testable import SWSCKit

// MARK: - Fixtures

private enum Keys {
    static let a = KeyCombo(keyCode: 0x00)
    static let s = KeyCombo(keyCode: 0x01)
    static let d = KeyCombo(keyCode: 0x02)
    static let z = KeyCombo(keyCode: 0x06)
    static let q = KeyCombo(keyCode: 0x0C)
    static let e = KeyCombo(keyCode: 0x0E)
    static let r = KeyCombo(keyCode: 0x0F)
    static let one = KeyCombo(keyCode: 0x12)
    static let two = KeyCombo(keyCode: 0x13)
    static let j = KeyCombo(keyCode: 0x26)
    static let leftArrow = KeyCombo(keyCode: 0x7B)
    static let rightArrow = KeyCombo(keyCode: 0x7C)
}

private enum EngineFixtures {
    static let spam = MacroDefinition(
        name: "Spam", playbackMode: .repeatWhileHeld, overlapPolicy: .cancelPrevious,
        steps: [.keyTap(Keys.d), .delay(milliseconds: 50)]
    )
    static let shiftedSpam = MacroDefinition(
        name: "Shifted Spam", playbackMode: .repeatWhileHeld, overlapPolicy: .cancelPrevious,
        steps: [.keyTap(Keys.q), .delay(milliseconds: 50)]
    )
    static let toggle = MacroDefinition(
        name: "Toggle", playbackMode: .toggleRepeat, overlapPolicy: .ignoreWhileRunning,
        steps: [.keyTap(Keys.e), .delay(milliseconds: 100)]
    )

    static let p1s0 = LayerKey(position: .position1)
    static let p1s1 = LayerKey(position: .position1, shiftMask: .shift1)
    static let p1s2 = LayerKey(position: .position1, shiftMask: .shift2)
    static let p2s0 = LayerKey(position: .position2)
    static let p2s1 = LayerKey(position: .position2, shiftMask: .shift1)
    static let p3s0 = LayerKey(position: .position3)

    static let leftOnlyAxes = AxisConfig(
        xy: .discreteDirections(left: .keyHold(Keys.j), right: nil, forward: nil, back: nil),
        rz: .disabled
    )
    static let mouseAxes = AxisConfig(
        xy: .continuousMouse(speed: 2, invertX: false, invertY: true, curve: .linear, holdMouseButton: .middle),
        rz: .continuousScroll(axis: .horizontal, speed: 0.5, invert: true, curve: .quadratic)
    )
    static let scrollAxes = AxisConfig(
        xy: .continuousScroll(speed: 1.5, invertX: true, invertY: false, curve: .cubic),
        rz: .continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear)
    )

    /// Switch position `1`: every action type on the base layer, a Shift 1 layer with overrides,
    /// `.none`, `.disabled`, and a discrete axis override. Position `2`: continuous mouse. Position `3`:
    /// continuous scroll.
    static func profile(fallback: Bool = true, tuning: HardwareTuning? = nil) -> Profile {
        Profile(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000E6")!,
            name: "Engine Test",
            fallbackToBaseLayer: fallback,
            tuningOverride: tuning,
            defaultAxes: AxisConfig(
                xy: .discreteDirections(
                    left: .keyHold(Keys.leftArrow),
                    right: .keyHold(Keys.rightArrow),
                    forward: .macro(spam),
                    back: .mouseButtonHold(.middle)
                ),
                rz: .discreteDirections(counterClockwise: .keyTap(Keys.q), clockwise: .keyTap(Keys.e))
            ),
            layers: [
                p1s0: Layer(buttons: [
                    .button1: ButtonBinding(action: .keyHold(Keys.a)),
                    .button2: ButtonBinding(action: .mouseButtonHold(.right)),
                    .button3: ButtonBinding(action: .macro(spam)),
                    .button4: ButtonBinding(action: .keyTap(Keys.one)),
                    .button5: ButtonBinding(action: .mouseClick(button: .left, clickCount: 2)),
                    .button6: ButtonBinding(action: .keyTap(Keys.z)),
                    .zoomIn: ButtonBinding(action: .scrollStep(deltaX: 0, deltaY: 3)),
                    .zoomOut: ButtonBinding(action: .scrollStep(deltaX: 0, deltaY: -3)),
                    .rec: ButtonBinding(action: .keyHold(Keys.r)),
                ]),
                p1s1: Layer(
                    buttons: [
                        .button1: ButtonBinding(action: .keyHold(Keys.s)),
                        .button2: ButtonBinding(action: .mouseButtonHold(.left)),
                        .button3: ButtonBinding(action: .macro(shiftedSpam)),
                        .button4: ButtonBinding(action: .none),
                        .button6: ButtonBinding(action: .disabled),
                    ],
                    axesOverride: leftOnlyAxes
                ),
                p1s2: Layer(buttons: [.button1: ButtonBinding(action: .keyTap(Keys.two))]),
                p2s0: Layer(
                    buttons: [
                        .button1: ButtonBinding(action: .keyTap(Keys.two)),
                        .button5: ButtonBinding(action: .macro(toggle)),
                    ],
                    axesOverride: mouseAxes
                ),
                p2s1: Layer(axesOverride: leftOnlyAxes),
                p3s0: Layer(axesOverride: scrollAxes),
            ]
        )
    }

    /// Raw wire value of each printed switch position (inverted on the wire).
    static func rawSwitch(_ position: ProfileSwitchPosition) -> UInt8 {
        UInt8(4 - position.rawValue)
    }
}

/// Drives a `MappingEngine` on a fixed timeline (milliseconds from one origin).
private struct Driver {
    var engine: MappingEngine
    let origin = ContinuousClock().now

    init(_ engine: MappingEngine = MappingEngine(profile: EngineFixtures.profile())) {
        self.engine = engine
    }

    func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        origin + .milliseconds(milliseconds)
    }

    @discardableResult
    mutating func send(
        x: Int = 0, y: Int = 0, rz: Int = 0,
        _ buttons: [PhysicalButton] = [],
        position: ProfileSwitchPosition? = .position1,
        at milliseconds: Int
    ) throws -> EngineOutput {
        let mask = buttons.reduce(UInt16(0)) { $0 | $1.buttonMaskBit }
        let raw = position.map(EngineFixtures.rawSwitch) ?? 0
        let report = try InputReport(
            bytes: InputReportFixture.bytes(x: x, y: y, rz: rz, buttonMask: mask, profile: raw))
        return engine.process(report: report, at: at(milliseconds))
    }

    @discardableResult
    mutating func send(bytes: [UInt8], at milliseconds: Int) throws -> EngineOutput {
        engine.process(report: try InputReport(bytes: bytes), at: at(milliseconds))
    }

    @discardableResult
    mutating func advance(to milliseconds: Int) -> EngineOutput {
        engine.advance(to: at(milliseconds))
    }
}

private func modes(_ report: LEDStateReport) -> [LEDMode] {
    report.slotValues.map { LEDMode(wireValue: $0) ?? .off }
}

// MARK: - LayerResolver

@Suite("LayerResolver")
struct LayerResolverTests {
    @Test("Shifted layers fall back to p<N>-s0 for .none and missing entries; .disabled absorbs")
    func buttonFallback() {
        let profile = EngineFixtures.profile(fallback: true)
        let s1 = EngineFixtures.p1s1
        #expect(LayerResolver.action(for: .button1, in: s1, profile: profile) == .keyHold(Keys.s))
        #expect(LayerResolver.action(for: .button4, in: s1, profile: profile) == .keyTap(Keys.one))
        #expect(
            LayerResolver.action(for: .button5, in: s1, profile: profile) == .mouseClick(button: .left, clickCount: 2))
        #expect(LayerResolver.action(for: .button6, in: s1, profile: profile) == .disabled)
        // A shifted layer with no entry at all (p1-s7) still falls back.
        let s7 = LayerKey(position: .position1, shiftMask: [.shift1, .shift2, .shift3])
        #expect(LayerResolver.action(for: .zoomIn, in: s7, profile: profile) == .scrollStep(deltaX: 0, deltaY: 3))
        // Fallback never crosses switch positions.
        #expect(LayerResolver.action(for: .button4, in: EngineFixtures.p2s1, profile: profile) == .none)
    }

    @Test("Without fallbackToBaseLayer, unbound shifted controls stay unbound")
    func noFallback() {
        let profile = EngineFixtures.profile(fallback: false)
        let s1 = EngineFixtures.p1s1
        #expect(LayerResolver.action(for: .button1, in: s1, profile: profile) == .keyHold(Keys.s))
        #expect(LayerResolver.action(for: .button4, in: s1, profile: profile) == .none)
        #expect(LayerResolver.action(for: .button5, in: s1, profile: profile) == .none)
        #expect(LayerResolver.action(for: .button6, in: s1, profile: profile) == .disabled)
        #expect(LayerResolver.action(for: .button4, in: EngineFixtures.p1s0, profile: profile) == .keyTap(Keys.one))
    }

    @Test("Axes: layer override, then base-layer override when falling back, then defaultAxes")
    func axesFallback() {
        let withFallback = EngineFixtures.profile(fallback: true)
        let without = EngineFixtures.profile(fallback: false)
        let p2s2 = LayerKey(position: .position2, shiftMask: .shift2)
        #expect(LayerResolver.axes(for: EngineFixtures.p1s1, profile: withFallback) == EngineFixtures.leftOnlyAxes)
        #expect(LayerResolver.axes(for: EngineFixtures.p2s1, profile: without) == EngineFixtures.leftOnlyAxes)
        #expect(LayerResolver.axes(for: p2s2, profile: withFallback) == EngineFixtures.mouseAxes)
        #expect(LayerResolver.axes(for: p2s2, profile: without) == without.defaultAxes)
        #expect(LayerResolver.axes(for: EngineFixtures.p1s2, profile: withFallback) == withFallback.defaultAxes)
    }

    @Test("Discrete puck directions resolve from the active axis configuration")
    func directions() {
        let profile = EngineFixtures.profile()
        let base = EngineFixtures.p1s0
        #expect(LayerResolver.action(for: .left, in: base, profile: profile) == .keyHold(Keys.leftArrow))
        #expect(LayerResolver.action(for: .back, in: base, profile: profile) == .mouseButtonHold(.middle))
        #expect(LayerResolver.action(for: .clockwise, in: base, profile: profile) == .keyTap(Keys.e))
        #expect(LayerResolver.action(for: .left, in: EngineFixtures.p1s1, profile: profile) == .keyHold(Keys.j))
        #expect(LayerResolver.action(for: .right, in: EngineFixtures.p1s1, profile: profile) == .none)
        #expect(LayerResolver.action(for: .counterClockwise, in: EngineFixtures.p1s1, profile: profile) == .none)
        #expect(LayerResolver.action(for: .left, in: EngineFixtures.p2s0, profile: profile) == .none)
    }
}

// MARK: - Captured frames

@Suite("MappingEngine: captured Stage 2 frames")
struct MappingEngineCapturedFrameTests {
    /// Expected (press, release) actions per HID Button for `EngineFixtures.profile()` on `p1-s0`.
    static let expected: [Int: (press: [EngineEvent], release: [EngineEvent])] = [
        1: ([.keyDown(Keys.a)], [.keyUp(Keys.a)]),
        2: ([.mouseDown(.right)], [.mouseUp(.right)]),
        3: (
            [.macroTrigger(EngineFixtures.spam, source: .button(.button3))], [.macroRelease(source: .button(.button3))]
        ),
        4: ([.keyTap(Keys.one)], []),
        5: ([.mouseClick(button: .left, clickCount: 2)], []),
        6: ([.keyTap(Keys.z)], []),
        7: ([.scrollStep(deltaX: 0, deltaY: 3)], []),
        8: ([.scrollStep(deltaX: 0, deltaY: -3)], []),
        9: ([], []),
        10: ([], []),
        11: ([], []),
        12: ([.keyDown(Keys.r)], [.keyUp(Keys.r)]),
    ]

    @Test(
        "Each captured button frame fires its binding and releases it exactly",
        arguments: CapturedInputReportTests.buttonFrames)
    func buttonFrame(_ frame: CapturedInputReportTests.ButtonFrame) throws {
        var driver = Driver()
        let button = try #require(PhysicalButton(hidButtonNumber: frame.button))
        let expected = try #require(Self.expected[frame.button])

        let rest = try driver.send(bytes: CapturedFrames.center, at: 0)
        #expect(rest.actions.isEmpty)
        #expect(rest.layer == EngineFixtures.p1s0)

        let press = try driver.send(bytes: frame.bytes, at: 10)
        #expect(press.actions == expected.press)
        #expect(press.layer == LayerKey(position: .position1, shiftMask: button.shiftMaskBit ?? .base))
        // The captured Shift 3 thumb nudge (X = -242) stays below the 260 engage threshold.
        #expect(driver.engine.engagedDirections.isEmpty)

        let release = try driver.send(bytes: CapturedFrames.center, at: 100)
        #expect(release.actions == expected.release)
        if button.isShift {
            #expect(release.layer.shiftMask == button.shiftMaskBit)
            #expect(release.nextDeadline == driver.at(130))
            let committed = driver.advance(to: 130)
            #expect(committed.actions.isEmpty)
            #expect(committed.layer == EngineFixtures.p1s0)
        }
        #expect(driver.engine.activeHolds.isEmpty)
        #expect(driver.engine.nextDeadline == nil)
    }

    static let axisExpectations: [String: (press: [EngineEvent], release: [EngineEvent])] = [
        "X left": ([.keyDown(Keys.leftArrow)], [.keyUp(Keys.leftArrow)]),
        "X right": ([.keyDown(Keys.rightArrow)], [.keyUp(Keys.rightArrow)]),
        "Y forward": (
            [.macroTrigger(EngineFixtures.spam, source: .axisDirection(.forward))],
            [.macroRelease(source: .axisDirection(.forward))]
        ),
        "Y back": ([.mouseDown(.middle)], [.mouseUp(.middle)]),
        "Rz counter-clockwise": ([.keyTap(Keys.q)], []),
        "Rz clockwise": ([.keyTap(Keys.e)], []),
    ]

    @Test(
        "Each captured axis extreme engages its discrete direction; centering releases it",
        arguments: CapturedInputReportTests.axisFrames)
    func axisFrame(_ frame: CapturedInputReportTests.AxisFrame) throws {
        var driver = Driver()
        let expected = try #require(Self.axisExpectations[frame.name])
        try driver.send(bytes: CapturedFrames.center, at: 0)
        #expect(try driver.send(bytes: frame.bytes, at: 10).actions == expected.press)
        #expect(try driver.send(bytes: CapturedFrames.center, at: 20).actions == expected.release)
        #expect(driver.engine.activeHolds.isEmpty)
    }

    @Test(
        "The inverted profile switch selects the printed position (raw 3 -> 1, raw 1 -> 3)",
        arguments: CapturedInputReportTests.profileFrames)
    func profileFrame(_ frame: CapturedInputReportTests.ProfileFrame) throws {
        var driver = Driver()
        let output = try driver.send(bytes: frame.bytes, at: 0)
        let position = try #require(ProfileSwitchPosition(rawValue: Int(frame.physicalPosition)))
        #expect(output.profileSwitchPosition == position)
        #expect(output.layer == LayerKey(position: position))
        // Leaving the default position 1 is a boundary transition.
        #expect(output.actions == (position == .position1 ? [] : [.cancelAllMacros]))
    }

    @Test("Captured Shift 2 contact bounce keeps the Shift 2 layer for a press during the bounce")
    func shift2Bounce() throws {
        var driver = Driver()
        let shift2Down = CapturedInputReportTests.buttonFrames[9].bytes
        #expect(try driver.send(bytes: shift2Down, at: 0).layer == EngineFixtures.p1s2)
        // Bounce: released for 20 ms (< 30 ms release debounce), then pressed again.
        #expect(try driver.send(bytes: CapturedFrames.center, at: 40).layer == EngineFixtures.p1s2)
        #expect(try driver.send(bytes: shift2Down, at: 60).layer == EngineFixtures.p1s2)
        #expect(driver.engine.nextDeadline == nil)
        let press = try driver.send([.shift2, .button1], at: 80)
        #expect(press.actions == [.keyTap(Keys.two)])
        #expect(press.layer == EngineFixtures.p1s2)
    }
}

// MARK: - Physical-control ownership

@Suite("MappingEngine: physical-control ownership")
struct MappingEngineOwnershipTests {
    struct HoldCase: Sendable, CustomTestStringConvertible {
        let button: PhysicalButton
        let shiftedPress: [EngineEvent]
        let release: [EngineEvent]
        let unshiftedPress: EngineEvent
        var testDescription: String { button.rawValue }
    }

    static let holdCases: [HoldCase] = [
        HoldCase(
            button: .button1, shiftedPress: [.keyDown(Keys.s)], release: [.keyUp(Keys.s)],
            unshiftedPress: .keyDown(Keys.a)),
        HoldCase(
            button: .button2, shiftedPress: [.mouseDown(.left)], release: [.mouseUp(.left)],
            unshiftedPress: .mouseDown(.right)),
        HoldCase(
            button: .button3,
            shiftedPress: [.macroTrigger(EngineFixtures.shiftedSpam, source: .button(.button3))],
            release: [.macroRelease(source: .button(.button3))],
            unshiftedPress: .macroTrigger(EngineFixtures.spam, source: .button(.button3))
        ),
    ]

    @Test(
        "Releasing Shift before the button keeps the shifted hold and releases it exactly",
        arguments: holdCases)
    func shiftReleasedBeforeButton(_ hold: HoldCase) throws {
        var driver = Driver()
        var all: [EngineEvent] = []
        all += try driver.send([.shift1], at: 0).actions
        let press = try driver.send([.shift1, hold.button], at: 10)
        #expect(press.actions == hold.shiftedPress)
        all += press.actions

        // Shift released first: the release is debounced (30 ms) and committed with no follow-up report.
        let shiftUp = try driver.send([hold.button], at: 20)
        #expect(shiftUp.actions.isEmpty)
        #expect(shiftUp.nextDeadline == driver.at(50))
        let committed = driver.advance(to: 50)
        #expect(committed.actions.isEmpty)
        #expect(committed.layer == EngineFixtures.p1s0)
        #expect(driver.engine.activeHolds.count == 1)

        let release = try driver.send(at: 60)
        #expect(release.actions == hold.release)
        all += release.actions
        #expect(!all.contains(hold.unshiftedPress))
        #expect(driver.engine.activeHolds.isEmpty)
    }

    @Test("Releasing Shift before a discrete puck direction keeps the shifted direction hold")
    func shiftReleasedBeforeAxis() throws {
        var driver = Driver()
        try driver.send([.shift1], at: 0)
        #expect(try driver.send(x: -400, [.shift1], at: 10).actions == [.keyDown(Keys.j)])
        #expect(try driver.send(x: -400, at: 20).actions.isEmpty)
        let committed = driver.advance(to: 50)
        #expect(committed.actions.isEmpty)
        #expect(committed.layer == EngineFixtures.p1s0)
        #expect(
            driver.engine.hold(for: .axisDirection(.left))
                == ActiveHold(source: .axisDirection(.left), kind: .key(Keys.j)))
        // Still deflected in the base layer: no misfire of the base `leftArrow` binding.
        #expect(try driver.send(x: -350, at: 60).actions.isEmpty)
        #expect(try driver.send(at: 70).actions == [.keyUp(Keys.j)])
    }

    @Test("Pressing Shift while a base-layer button is held keeps the base hold")
    func shiftPressedDuringHold() throws {
        var driver = Driver()
        #expect(try driver.send([.button1], at: 0).actions == [.keyDown(Keys.a)])
        let shifted = try driver.send([.button1, .shift1], at: 10)
        #expect(shifted.actions.isEmpty)
        #expect(shifted.layer == EngineFixtures.p1s1)
        #expect(try driver.send([.shift1], at: 20).actions == [.keyUp(Keys.a)])
        #expect(try driver.send([.shift1, .button1], at: 30).actions == [.keyDown(Keys.s)])
        #expect(try driver.send([.shift1], at: 40).actions == [.keyUp(Keys.s)])
    }

    @Test("Buttons and directions own independent holds of the same output")
    func sharedOutputs() throws {
        var driver = Driver()
        try driver.send([.shift1], at: 0)
        #expect(try driver.send(x: -400, [.shift1, .button1], at: 10).actions == [.keyDown(Keys.s), .keyDown(Keys.j)])
        #expect(try driver.send(x: -400, [.shift1], at: 20).actions == [.keyUp(Keys.s)])
        #expect(try driver.send([.shift1], at: 30).actions == [.keyUp(Keys.j)])
    }

    @Test("Toggle and play-once macros are not held; only repeatWhileHeld gets macroRelease")
    func toggleMacroNotOwned() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        let press = try driver.send([.button5], position: .position2, at: 10)
        #expect(press.actions == [.macroTrigger(EngineFixtures.toggle, source: .button(.button5))])
        #expect(driver.engine.activeHolds.isEmpty)
        #expect(try driver.send(position: .position2, at: 20).actions.isEmpty)
    }

    @Test("Shift 3 thumb nudge with sensitive thresholds is suppressed, then engages at the deadline")
    func shift3NudgeSuppression() throws {
        var tuning = HardwareTuning.default
        tuning.xyDiscreteEngage = 200
        tuning.xyDiscreteRelease = 150
        tuning.shiftTransitionPuckSuppressionMs = 120
        var driver = Driver(MappingEngine(profile: EngineFixtures.profile(tuning: tuning)))
        try driver.send(bytes: CapturedFrames.center, at: 0)
        let shift3 = try driver.send(bytes: CapturedInputReportTests.buttonFrames[10].bytes, at: 10)
        #expect(shift3.actions.isEmpty)
        #expect(shift3.layer == LayerKey(position: .position1, shiftMask: .shift3))
        #expect(shift3.nextDeadline == driver.at(130))
        // Still deflected when the window expires, with zero follow-up reports: it engages.
        let lifted = driver.advance(to: 130)
        #expect(lifted.actions == [.keyDown(Keys.leftArrow)])
        #expect(lifted.nextDeadline == nil)
    }
}

// MARK: - Profile switch

@Suite("MappingEngine: profile switch")
struct MappingEngineProfileSwitchTests {
    @Test("Moving the switch releases every hold (newest first) and leaves held buttons inert")
    func switchMoveReleasesAll() throws {
        var driver = Driver()
        try driver.send([.button1], at: 0)
        try driver.send([.button1, .button2], at: 10)
        try driver.send([.button1, .button2, .button3], at: 20)
        try driver.send(y: 400, [.button1, .button2, .button3], at: 30)
        #expect(driver.engine.activeHolds.count == 4)

        let moved = try driver.send(y: 400, [.button1, .button2, .button3], position: .position2, at: 40)
        #expect(
            moved.actions == [
                .mouseUp(.middle),
                .macroRelease(source: .button(.button3)),
                .mouseUp(.right),
                .keyUp(Keys.a),
                .cancelAllMacros,
                // Position 2 maps the puck to continuous mouse: level-based output resumes at once.
                .mouseDown(.middle),
            ])
        #expect(moved.layer == EngineFixtures.p2s0)
        #expect(driver.engine.activeHolds.isEmpty)

        // Held across the move: releasing the buttons does nothing; a clean press fires the position 2 binding.
        #expect(try driver.send(position: .position2, at: 50).actions == [.mouseUp(.middle)])
        #expect(try driver.send([.button1], position: .position2, at: 60).actions == [.keyTap(Keys.two)])
    }

    @Test("A press in the same report as the switch move fires in the new position")
    func pressWithSwitchMove() throws {
        var driver = Driver()
        try driver.send(at: 0)
        #expect(
            try driver.send([.button1], position: .position2, at: 10).actions == [.cancelAllMacros, .keyTap(Keys.two)])
    }

    @Test("HID Null State (profileSwitch 0) keeps the last position and every hold")
    func nullStateKeepsPositionAndHolds() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        #expect(try driver.send([.button5], position: .position2, at: 10).actions.count == 1)
        try driver.send(position: .position2, at: 20)
        try driver.send([.button1], position: .position2, at: 30)
        let nullState = try driver.send([.shift1], position: nil, at: 40)
        #expect(nullState.actions.isEmpty)
        #expect(nullState.layer == EngineFixtures.p2s1)

        #expect(try driver.send(at: 50).actions == [.cancelAllMacros])
        #expect(driver.advance(to: 80).layer == EngineFixtures.p1s0)
        #expect(try driver.send([.button1], at: 90).actions == [.keyDown(Keys.a)])
        let held = try driver.send([.button1], position: nil, at: 100)
        #expect(held.actions.isEmpty)
        #expect(held.profileSwitchPosition == .position1)
        #expect(driver.engine.activeHolds == [ActiveHold(source: .button(.button1), kind: .key(Keys.a))])
        #expect(try driver.send(position: nil, at: 110).actions == [.keyUp(Keys.a)])
    }

    @Test("A first report in the HID Null State defaults to position 1")
    func nullStateDefaultsToPosition1() throws {
        var driver = Driver()
        let output = try driver.send([.button4], position: nil, at: 0)
        #expect(output.profileSwitchPosition == .position1)
        #expect(output.actions == [.keyTap(Keys.one)])
    }

    @Test("A button bouncing while inert is forgotten once fully released")
    func inertButtonPrunedAfterBounce() throws {
        var tuning = HardwareTuning.default
        tuning.buttonDebounceOverrides = [.button1: DebounceConfig(pressMs: 20, releaseMs: 0)]
        var driver = Driver(MappingEngine(profile: EngineFixtures.profile(tuning: tuning)))
        try driver.send(at: 0)
        try driver.send([.button1], at: 10)
        // The switch moves while the press is still pending, then the press bounces away.
        try driver.send([.button1], position: .position2, at: 15)
        #expect(try driver.send(position: .position2, at: 20).actions.isEmpty)
        try driver.send([.button1], position: .position2, at: 40)
        #expect(driver.advance(to: 60).actions == [.keyTap(Keys.two)])
    }
}

// MARK: - Boundary transitions

@Suite("MappingEngine: boundary transitions")
struct MappingEngineBoundaryTests {
    @Test("Pausing releases every hold and macro; paused presses do nothing; held buttons stay inert")
    func pause() throws {
        var driver = Driver()
        try driver.send([.button1], at: 0)
        try driver.send(x: -400, [.button1, .button3], at: 10)
        let paused = driver.engine.setPaused(true)
        #expect(
            paused.actions == [
                .keyUp(Keys.leftArrow),
                .macroRelease(source: .button(.button3)),
                .keyUp(Keys.a),
                .cancelAllMacros,
            ])
        #expect(paused.isPaused)
        #expect(paused.leds == .allOff)
        #expect(driver.engine.setPaused(true).actions.isEmpty)

        #expect(try driver.send(x: -400, [.button1, .button3, .button4], at: 20).actions.isEmpty)
        #expect(try driver.send(x: 400, [.button1], at: 30).actions.isEmpty)

        let resumed = driver.engine.setPaused(false)
        #expect(resumed.actions.isEmpty)
        #expect(!resumed.isPaused)
        // Down before resuming: inert until released (including the engaged `right` direction).
        #expect(try driver.send(x: 400, at: 40).actions.isEmpty)
        #expect(try driver.send(at: 50).actions.isEmpty)
        #expect(try driver.send([.button4], at: 60).actions == [.keyTap(Keys.one)])
    }

    @Test("Pausing releases a continuous holdMouseButton; resuming re-engages it while deflected")
    func pauseContinuousMouse() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        #expect(try driver.send(x: 300, position: .position2, at: 10).actions == [.mouseDown(.middle)])
        let paused = driver.engine.setPaused(true)
        #expect(paused.actions == [.mouseUp(.middle), .cancelAllMacros])
        #expect(paused.continuousAxes == .idle)
        let resumed = driver.engine.setPaused(false)
        #expect(resumed.actions == [.mouseDown(.middle)])
        #expect(resumed.continuousAxes.heldMouseButton == .middle)
        #expect(try driver.send(position: .position2, at: 20).actions == [.mouseUp(.middle)])
    }

    @Test("A different profile releases every hold; the same profile is a no-op")
    func profileSwap() throws {
        var driver = Driver()
        let original = EngineFixtures.profile()
        #expect(driver.engine.setProfile(original, at: driver.at(0)).actions.isEmpty)
        try driver.send([.button1, .button2], at: 0)
        var other = original
        other.name = "Other"
        let swapped = driver.engine.setProfile(other, at: driver.at(10))
        #expect(swapped.actions == [.mouseUp(.right), .keyUp(Keys.a), .cancelAllMacros])
        #expect(try driver.send(at: 20).actions.isEmpty)

        let cleared = driver.engine.setProfile(nil, at: driver.at(30))
        #expect(cleared.actions == [.cancelAllMacros])
        #expect(cleared.leds == .allOff)
        #expect(try driver.send([.button1], at: 40).actions.isEmpty)
    }

    @Test("A tuning-only change keeps holds and applies the new debounce")
    func tuningOnlyChange() throws {
        var driver = Driver()
        try driver.send([.shift1], at: 0)
        #expect(try driver.send([.shift1, .button1], at: 5).actions == [.keyDown(Keys.s)])
        try driver.send([.button1], at: 10)
        #expect(driver.engine.nextDeadline == driver.at(40))
        var tuning = HardwareTuning.default
        tuning.shiftDebounce = DebounceConfig(pressMs: 0, releaseMs: 100)
        let updated = driver.engine.setGlobalTuning(tuning, at: driver.at(20))
        #expect(updated.actions.isEmpty)
        #expect(updated.nextDeadline == driver.at(110))
        #expect(driver.engine.activeHolds.count == 1)
        #expect(try driver.send(at: 30).actions == [.keyUp(Keys.s)])
    }

    @Test("reset() releases every hold and forgets controller state")
    func reset() throws {
        var driver = Driver()
        try driver.send([.shift1], at: 0)
        try driver.send(x: -400, [.shift1, .button1], at: 10)
        let reset = driver.engine.reset()
        #expect(reset.actions == [.keyUp(Keys.j), .keyUp(Keys.s), .cancelAllMacros])
        #expect(reset.layer == EngineFixtures.p1s0)
        #expect(reset.nextDeadline == nil)
        #expect(driver.engine.pressedButtons.isEmpty)
        #expect(driver.engine.engagedDirections.isEmpty)
        #expect(driver.engine.reset().actions == [.cancelAllMacros])
    }

    @Test("synchronize(with:at:) adopts held controls without firing them")
    func synchronize() throws {
        var driver = Driver()
        try driver.send([.button2], at: 0)
        let report = try InputReport(
            bytes: InputReportFixture.bytes(
                x: -400,
                buttonMask: PhysicalButton.shift1.buttonMaskBit | PhysicalButton.button1.buttonMaskBit,
                profile: EngineFixtures.rawSwitch(.position1)
            )
        )
        let synced = driver.engine.synchronize(with: report, at: driver.at(10))
        #expect(synced.actions == [.mouseUp(.right), .cancelAllMacros])
        #expect(synced.layer == EngineFixtures.p1s1)
        #expect(driver.engine.engagedDirections == [.left])
        #expect(driver.engine.activeHolds.isEmpty)
        #expect(try driver.send([.shift1], at: 20).actions.isEmpty)
        #expect(try driver.send([.shift1, .button1], at: 30).actions == [.keyDown(Keys.s)])
    }

    @Test("REC follows RecButtonMode; changing the mode releases every hold")
    func recButtonMode() throws {
        var driver = Driver()
        #expect(try driver.send([.rec], at: 0).actions == [.keyDown(Keys.r)])
        let changed = driver.engine.setRecButtonMode(.macroRecorder)
        #expect(changed.actions == [.keyUp(Keys.r), .cancelAllMacros])
        #expect(driver.engine.setRecButtonMode(.macroRecorder).actions.isEmpty)
        #expect(try driver.send(at: 10).actions.isEmpty)
        #expect(try driver.send([.rec], at: 20).actions.isEmpty)
        #expect(try driver.send(at: 30).actions.isEmpty)
        // Other buttons keep working in recorder mode.
        #expect(try driver.send([.button4], at: 40).actions == [.keyTap(Keys.one)])

        var recorder = Driver(MappingEngine(profile: EngineFixtures.profile(), recButtonMode: .macroRecorder))
        #expect(try recorder.send([.rec], at: 0).actions.isEmpty)
    }
}

// MARK: - Continuous axes

@Suite("MappingEngine: continuous axes")
struct MappingEngineContinuousTests {
    @Test("continuousMouse holds its button only while deflected and reports shaped, inverted velocity")
    func continuousMouse() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        let moving = try driver.send(x: 300, y: -200, position: .position2, at: 10)
        #expect(moving.actions == [.mouseDown(.middle)])
        let mouse = try #require(moving.continuousAxes.mouse)
        #expect(mouse.velocityX == AxisConditioner.continuousValue(raw: 300, deadzone: 120, curve: .linear))
        #expect(mouse.velocityY == -AxisConditioner.continuousValue(raw: -200, deadzone: 120, curve: .linear))
        #expect(mouse.velocityY > 0)
        #expect(mouse.speed == 2)
        #expect(mouse.holdMouseButton == .middle)
        #expect(moving.continuousAxes.heldMouseButton == .middle)
        #expect(moving.continuousAxes.isActive)
        #expect(moving.continuousAxes.xyScroll == nil)

        #expect(try driver.send(x: 400, position: .position2, at: 20).actions.isEmpty)
        // Inside the deadzone is centered.
        let centered = try driver.send(x: 100, position: .position2, at: 30)
        #expect(centered.actions == [.mouseUp(.middle)])
        #expect(centered.continuousAxes.heldMouseButton == nil)
        #expect(!centered.continuousAxes.isActive)
    }

    @Test("Switching to a layer without continuousMouse releases the held button; switching back re-engages")
    func layerSwitchReleasesHoldMouseButton() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        #expect(try driver.send(x: 300, position: .position2, at: 10).actions == [.mouseDown(.middle)])
        let shifted = try driver.send(x: 300, [.shift1], position: .position2, at: 20)
        #expect(shifted.actions == [.mouseUp(.middle)])
        #expect(shifted.continuousAxes == .idle)
        try driver.send(x: 300, position: .position2, at: 30)
        let back = driver.advance(to: 60)
        #expect(back.layer == EngineFixtures.p2s0)
        #expect(back.actions == [.mouseDown(.middle)])
    }

    @Test("Rz continuous scroll is routed to its ScrollAxis with invert and curve")
    func rzScroll() throws {
        var driver = Driver()
        try driver.send(position: .position2, at: 0)
        let horizontal = try driver.send(rz: 400, position: .position2, at: 10)
        let scroll = try #require(horizontal.continuousAxes.rzScroll)
        #expect(scroll.velocityX == -AxisConditioner.continuousValue(raw: 400, deadzone: 220, curve: .quadratic))
        #expect(scroll.velocityY == 0)
        #expect(scroll.speed == 0.5)
        #expect(horizontal.actions.isEmpty)

        try driver.send(position: .position3, at: 20)
        let vertical = try driver.send(x: -300, rz: -300, position: .position3, at: 30)
        let rz = try #require(vertical.continuousAxes.rzScroll)
        #expect(rz.velocityX == 0)
        #expect(rz.velocityY == AxisConditioner.continuousValue(raw: -300, deadzone: 220, curve: .linear))
        let xy = try #require(vertical.continuousAxes.xyScroll)
        #expect(xy.velocityX == -AxisConditioner.continuousValue(raw: -300, deadzone: 120, curve: .cubic))
        #expect(xy.velocityY == 0)
        #expect(xy.speed == 1.5)
        #expect(vertical.continuousAxes.mouse == nil)
    }

    @Test("Shift-transition suppression holds continuous output until advance(to:) lifts it")
    func suppressionLift() throws {
        var tuning = HardwareTuning.default
        tuning.shiftTransitionPuckSuppressionMs = 120
        var driver = Driver(MappingEngine(profile: EngineFixtures.profile(tuning: tuning)))
        try driver.send(position: .position3, at: 0)
        let pressed = try driver.send(x: 300, [.shift1], position: .position3, at: 10)
        #expect(pressed.continuousAxes.xyScroll?.velocityX == 0)
        #expect(!pressed.continuousAxes.isActive)
        #expect(pressed.nextDeadline == driver.at(130))
        let lifted = driver.advance(to: 130)
        #expect(
            lifted.continuousAxes.xyScroll?.velocityX == -AxisConditioner.continuousValue(
                raw: 300, deadzone: 120, curve: .cubic))
        #expect(lifted.continuousAxes.isActive)
        #expect(lifted.nextDeadline == nil)
    }
}

// MARK: - Time advancement

@Suite("MappingEngine: time advancement")
struct MappingEngineTimeTests {
    @Test("advance(to:) commits a Shift release at nextDeadline with no follow-up report")
    func shiftReleaseDeadline() throws {
        var driver = Driver(MappingEngine(profile: EngineFixtures.profile(fallback: false)))
        try driver.send([.shift1], at: 0)
        let released = try driver.send(at: 10)
        #expect(released.layer == EngineFixtures.p1s1)
        #expect(released.nextDeadline == driver.at(40))
        #expect(modes(released.leds) == [.solid, .solid, .solid, .off, .off, .off, .off])
        #expect(driver.advance(to: 39).layer == EngineFixtures.p1s1)
        let committed = driver.advance(to: 40)
        #expect(committed.layer == EngineFixtures.p1s0)
        #expect(committed.nextDeadline == nil)
        #expect(modes(committed.leds) == [.solid, .solid, .solid, .solid, .solid, .solid, .off])
    }

    @Test("nextDeadline is the earliest debounce or suppression deadline")
    func earliestDeadline() throws {
        var tuning = HardwareTuning.default
        tuning.shiftTransitionPuckSuppressionMs = 120
        var driver = Driver(MappingEngine(profile: EngineFixtures.profile(tuning: tuning)))
        #expect(try driver.send([.shift1], at: 0).nextDeadline == driver.at(120))
        #expect(try driver.send(at: 10).nextDeadline == driver.at(40))
        // The committed Shift release restarts the suppression window at its own instant.
        #expect(driver.advance(to: 40).nextDeadline == driver.at(160))
        #expect(driver.advance(to: 160).nextDeadline == nil)
    }
}

// MARK: - LEDPolicyEvaluator

@Suite("LEDPolicyEvaluator")
struct LEDPolicyEvaluatorTests {
    @Test("mappedIndicators lights bound buttons, honoring fallback; .none and .disabled stay off")
    func mappedIndicators() {
        let evaluator = LEDPolicyEvaluator()
        let fallback = EngineFixtures.profile(fallback: true)
        let strict = EngineFixtures.profile(fallback: false)
        #expect(
            evaluator.modes(profile: fallback, layer: EngineFixtures.p1s0) == Array(repeating: .solid, count: 6) + [
                .off
            ])
        #expect(
            evaluator.modes(profile: fallback, layer: EngineFixtures.p1s1) == [
                .solid, .solid, .solid, .solid, .solid, .off, .off,
            ])
        #expect(
            evaluator.modes(profile: strict, layer: EngineFixtures.p1s1) == [
                .solid, .solid, .solid, .off, .off, .off, .off,
            ])
        #expect(
            evaluator.modes(profile: fallback, layer: EngineFixtures.p2s0) == [
                .solid, .off, .off, .off, .solid, .off, .off,
            ])
        #expect(evaluator.modes(profile: fallback, layer: EngineFixtures.p3s0) == Array(repeating: .off, count: 7))
    }

    @Test("blinkOnActiveMacro blinks active macro buttons under mappedIndicators and alwaysSolid only")
    func macroBlink() {
        let profile = EngineFixtures.profile()
        let active: Set<MappableButton> = [.button3, .zoomIn, .rec]
        let layer = EngineFixtures.p2s0
        let mapped = LEDPolicyEvaluator()
        #expect(
            mapped.modes(profile: profile, layer: layer, activeMacroButtons: active)
                == [.solid, .off, .fastBlink, .off, .solid, .off, .off])
        let solid = LEDPolicyEvaluator(settings: LEDSettings(policy: .alwaysSolid))
        #expect(
            solid.modes(profile: profile, layer: layer, activeMacroButtons: active)
                == [.solid, .solid, .fastBlink, .solid, .solid, .solid, .off])
        let off = LEDPolicyEvaluator(settings: LEDSettings(policy: .alwaysOff))
        #expect(
            off.modes(profile: profile, layer: layer, activeMacroButtons: active) == Array(repeating: .off, count: 7))
        let noBlink = LEDPolicyEvaluator(settings: LEDSettings(blinkOnActiveMacro: false))
        #expect(
            noBlink.modes(profile: profile, layer: layer, activeMacroButtons: active)
                == [.solid, .off, .off, .off, .solid, .off, .off])
    }

    @Test(
        "Paused or no profile turns button LEDs off; the REC LED always follows recLEDMode",
        arguments: LEDMode.allCases)
    func recLEDAndInactive(_ recMode: LEDMode) {
        let evaluator = LEDPolicyEvaluator(settings: LEDSettings(policy: .alwaysSolid))
        let profile = EngineFixtures.profile()
        let off = Array(repeating: LEDMode.off, count: 6)
        #expect(
            evaluator.modes(profile: profile, layer: EngineFixtures.p1s0, isPaused: true, recLEDMode: recMode) == off
                + [recMode])
        #expect(
            evaluator.modes(
                profile: nil, layer: EngineFixtures.p1s0, activeMacroButtons: [.button1], recLEDMode: recMode)
                == off + [recMode])
        #expect(
            evaluator.modes(profile: profile, layer: EngineFixtures.p1s0, recLEDMode: recMode)
                == Array(repeating: .solid, count: 6) + [recMode])
        let report = evaluator.evaluate(profile: profile, layer: EngineFixtures.p1s0, recLEDMode: recMode)
        #expect(report.slotValues[HardwareConstants.recLEDSlot] == recMode.wireValue)
    }

    @Test("Reports match the captured LED feature report bytes")
    func capturedBytes() {
        let off = Array(repeating: LEDMode.off, count: 6)
        #expect(LEDPolicyEvaluator.report(from: [.solid] + off).bytes == CapturedFrames.ledSlot0On)
        #expect(LEDPolicyEvaluator.report(from: [.fastBlink] + off).bytes == CapturedFrames.ledSlot0FastBlink)
        #expect(LEDPolicyEvaluator.report(from: []).bytes == CapturedFrames.ledAllOff)
        #expect(LEDPolicyEvaluator.slot(for: .button6) == 5)
        #expect(LEDPolicyEvaluator.slot(for: .rec) == nil)
    }

    @Test("No policy, layer, macro set, or REC mode ever produces firmware-rejected value 3")
    func neverProducesValue3() {
        let profiles = [EngineFixtures.profile(fallback: true), EngineFixtures.profile(fallback: false), nil]
        let macroSets: [Set<MappableButton>] = [[], [.button1, .button6], Set(MappableButton.allCases)]
        var checked = 0
        for policy in LEDPolicy.allCases {
            for blink in [true, false] {
                let evaluator = LEDPolicyEvaluator(settings: LEDSettings(policy: policy, blinkOnActiveMacro: blink))
                for profile in profiles {
                    for layer in LayerKey.allKeys {
                        for paused in [false, true] {
                            for macros in macroSets {
                                for recMode in LEDMode.allCases {
                                    let report = evaluator.evaluate(
                                        profile: profile, layer: layer, isPaused: paused,
                                        activeMacroButtons: macros, recLEDMode: recMode
                                    )
                                    #expect(!report.containsFirmwareRejectedValue)
                                    checked += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(checked == 3 * 2 * 3 * 24 * 2 * 3 * 3)
    }

    @Test("The engine reports LEDs for the active layer and recomputes them for macro activity")
    func engineLEDs() throws {
        var driver = Driver()
        let base = try driver.send(at: 0)
        #expect(modes(base.leds) == Array(repeating: .solid, count: 6) + [.off])
        let shifted = try driver.send([.shift1], at: 10)
        #expect(modes(shifted.leds) == [.solid, .solid, .solid, .solid, .solid, .off, .off])
        #expect(
            modes(driver.engine.evaluateLEDs(activeMacroButtons: [.button3], recLEDMode: .fastBlink))
                == [.solid, .solid, .fastBlink, .solid, .solid, .off, .fastBlink])
        driver.engine.activeMacroButtons = [.button1]
        driver.engine.recLEDMode = .solid
        #expect(modes(driver.engine.leds) == [.fastBlink, .solid, .solid, .solid, .solid, .off, .solid])
        let alwaysOff = driver.engine.setLEDSettings(LEDSettings(policy: .alwaysOff))
        #expect(alwaysOff.actions.isEmpty)
        #expect(modes(alwaysOff.leds) == Array(repeating: .off, count: 6) + [.solid])
        // A boundary transition cancels macros, so their indicators are cleared.
        driver.engine.setPaused(true)
        #expect(driver.engine.activeMacroButtons.isEmpty)
    }
}
