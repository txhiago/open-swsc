// Stage 3.2 signal conditioning: ButtonDebouncer and AxisConditioner.
// Offline only: every input is a captured or synthetic Input Report; the clock is injected.

import Testing

@testable import SWSCKit

/// A fixed timeline: every instant is an offset from one base instant, so results are deterministic.
private struct Timeline {
    let origin = ContinuousClock().now

    func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        origin + .milliseconds(milliseconds)
    }
}

private func report(_ bytes: [UInt8]) throws -> InputReport {
    try InputReport(bytes: bytes)
}

private func report(x: Int = 0, y: Int = 0, rz: Int = 0, buttons: [PhysicalButton] = []) throws -> InputReport {
    let mask = buttons.reduce(UInt16(0)) { $0 | $1.buttonMaskBit }
    return try InputReport(bytes: InputReportFixture.bytes(x: x, y: y, rz: rz, buttonMask: mask))
}

// MARK: - ButtonDebouncer

@Suite("ButtonDebouncer")
struct ButtonDebouncerTests {
    /// Captured Shift 2 frame (`01 00 00 00 00 00 32`) and the resting frame between bounce pulses.
    static let shift2Down = CapturedInputReportTests.buttonFrames[9].bytes
    static let restingFrame = CapturedFrames.center

    @Test(
        "Captured button frames commit presses instantly; only Shift releases are held",
        arguments: CapturedInputReportTests.buttonFrames)
    func capturedFrames(_ frame: CapturedInputReportTests.ButtonFrame) throws {
        let time = Timeline()
        let button = try #require(PhysicalButton.allCases.first { $0.hidButtonNumber == frame.button })
        var debouncer = ButtonDebouncer()

        let press = debouncer.process(try report(frame.bytes), at: time.at(0))
        #expect(press.edges == [ButtonEdge(button: button, kind: .pressed, instant: time.at(0))])
        #expect(press.debouncedMask == button.buttonMaskBit)
        #expect(debouncer.pressedButtons == [button])
        #expect(debouncer.shiftMask == (button.shiftMaskBit ?? []))
        #expect(press.shiftMaskChanged == button.isShift)

        let release = debouncer.process(try report(Self.restingFrame), at: time.at(100))
        if button.isShift {
            #expect(release.isEmpty)
            #expect(debouncer.isPressed(button))
            #expect(debouncer.nextDeadline == time.at(130))
            let committed = debouncer.advance(to: time.at(130))
            #expect(committed.released == [button])
            #expect(committed.shiftMask == [])
        } else {
            #expect(release.edges == [ButtonEdge(button: button, kind: .released, instant: time.at(100))])
        }
        #expect(debouncer.debouncedMask == 0)
        #expect(debouncer.nextDeadline == nil)
    }

    @Test("Shift 2 bounce (3 pulses in ~270 ms) is absorbed and committed by advance with no follow-up report")
    func shift2BounceAbsorbed() throws {
        let time = Timeline()
        var debouncer = ButtonDebouncer()
        let down = try report(Self.shift2Down)
        let up = try report(Self.restingFrame)
        // Three press pulses separated by sub-30 ms contact gaps, final release at 270 ms.
        let samples: [(Int, InputReport)] = [(0, down), (80, up), (100, down), (170, up), (190, down), (270, up)]

        var edges: [ButtonEdge] = []
        for (offset, sample) in samples {
            edges += debouncer.process(sample, at: time.at(offset)).edges
        }
        #expect(edges == [ButtonEdge(button: .shift2, kind: .pressed, instant: time.at(0))])
        #expect(debouncer.shiftMask == .shift2)
        #expect(debouncer.nextDeadline == time.at(300))

        // The device is silent at rest: only the scheduled deadline commits the release.
        #expect(debouncer.advance(to: time.at(299)).isEmpty)
        let committed = debouncer.advance(to: time.at(300))
        #expect(committed.edges == [ButtonEdge(button: .shift2, kind: .released, instant: time.at(300))])
        #expect(committed.previousShiftMask == .shift2)
        #expect(committed.shiftMask == [])
        #expect(committed.lastShiftEdgeInstant == time.at(300))
        #expect(debouncer.nextDeadline == nil)
    }

