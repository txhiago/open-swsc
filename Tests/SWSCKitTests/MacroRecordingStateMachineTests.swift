// Pure offline unit tests for Stage 6.1 `MacroRecordingStateMachine` and `MappingEngine` output suppression.

import Foundation
import Testing

@testable import SWSCKit

@Suite("MacroRecordingStateMachine")
struct MacroRecordingStateMachineTests {
    private static let profileID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let t0 = ContinuousClock.now

    private static func at(_ ms: Int) -> ContinuousClock.Instant {
        t0 + .milliseconds(ms)
    }

    private static func key(
        _ kind: CapturedKeyEvent.Kind,
        _ keyCode: UInt16,
        modifiers: [KeyModifier] = [],
        isAutoRepeat: Bool = false,
        ms: Int
    ) -> CapturedKeyEvent {
        CapturedKeyEvent(
            kind: kind, keyCode: keyCode, modifiers: modifiers, isAutoRepeat: isAutoRepeat, instant: at(ms))
    }

    @Test("Happy path: REC -> target button -> keystrokes with real-time delays -> REC commits valid macro")
    func happyPathRealTimeDelays() throws {
        var sm = MacroRecordingStateMachine()
        #expect(sm.phase == .idle)
        #expect(!sm.isActive)
        #expect(sm.ledOverride == nil)
        #expect(sm.nextDeadline == nil)

        // 1. Press REC -> awaitingTarget
        let enter = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        #expect(enter == .enteredAwaitingTarget(profileID: Self.profileID))
        #expect(sm.phase == .awaitingTarget(profileID: Self.profileID))
        #expect(sm.isActive)
        #expect(sm.ledModes == [.solid, .solid, .solid, .solid, .solid, .solid, .fastBlink])
        #expect(sm.ledOverride?.slotValues == [1, 1, 1, 1, 1, 1, 2])
        #expect(sm.nextDeadline == Self.at(30_000))

        // 2. Press Button 3 on Switch 2 + Shift 1 -> recording
        let layer = LayerKey(position: .position2, shiftMask: .shift1)
        let target = MacroRecordingTarget(profileID: Self.profileID, layer: layer, button: .button3)
        let start = sm.pressButton(.button3, in: layer, at: Self.at(500))
        #expect(start == .startedRecording(target: target))
        #expect(sm.phase == .recording(target: target, stepCount: 0))
        #expect(sm.ledModes == [.off, .off, .fastBlink, .off, .off, .off, .solid])
        #expect(sm.ledOverride?.slotValues == [0, 0, 2, 0, 0, 0, 1])

        // 3. Record Cmd+C (down at 1000ms, up at 1045ms) then V (down at 1125ms, up at 1160ms)
        #expect(
            sm.recordKeyEvent(Self.key(.keyDown, 8, modifiers: [.command], ms: 1_000)) == .recordedStep(stepCount: 1))
        #expect(sm.recordKeyEvent(Self.key(.keyUp, 8, modifiers: [.command], ms: 1_045)) == .recordedStep(stepCount: 3))
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 9, ms: 1_125)) == .recordedStep(stepCount: 5))
        #expect(sm.recordKeyEvent(Self.key(.keyUp, 9, ms: 1_160)) == .recordedStep(stepCount: 7))

        // 4. Press REC again -> commits macro and returns to idle
        let committed = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(1_200))
        guard case let .committed(committedTarget, macro) = committed else {
            Issue.record("Expected committed macro, got \(committed)")
            return
        }
        #expect(committedTarget == target)
        #expect(macro.name == "Recorded Button 3")
        #expect(macro.playbackMode == .playOnce)
        #expect(macro.overlapPolicy == .cancelPrevious)
        #expect(
            macro.steps == [
                .keyDown(keyCode: 8, modifiers: [.command]),
                .delay(milliseconds: 45),
                .keyUp(keyCode: 8, modifiers: [.command]),
                .delay(milliseconds: 80),
                .keyDown(keyCode: 9, modifiers: []),
                .delay(milliseconds: 35),
                .keyUp(keyCode: 9, modifiers: []),
            ])
        try macro.validate()
        let encoded = try JSONEncoder().encode(macro)
        #expect(try JSONDecoder().decode(MacroDefinition.self, from: encoded) == macro)

        #expect(sm.phase == .idle)
        #expect(!sm.isActive)
        #expect(sm.ledOverride == nil)
        #expect(sm.nextDeadline == nil)
        #expect(sm.recordedSteps.isEmpty)
    }

    @Test("Every eligible target button emits valid LED modes (0, 1, 2 only; never firmware-rejected 3)")
    func ledModesNeverEmitValue3() {
        for (slot, button) in MacroRecordingStateMachine.eligibleTargetButtons.enumerated() {
            var sm = MacroRecordingStateMachine()
            _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
            let awaitingSlots = sm.ledOverride?.slotValues ?? []
            #expect(awaitingSlots.count == HardwareConstants.ledSlotCount)
            #expect(awaitingSlots.allSatisfy { HardwareConstants.ledFirmwareValueRange.contains($0) })
            #expect(!awaitingSlots.contains(3))

            _ = sm.pressButton(button, in: LayerKey(position: .position1), at: Self.at(100))
            let recordingSlots = sm.ledOverride?.slotValues ?? []
            #expect(recordingSlots.count == HardwareConstants.ledSlotCount)
            #expect(recordingSlots.allSatisfy { HardwareConstants.ledFirmwareValueRange.contains($0) })
            #expect(!recordingSlots.contains(3))
            #expect(recordingSlots[slot] == LEDMode.fastBlink.wireValue)
            #expect(recordingSlots[HardwareConstants.recLEDSlot] == LEDMode.solid.wireValue)
            for other in 0..<6 where other != slot {
                #expect(recordingSlots[other] == LEDMode.off.wireValue)
            }
        }
    }

    @Test("Multi-shift targets and switch positions are preserved; Zoom +/- are ignored")
    func multiShiftAndIneligibleTargets() {
        var sm = MacroRecordingStateMachine()
        #expect(sm.pressRec(activeProfileID: nil, at: Self.at(0)) == .none)
        #expect(sm.phase == .idle)

        #expect(
            sm.pressRec(activeProfileID: Self.profileID, at: Self.at(10))
                == .enteredAwaitingTarget(profileID: Self.profileID))
        let multiShift = LayerKey(position: .position3, shiftMask: [.shift1, .shift3])
        #expect(sm.pressButton(.zoomIn, in: multiShift, at: Self.at(20)) == .none)
        #expect(sm.pressButton(.zoomOut, in: multiShift, at: Self.at(30)) == .none)
        #expect(sm.phase == .awaitingTarget(profileID: Self.profileID))

        let target = MacroRecordingTarget(profileID: Self.profileID, layer: multiShift, button: .button6)
        #expect(sm.pressButton(.button6, in: multiShift, at: Self.at(40)) == .startedRecording(target: target))
        // Other buttons during recording are suppressed.
        #expect(sm.pressButton(.button1, in: multiShift, at: Self.at(50)) == .none)
        #expect(sm.pressButton(.zoomIn, in: multiShift, at: Self.at(60)) == .none)
        #expect(sm.phase == .recording(target: target, stepCount: 0))
    }

    @Test("Fixed delay mode inserts configured delay and omits delays when 0 ms")
    func fixedDelayMode() {
        var fixed = MacroRecordingStateMachine(
            settings: MacroRecordingSettings(delayMode: .fixed, fixedDelayMilliseconds: 25)
        )
        _ = fixed.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = fixed.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))
        _ = fixed.recordKeyEvent(Self.key(.keyDown, 0, ms: 100))
        _ = fixed.recordKeyEvent(Self.key(.keyUp, 0, ms: 900))
        if case let .committed(_, macro) = fixed.pressRec(activeProfileID: Self.profileID, at: Self.at(1_000)) {
            #expect(
                macro.steps == [
                    .keyDown(keyCode: 0, modifiers: []),
                    .delay(milliseconds: 25),
                    .keyUp(keyCode: 0, modifiers: []),
                ])
        } else {
            Issue.record("Expected committed macro in fixed delay mode")
        }

        var zeroDelay = MacroRecordingStateMachine(
            settings: MacroRecordingSettings(delayMode: .fixed, fixedDelayMilliseconds: 0)
        )
        _ = zeroDelay.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = zeroDelay.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))
        _ = zeroDelay.recordKeyEvent(Self.key(.keyDown, 0, ms: 100))
        _ = zeroDelay.recordKeyEvent(Self.key(.keyUp, 0, ms: 500))
        if case let .committed(_, macro) = zeroDelay.pressRec(activeProfileID: Self.profileID, at: Self.at(600)) {
            #expect(
                macro.steps == [
                    .keyDown(keyCode: 0, modifiers: []),
                    .keyUp(keyCode: 0, modifiers: []),
                ])
        } else {
            Issue.record("Expected committed macro in 0 ms fixed delay mode")
        }
    }

    @Test("Filters auto-repeats, orphan leading keyUps, implicit fn on arrows/F-keys, and balances held keys on finish")
    func keyboardSanitizationAndBalancing() {
        var sm = MacroRecordingStateMachine(
            settings: MacroRecordingSettings(delayMode: .fixed, fixedDelayMilliseconds: 0)
        )
        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = sm.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))

        // Orphan keyUp (held before recording started) is ignored.
        #expect(sm.recordKeyEvent(Self.key(.keyUp, 12, ms: 50)) == .none)

        // Arrow key with macOS implicit .function flag strips .function, preserves .shift.
        #expect(
            sm.recordKeyEvent(Self.key(.keyDown, 123, modifiers: [.function, .shift], ms: 100))
                == .recordedStep(stepCount: 1))
        // Auto-repeat and duplicate keyDown while held are ignored.
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 123, modifiers: [.shift], isAutoRepeat: true, ms: 150)) == .none)
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 123, modifiers: [.shift], ms: 160)) == .none)
        // Release after modifier dropped still emits balanced original [.shift].
        #expect(sm.recordKeyEvent(Self.key(.keyUp, 123, modifiers: [], ms: 200)) == .recordedStep(stepCount: 2))

        // Regular key keeps explicit .function modifier and canonical order.
        #expect(
            sm.recordKeyEvent(Self.key(.keyDown, 0, modifiers: [.function, .command, .command], ms: 300))
                == .recordedStep(stepCount: 3))
        // Hold another key and press REC before releasing either -> auto-balanced in reverse order.
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 1, modifiers: [.option], ms: 350)) == .recordedStep(stepCount: 4))

        guard case let .committed(_, macro) = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(400)) else {
            Issue.record("Expected committed macro")
            return
        }
        #expect(
            macro.steps == [
                .keyDown(keyCode: 123, modifiers: [.shift]),
                .keyUp(keyCode: 123, modifiers: [.shift]),
                .keyDown(keyCode: 0, modifiers: [.command, .function]),
                .keyDown(keyCode: 1, modifiers: [.option]),
                .keyUp(keyCode: 1, modifiers: [.option]),
                .keyUp(keyCode: 0, modifiers: [.command, .function]),
            ])
    }

    @Test("Empty recording guard and REC cancel during awaitingTarget")
    func emptyRecordingAndRecCancel() {
        var sm = MacroRecordingStateMachine()
        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        #expect(
            sm.pressRec(activeProfileID: Self.profileID, at: Self.at(100)) == .cancelled(reason: .userCancelledWithRec))
        #expect(sm.phase == .idle)

        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(200))
        _ = sm.pressButton(.button2, in: LayerKey(position: .position1), at: Self.at(300))
        #expect(sm.pressRec(activeProfileID: Self.profileID, at: Self.at(400)) == .cancelled(reason: .emptyRecording))
        #expect(sm.phase == .idle)
    }

    @Test("Escape cancels recording when enabled; modified Escape or disabled setting records Escape")
    func escapeBehavior() {
        var cancelling = MacroRecordingStateMachine(settings: MacroRecordingSettings(cancelOnEscape: true))
        _ = cancelling.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = cancelling.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))
        _ = cancelling.recordKeyEvent(Self.key(.keyDown, 0, ms: 50))
        // Cmd+Escape is recorded rather than cancelling.
        #expect(
            cancelling.recordKeyEvent(Self.key(.keyDown, 53, modifiers: [.command], ms: 80))
                == .recordedStep(stepCount: 3))
        // Plain Escape cancels cleanly.
        #expect(
            cancelling.recordKeyEvent(Self.key(.keyDown, 53, ms: 100)) == .cancelled(reason: .userCancelledWithEscape))
        #expect(cancelling.phase == .idle)

        var recordingEscape = MacroRecordingStateMachine(
            settings: MacroRecordingSettings(delayMode: .fixed, fixedDelayMilliseconds: 0, cancelOnEscape: false)
        )
        _ = recordingEscape.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = recordingEscape.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))
        #expect(recordingEscape.recordKeyEvent(Self.key(.keyDown, 53, ms: 100)) == .recordedStep(stepCount: 1))
        #expect(recordingEscape.recordKeyEvent(Self.key(.keyUp, 53, ms: 120)) == .recordedStep(stepCount: 2))
        if case let .committed(_, macro) = recordingEscape.pressRec(activeProfileID: Self.profileID, at: Self.at(200)) {
            #expect(macro.steps == [.keyDown(keyCode: 53, modifiers: []), .keyUp(keyCode: 53, modifiers: [])])
        } else {
            Issue.record("Expected committed macro containing Escape")
        }
    }

    @Test("Timeout cancels awaitingTarget and recording, and resets on every key event")
    func timeoutAndExplicitCancellation() {
        var sm = MacroRecordingStateMachine(settings: MacroRecordingSettings(timeoutSeconds: 10))
        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        #expect(sm.advance(to: Self.at(9_999)) == .none)
        #expect(sm.advance(to: Self.at(10_000)) == .cancelled(reason: .timeout))
        #expect(sm.phase == .idle)

        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(20_000))
        _ = sm.pressButton(.button4, in: LayerKey(position: .position1), at: Self.at(25_000))
        // Keystroke at 32s extends timeout to 42s.
        _ = sm.recordKeyEvent(Self.key(.keyDown, 0, ms: 32_000))
        #expect(sm.advance(to: Self.at(41_999)) == .none)
        #expect(sm.advance(to: Self.at(42_000)) == .cancelled(reason: .timeout))
        #expect(sm.phase == .idle)

        // Explicit cancel reasons and idle no-op.
        #expect(sm.cancel(reason: .deviceDisconnected) == .none)
        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(50_000))
        #expect(sm.cancel(reason: .systemSleep) == .cancelled(reason: .systemSleep))
        #expect(sm.phase == .idle)
    }

    @Test("Real-time delays clamp at 60_000 ms and maxSteps preserves room for balanced keyUp")
    func clampingAndMaxSteps() throws {
        var sm = MacroRecordingStateMachine(
            settings: MacroRecordingSettings(delayMode: .realTime, timeoutSeconds: 120), maxSteps: 4)
        _ = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(0))
        _ = sm.pressButton(.button1, in: LayerKey(position: .position1), at: Self.at(10))
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 0, ms: 1_000)) == .recordedStep(stepCount: 1))
        // 90_000 ms later clamps delay to 60_000 ms.
        #expect(sm.recordKeyEvent(Self.key(.keyUp, 0, ms: 91_000)) == .recordedStep(stepCount: 3))
        // Only 1 step left in budget (maxSteps = 4), so another keyDown (needing delay + down + up) is skipped.
        #expect(sm.recordKeyEvent(Self.key(.keyDown, 1, ms: 91_100)) == .none)

        guard case let .committed(_, macro) = sm.pressRec(activeProfileID: Self.profileID, at: Self.at(91_200)) else {
            Issue.record("Expected committed macro")
            return
        }
        #expect(
            macro.steps == [
                .keyDown(keyCode: 0, modifiers: []),
                .delay(milliseconds: 60_000),
                .keyUp(keyCode: 0, modifiers: []),
            ])
        try macro.validate()
    }

    @Test("MappingEngine output suppression releases active holds, silences output, and keeps committed edges live")
    func mappingEngineOutputSuppression() throws {
        let base = LayerKey(position: .position1)
        let profile = Profile(
            name: "Test",
            layers: [
                base: Layer(buttons: [
                    .button1: ButtonBinding(action: .keyHold(KeyCombo(keyCode: 0))),
                    .button2: ButtonBinding(action: .keyTap(KeyCombo(keyCode: 1))),
                ])
            ]
        )
        var engine = MappingEngine(profile: profile, recButtonMode: .macroRecorder)
        let t0 = Self.at(0)

        func makeReport(_ buttons: [PhysicalButton]) throws -> InputReport {
            let mask = buttons.reduce(UInt16(0)) { $0 | $1.buttonMaskBit }
            let payload = (UInt64(mask & 0xFFF) << 32) | (UInt64(3) << 44)
            let bytes = [UInt8(0x01)] + (0..<6).map { UInt8(truncatingIfNeeded: payload >> UInt64(8 * $0)) }
            return try InputReport(bytes: bytes)
        }

        // Hold button1 normally.
        let r1 = engine.process(report: try makeReport([.button1]), at: t0)
        #expect(r1.actions == [.keyDown(KeyCombo(keyCode: 0))])

        // Suppress output -> boundary releases hold and cancels macros.
        let suppressed = engine.setOutputSuppressed(true)
        #expect(engine.isOutputSuppressed)
        #expect(suppressed.actions == [.keyUp(KeyCombo(keyCode: 0)), .cancelAllMacros])

        // Pressing Shift 1 + Button 2 while suppressed emits NO actions, but updates layer and delivers committed edges.
        let r2 = engine.process(report: try makeReport([.shift1, .button2]), at: t0 + .milliseconds(10))
        #expect(r2.actions.isEmpty)
        #expect(r2.layer == LayerKey(position: .position1, shiftMask: .shift1))
        #expect(r2.committedButtonEdges.contains(where: { $0.button == .button2 && $0.kind == .pressed }))

        // Lifting suppression keeps currently held Button 2 inert until released.
        let resumed = engine.setOutputSuppressed(false)
        #expect(!engine.isOutputSuppressed)
        #expect(resumed.actions.isEmpty)
        let r3 = engine.process(report: try makeReport([]), at: t0 + .milliseconds(50))
        #expect(r3.actions.isEmpty)
    }
}