    @Test("Without release debounce the same Shift 2 bounce produces 3 presses")
    func shift2BounceWithoutDebounce() throws {
        let time = Timeline()
        var debouncer = ButtonDebouncer(tuning: HardwareTuning(shiftDebounce: .none))
        let down = try report(Self.shift2Down)
        let up = try report(Self.restingFrame)
        var pressed: [PhysicalButton] = []
        for (offset, sample) in [(0, down), (80, up), (100, down), (170, up), (190, down), (270, up)] {
            pressed += debouncer.process(sample, at: time.at(offset)).pressed
        }
        #expect(pressed == [.shift2, .shift2, .shift2])
        #expect(debouncer.nextDeadline == nil)
    }

    @Test("A per-button override retunes only Shift 2")
    func perButtonOverride() {
        let time = Timeline()
        let tuning = HardwareTuning(buttonDebounceOverrides: [.shift2: DebounceConfig(pressMs: 0, releaseMs: 80)])
        var debouncer = ButtonDebouncer(tuning: tuning)
        #expect(debouncer.debounce(for: .shift2) == DebounceConfig(pressMs: 0, releaseMs: 80))
        #expect(debouncer.debounce(for: .shift1) == .shiftDefault)
        #expect(debouncer.debounce(for: .shift3) == .shiftDefault)
        #expect(debouncer.debounce(for: .button1) == DebounceConfig.none)

        let all =
            PhysicalButton.shift1.buttonMaskBit | PhysicalButton.shift2.buttonMaskBit
            | PhysicalButton.shift3.buttonMaskBit | PhysicalButton.button1.buttonMaskBit
        #expect(debouncer.process(mask: all, at: time.at(0)).pressed == [.button1, .shift1, .shift2, .shift3])

        let release = debouncer.process(mask: 0, at: time.at(10))
        #expect(release.released == [.button1])
        #expect(debouncer.nextDeadline == time.at(40))
        #expect(debouncer.advance(to: time.at(40)).released == [.shift1, .shift3])
        #expect(debouncer.shiftMask == .shift2)
        #expect(debouncer.nextDeadline == time.at(90))
        #expect(debouncer.advance(to: time.at(90)).released == [.shift2])
    }

    @Test("pressMs > 0 rejects a press bounce and commits a sustained press at its deadline")
    func pressDebounceRejectsBounce() {
        let time = Timeline()
        let tuning = HardwareTuning(buttonDebounceOverrides: [.button1: DebounceConfig(pressMs: 20, releaseMs: 0)])
        var debouncer = ButtonDebouncer(tuning: tuning)
        let mask = PhysicalButton.button1.buttonMaskBit

        #expect(debouncer.process(mask: mask, at: time.at(0)).isEmpty)
        #expect(debouncer.nextDeadline == time.at(20))
        #expect(debouncer.process(mask: 0, at: time.at(10)).isEmpty)
        #expect(debouncer.nextDeadline == nil)
        #expect(!debouncer.isPressed(.button1))

        #expect(debouncer.process(mask: mask, at: time.at(30)).isEmpty)
        #expect(debouncer.advance(to: time.at(49)).isEmpty)
        let committed = debouncer.advance(to: time.at(50))
        #expect(committed.edges == [ButtonEdge(button: .button1, kind: .pressed, instant: time.at(50))])
        #expect(debouncer.process(mask: 0, at: time.at(60)).released == [.button1])
    }

    @Test("A delayed press due before a release in the same call is reported first, chronologically")
    func chronologicalEdges() {
        let time = Timeline()
        let tuning = HardwareTuning(buttonDebounceOverrides: [.button1: DebounceConfig(pressMs: 20, releaseMs: 0)])
        var debouncer = ButtonDebouncer(tuning: tuning)
        debouncer.process(mask: PhysicalButton.button1.buttonMaskBit, at: time.at(0))
        let update = debouncer.process(mask: 0, at: time.at(50))
        #expect(
            update.edges == [
                ButtonEdge(button: .button1, kind: .pressed, instant: time.at(20)),
                ButtonEdge(button: .button1, kind: .released, instant: time.at(50)),
            ])
        #expect(update.previousMask == 0)
        #expect(update.debouncedMask == 0)
    }

    @Test("update(tuning:at:) reschedules pending edges without stale deadlines")
    func retuneReschedules() {
        let time = Timeline()
        let shift1 = PhysicalButton.shift1.buttonMaskBit

        var longer = ButtonDebouncer()
        longer.process(mask: shift1, at: time.at(0))
        longer.process(mask: 0, at: time.at(0))
        #expect(longer.nextDeadline == time.at(30))
        #expect(
            longer.update(
                tuning: HardwareTuning(shiftDebounce: DebounceConfig(pressMs: 0, releaseMs: 100)),
                at: time.at(10)
            ).isEmpty)
        #expect(longer.nextDeadline == time.at(100))
        #expect(longer.advance(to: time.at(30)).isEmpty)
        #expect(longer.advance(to: time.at(100)).released == [.shift1])

        var shorter = ButtonDebouncer()
        shorter.process(mask: shift1, at: time.at(0))
        shorter.process(mask: 0, at: time.at(0))
        let update = shorter.update(
            tuning: HardwareTuning(shiftDebounce: DebounceConfig(pressMs: 0, releaseMs: 5)),
            at: time.at(10))
        #expect(update.edges == [ButtonEdge(button: .shift1, kind: .released, instant: time.at(10))])
        #expect(shorter.nextDeadline == nil)
    }

    @Test("reset() forgets pressed and pending state without reporting edges")
    func reset() {
        let time = Timeline()
        var debouncer = ButtonDebouncer()
        debouncer.process(
            mask: PhysicalButton.shift3.buttonMaskBit | PhysicalButton.button2.buttonMaskBit,
            at: time.at(0))
        debouncer.process(mask: PhysicalButton.button2.buttonMaskBit, at: time.at(5))
        #expect(debouncer.nextDeadline != nil)

        debouncer.reset()
        #expect(debouncer.debouncedMask == 0)
        #expect(debouncer.shiftMask == [])
        #expect(debouncer.pressedButtons.isEmpty)
        #expect(debouncer.nextDeadline == nil)
        #expect(debouncer.advance(to: time.at(1_000)).isEmpty)
        #expect(debouncer.tuning == .default)
    }

    @Test("Instants that go backwards are clamped to the latest instant")
    func monotonicClock() {
        let time = Timeline()
        var debouncer = ButtonDebouncer()
        debouncer.process(mask: PhysicalButton.shift1.buttonMaskBit, at: time.at(100))
        debouncer.process(mask: 0, at: time.at(50))
        #expect(debouncer.nextDeadline == time.at(130))
    }
}

// MARK: - AxisConditioner

@Suite("AxisConditioner")
struct AxisConditionerTests {
    /// Captured Shift 3 frame where the thumb nudged the puck to `X = -242`.
    static let shift3Nudge: [UInt8] = [0x01, 0x0E, 0x03, 0x00, 0x00, 0x00, 0x34]

    /// Lower thresholds that the `-242` nudge would cross without suppression.
    static let sensitiveTuning = HardwareTuning(
        xyDiscreteEngage: 200,
        xyDiscreteRelease: 100,
        xyContinuousDeadzone: 60,
        shiftTransitionPuckSuppressionMs: 120
    )

    static let directionFrames: [(String, PuckDirection)] = [
        ("X left", .left), ("X right", .right), ("Y forward", .forward),
        ("Y back", .back), ("Rz counter-clockwise", .counterClockwise), ("Rz clockwise", .clockwise),
    ]

    @Test(
        "Captured axis extremes engage their named direction and reach +/-1.0",
        arguments: CapturedInputReportTests.axisFrames)
    func capturedExtremes(_ frame: CapturedInputReportTests.AxisFrame) throws {
        let time = Timeline()
        let expected = try #require(Self.directionFrames.first { $0.0 == frame.name }?.1)
        var conditioner = AxisConditioner()
        let update = conditioner.process(try report(frame.bytes), at: time.at(0))
        #expect(update.engaged == [expected])
        #expect(conditioner.engagedDirections == [expected])
        let value = conditioner.continuousValue(of: expected.axis, curve: .linear)
        #expect(value == (expected.direction == .negative ? -1.0 : 1.0))
        #expect(conditioner.process(try report(CapturedFrames.center), at: time.at(10)).released == [expected])
    }

    @Test("The Shift 3 thumb nudge (X = -242) stays neutral at engage 260")
    func shift3NudgeNeutralByDefault() throws {
        let time = Timeline()
        let nudge = try report(Self.shift3Nudge)
        #expect(nudge.x == -242)
        var debouncer = ButtonDebouncer()
        var conditioner = AxisConditioner()

        let buttons = debouncer.process(nudge, at: time.at(0))
        #expect(buttons.shiftMask == .shift3)
        let update = conditioner.process(nudge, after: buttons, at: time.at(0))
        #expect(update.isEmpty)
        #expect(conditioner.direction(of: .x) == .neutral)
        #expect(!conditioner.isSuppressing)
    }

    @Test("With a lower deadzone, suppression absorbs the Shift 3 nudge that returns")
    func shift3NudgeAbsorbedBySuppression() throws {
        let time = Timeline()
        let nudge = try report(Self.shift3Nudge)

        // Control: the same tuning without suppression engages left.
        var unsuppressed = AxisConditioner(
            tuning: HardwareTuning(xyDiscreteEngage: 200, xyDiscreteRelease: 100, xyContinuousDeadzone: 60)
        )
        #expect(unsuppressed.process(nudge, at: time.at(0)).engaged == [.left])

        var debouncer = ButtonDebouncer(tuning: Self.sensitiveTuning)
        var conditioner = AxisConditioner(tuning: Self.sensitiveTuning)
        let update = conditioner.process(nudge, after: debouncer.process(nudge, at: time.at(0)), at: time.at(0))
        #expect(update.isEmpty)
        #expect(conditioner.isSuppressing)
        #expect(conditioner.nextDeadline == time.at(120))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) == 0)

        // The puck springs back while Shift 3 is still held.
        let returned = try report(buttons: [.shift3])
        #expect(
            conditioner.process(returned, after: debouncer.process(returned, at: time.at(40)), at: time.at(40))
                .isEmpty)

        let expiry = conditioner.advance(to: time.at(120))
        #expect(expiry == AxisUpdate(suppressionLifted: true))
        #expect(conditioner.direction(of: .x) == .neutral)
        #expect(conditioner.nextDeadline == nil)
    }

    @Test("A sustained deflection engages when suppression expires, with no follow-up report")
    func sustainedDeflectionEngagesOnExpiry() throws {
        let time = Timeline()
        let nudge = try report(Self.shift3Nudge)
        var debouncer = ButtonDebouncer(tuning: Self.sensitiveTuning)
        var conditioner = AxisConditioner(tuning: Self.sensitiveTuning)
        conditioner.process(nudge, after: debouncer.process(nudge, at: time.at(0)), at: time.at(0))

        #expect(conditioner.advance(to: time.at(119)).isEmpty)
        let expiry = conditioner.advance(to: time.at(120))
        #expect(expiry.engaged == [.left])
        #expect(expiry.suppressionLifted)
        #expect(conditioner.continuousValue(of: .x, curve: .linear) < 0)
    }

    @Test("Incidental Rz +274 (and -170) stays neutral at engage 300")
    func rzIncidentalTwistNeutral() throws {
        let time = Timeline()
        var conditioner = AxisConditioner()
        #expect(conditioner.process(try report(rz: 274), at: time.at(0)).isEmpty)
        #expect(conditioner.process(try report(rz: -170), at: time.at(10)).isEmpty)
        #expect(conditioner.process(try report(rz: 300), at: time.at(20)).engaged == [.clockwise])
    }

    struct HysteresisCase: Sendable, CustomTestStringConvertible {
        let axis: PuckAxis
        let sign: Int
        let engage: Int
        let release: Int
        var testDescription: String { "\(axis.rawValue) \(sign < 0 ? "negative" : "positive")" }
    }

    static let hysteresisCases: [HysteresisCase] = [
        HysteresisCase(axis: .x, sign: -1, engage: 260, release: 180),
        HysteresisCase(axis: .x, sign: 1, engage: 260, release: 180),
        HysteresisCase(axis: .y, sign: -1, engage: 260, release: 180),
        HysteresisCase(axis: .y, sign: 1, engage: 260, release: 180),
        HysteresisCase(axis: .rz, sign: -1, engage: 300, release: 200),
        HysteresisCase(axis: .rz, sign: 1, engage: 300, release: 200),
    ]

    @Test("Hysteresis: engage at |v| >= engage, stay while |v| > release", arguments: hysteresisCases)
    func hysteresisBoundaries(_ testCase: HysteresisCase) throws {
        let time = Timeline()
        let direction = try #require(
            PuckDirection(axis: testCase.axis, direction: testCase.sign < 0 ? .negative : .positive))
        var conditioner = AxisConditioner()
        func feed(_ magnitude: Int, _ offset: Int) -> AxisUpdate {
            let value = testCase.sign * magnitude
            return switch testCase.axis {
            case .x: conditioner.process(x: value, y: 0, rz: 0, at: time.at(offset))
            case .y: conditioner.process(x: 0, y: value, rz: 0, at: time.at(offset))
            case .rz: conditioner.process(x: 0, y: 0, rz: value, at: time.at(offset))
            }
        }

        #expect(feed(testCase.engage - 1, 0).isEmpty)
        #expect(feed(testCase.engage, 1).engaged == [direction])
        #expect(feed(testCase.release + 1, 2).isEmpty)
        #expect(conditioner.isEngaged(direction))
        #expect(feed(testCase.release, 3).released == [direction])
        #expect(feed(testCase.engage - 1, 4).isEmpty)
        #expect(conditioner.direction(of: testCase.axis) == .neutral)
    }

    @Test("A direct -400 -> +400 crossover releases left and engages right")
    func directCrossover() {
        let time = Timeline()
        var conditioner = AxisConditioner()
        #expect(conditioner.process(x: -400, y: 0, rz: 0, at: time.at(0)).engaged == [.left])
        let crossover = conditioner.process(x: 400, y: 0, rz: 0, at: time.at(8))
        #expect(crossover.released == [.left])
        #expect(crossover.engaged == [.right])

        // Crossing below the engage threshold only releases.
        let partial = conditioner.process(x: -200, y: 0, rz: 0, at: time.at(16))
        #expect(partial == AxisUpdate(released: [.right]))
    }

    @Test("Axes are conditioned independently")
    func independentAxes() {
        let time = Timeline()
        var conditioner = AxisConditioner()
        let update = conditioner.process(x: 300, y: -300, rz: 250, at: time.at(0))
        #expect(update.engaged == [.right, .forward])
        #expect(conditioner.direction(of: .rz) == .neutral)
        #expect(
            conditioner.process(x: 300, y: 0, rz: -320, at: time.at(5))
                == AxisUpdate(released: [.forward], engaged: [.counterClockwise]))
    }

    @Test("Continuous: 0.0 at the deadzone edge, -512 -> -1.0, +511 -> +1.0")
    func continuousDeadzoneAndExtremes() {
        let time = Timeline()
        var conditioner = AxisConditioner()
        conditioner.process(x: 120, y: -120, rz: 220, at: time.at(0))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) == 0)
        #expect(conditioner.continuousValue(of: .y, curve: .linear) == 0)
        #expect(conditioner.continuousValue(of: .rz, curve: .linear) == 0)

        conditioner.process(x: 121, y: -121, rz: 221, at: time.at(1))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) == 1.0 / 391.0)
        #expect(conditioner.continuousValue(of: .y, curve: .linear) == -1.0 / 392.0)
        #expect(conditioner.continuousValue(of: .rz, curve: .linear) == 1.0 / 291.0)

        conditioner.process(x: -512, y: 511, rz: -512, at: time.at(2))
        for curve in ResponseCurve.allCases {
            #expect(conditioner.continuousValue(of: .x, curve: curve) == -1.0)
            #expect(conditioner.continuousValue(of: .y, curve: curve) == 1.0)
            #expect(conditioner.continuousValue(of: .rz, curve: curve) == -1.0)
        }
        #expect(AxisConditioner.continuousValue(raw: 511, deadzone: 220, curve: .linear) == 1.0)
    }

    @Test("Response curves: linear m, quadratic m^2, cubic m^3, sign preserved")
    func responseCurves() {
        // Deadzone 111 leaves a 400-unit positive span; 112 leaves a 400-unit negative span.
        #expect(AxisConditioner.continuousValue(raw: 311, deadzone: 111, curve: .linear) == 0.5)
        #expect(AxisConditioner.continuousValue(raw: 311, deadzone: 111, curve: .quadratic) == 0.25)
        #expect(AxisConditioner.continuousValue(raw: 311, deadzone: 111, curve: .cubic) == 0.125)
        #expect(AxisConditioner.continuousValue(raw: -312, deadzone: 112, curve: .linear) == -0.5)
        #expect(AxisConditioner.continuousValue(raw: -312, deadzone: 112, curve: .quadratic) == -0.25)
        #expect(AxisConditioner.continuousValue(raw: -312, deadzone: 112, curve: .cubic) == -0.125)
        #expect(AxisConditioner.continuousValue(raw: 2_000, deadzone: 120, curve: .cubic) == 1.0)
    }

    @Test("Deflections held before a Shift change keep working and may release; nothing new engages")
    func heldDeflectionDuringSuppression() {
        let time = Timeline()
        var conditioner = AxisConditioner(tuning: HardwareTuning(shiftTransitionPuckSuppressionMs: 120))
        conditioner.process(x: -400, y: 0, rz: 0, at: time.at(0))
        conditioner.beginShiftTransition(at: time.at(10))
        #expect(conditioner.isEngaged(.left))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) < 0)

        // New deflections on other axes and the far side of a crossover stay suppressed.
        let crossover = conditioner.process(x: 400, y: 300, rz: 0, at: time.at(20))
        #expect(crossover == AxisUpdate(released: [.left]))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) == 0)
        #expect(conditioner.continuousValue(of: .y, curve: .linear) == 0)

        // Both are still deflected at expiry, so both engage.
        let expiry = conditioner.advance(to: time.at(130))
        #expect(expiry == AxisUpdate(engaged: [.right, .back], suppressionLifted: true))
        #expect(conditioner.continuousValue(of: .x, curve: .linear) > 0)
    }

    @Test("A held deflection released during the window does not re-engage until expiry")
    func releasedHoldStaysSuppressed() {
        let time = Timeline()
        var conditioner = AxisConditioner(tuning: HardwareTuning(shiftTransitionPuckSuppressionMs: 120))
        conditioner.process(x: 0, y: 0, rz: 400, at: time.at(0))
        conditioner.beginShiftTransition(at: time.at(0))
        #expect(conditioner.process(x: 0, y: 0, rz: 100, at: time.at(10)).released == [.clockwise])
        #expect(conditioner.process(x: 0, y: 0, rz: 400, at: time.at(20)).isEmpty)
        #expect(conditioner.continuousValue(of: .rz, curve: .linear) == 0)
        #expect(conditioner.advance(to: time.at(120)).engaged == [.clockwise])
    }

    @Test("Suppression 0 (default) never opens a window")
    func suppressionDisabledByDefault() {
        let time = Timeline()
        var conditioner = AxisConditioner()
        #expect(conditioner.beginShiftTransition(at: time.at(0)).isEmpty)
        #expect(!conditioner.isSuppressing)
        #expect(conditioner.nextDeadline == nil)
        #expect(conditioner.process(x: -300, y: 0, rz: 0, at: time.at(1)).engaged == [.left])
    }

    @Test("A Shift release committed by the debouncer's deadline opens the window at that instant")
    func shiftReleaseDeadlineOpensWindow() throws {
        let time = Timeline()
        let tuning = HardwareTuning(shiftTransitionPuckSuppressionMs: 120)
        var debouncer = ButtonDebouncer(tuning: tuning)
        var conditioner = AxisConditioner(tuning: tuning)
        conditioner.observe(debouncer.process(mask: PhysicalButton.shift1.buttonMaskBit, at: time.at(0)))
        #expect(conditioner.nextDeadline == time.at(120))
        conditioner.advance(to: time.at(120))
        debouncer.process(mask: 0, at: time.at(200))
        #expect(conditioner.isSuppressing == false)

        let deadline = try #require(debouncer.nextDeadline)
        conditioner.observe(debouncer.advance(to: deadline))
        #expect(deadline == time.at(230))
        #expect(conditioner.nextDeadline == time.at(350))
    }

    @Test("update(tuning:at:) reschedules or closes the window and re-evaluates thresholds")
    func retune() {
        let time = Timeline()
        var conditioner = AxisConditioner(tuning: HardwareTuning(shiftTransitionPuckSuppressionMs: 300))
        conditioner.beginShiftTransition(at: time.at(0))
        conditioner.process(x: -240, y: 0, rz: 0, at: time.at(10))

        let shorter = conditioner.update(tuning: HardwareTuning(shiftTransitionPuckSuppressionMs: 120), at: time.at(50))
        #expect(shorter.isEmpty)
        #expect(conditioner.nextDeadline == time.at(120))

        let lowered = HardwareTuning(xyDiscreteEngage: 200, xyDiscreteRelease: 100, shiftTransitionPuckSuppressionMs: 0)
        let disabled = conditioner.update(tuning: lowered, at: time.at(60))
        #expect(disabled == AxisUpdate(engaged: [.left], suppressionLifted: true))
        #expect(conditioner.nextDeadline == nil)

        let raised = conditioner.update(
            tuning: HardwareTuning(xyDiscreteEngage: 400, xyDiscreteRelease: 250),
            at: time.at(70))
        #expect(raised == AxisUpdate(released: [.left]))
    }

    @Test("reset() returns to neutral and closes the window")
    func reset() {
        let time = Timeline()
        var conditioner = AxisConditioner(tuning: HardwareTuning(shiftTransitionPuckSuppressionMs: 120))
        conditioner.process(x: 500, y: -500, rz: 500, at: time.at(0))
        conditioner.beginShiftTransition(at: time.at(5))
        conditioner.reset()
        #expect(conditioner.engagedDirections.isEmpty)
        #expect(!conditioner.isSuppressing)
        #expect(conditioner.nextDeadline == nil)
        #expect(conditioner.rawValue(of: .x) == 0)
        #expect(conditioner.advance(to: time.at(1_000)).isEmpty)
        #expect(conditioner.process(x: 300, y: 0, rz: 0, at: time.at(1_001)).engaged == [.right])
    }
}
