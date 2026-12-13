import CoreGraphics
import SWSCKit
import SWSCRuntime
import Testing

private let keyA: UInt16 = 0x00
private let keyS: UInt16 = 0x01

private func event(_ kind: SyntheticEvent.Kind, _ modifiers: Set<KeyModifier> = [], at location: ScreenPoint? = nil)
    -> SyntheticEvent
{
    SyntheticEvent(kind: kind, modifiers: modifiers, location: location)
}

@MainActor
@Suite("CGEventSynthesizer: keyboard routing")
struct CGEventSynthesizerKeyboardTests {
    @Test func keyHoldPostsModifiersThenKeyWithMatchingFlags() {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.keyDown(KeyCombo(keyCode: keyA, modifiers: [.command])) == .posted(eventCount: 2))
        #expect(
            poster.take() == [
                event(.modifierDown(.command), [.command]),
                event(.keyDown(keyA), [.command]),
            ])
        #expect(synthesizer.keyUp(KeyCombo(keyCode: keyA, modifiers: [.command])) == .posted(eventCount: 2))
        #expect(
            poster.take() == [
                event(.keyUp(keyA), [.command]),
                event(.modifierUp(.command), []),
            ])
        #expect(synthesizer.tracker.isIdle)
    }

    @Test func duplicatePressAndUnmatchedReleasePostNothing() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(keyA, modifiers: [])
        _ = poster.take()
        #expect(synthesizer.keyDown(keyA, modifiers: []) == .noChange)
        #expect(synthesizer.keyUp(keyA, modifiers: []) == .noChange)
        #expect(poster.events.isEmpty)
        #expect(synthesizer.keyUp(keyA, modifiers: []) == .posted(eventCount: 1))
        #expect(synthesizer.keyUp(keyA, modifiers: []) == .noChange)
        #expect(poster.take() == [event(.keyUp(keyA))])
    }

    @Test func overlappingCombosShareTheModifier() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(keyA, modifiers: [.command])
        synthesizer.keyDown(keyS, modifiers: [.command])
        synthesizer.keyUp(keyA, modifiers: [.command])
        synthesizer.keyUp(keyS, modifiers: [.command])
        #expect(
            poster.take() == [
                event(.modifierDown(.command), [.command]),
                event(.keyDown(keyA), [.command]),
                event(.keyDown(keyS), [.command]),
                event(.keyUp(keyA), [.command]),
                event(.keyUp(keyS), [.command]),
                event(.modifierUp(.command), []),
            ])
    }

    @Test func keyTapWrapsTheKeyAndLeavesNothingHeld() {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.keyTap(KeyCombo(keyCode: keyS, modifiers: [.shift, .command])) == .posted(eventCount: 6))
        #expect(
            poster.take() == [
                event(.modifierDown(.command), [.command]),
                event(.modifierDown(.shift), [.command, .shift]),
                event(.keyDown(keyS), [.command, .shift]),
                event(.keyUp(keyS), [.command, .shift]),
                event(.modifierUp(.shift), [.command]),
                event(.modifierUp(.command), []),
            ])
        #expect(synthesizer.tracker.isIdle)
    }

    @Test func keyTapInsideAHeldModifierKeepsItsFlags() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(0x3B, modifiers: [])  // Control held on its own.
        _ = poster.take()
        synthesizer.keyTap(keyA, modifiers: [])
        #expect(poster.take() == [event(.keyDown(keyA), [.control]), event(.keyUp(keyA), [.control])])
        #expect(synthesizer.tracker.activeModifiers == [.control])
    }

    @Test func keyTapOfAHeldKeyIsSkipped() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(keyA, modifiers: [])
        _ = poster.take()
        #expect(synthesizer.keyTap(keyA, modifiers: []) == .noChange)
        #expect(poster.events.isEmpty)
    }
}

@MainActor
@Suite("CGEventSynthesizer: mouse buttons, motion, and scroll")
struct CGEventSynthesizerMouseTests {
    @Test func buttonHoldPostsDownAndUpAtTheCursor() {
        let (synthesizer, poster, _) = makeSynthesizer()
        let cursor = poster.cursor
        #expect(synthesizer.mouseDown(.right) == .posted(eventCount: 1))
        #expect(synthesizer.mouseDown(.right) == .noChange)
        #expect(synthesizer.mouseUp(.right) == .noChange)
        #expect(synthesizer.mouseUp(.right) == .posted(eventCount: 1))
        #expect(synthesizer.mouseUp(.right) == .noChange)
        #expect(
            poster.take() == [
                event(.mouseDown(.right, clickState: 1), at: cursor),
                event(.mouseUp(.right, clickState: 1), at: cursor),
            ])
    }

    @Test(arguments: [1, 2, 3])
    func clicksCountUpTheClickState(_ clickCount: Int) {
        let (synthesizer, poster, _) = makeSynthesizer()
        let cursor = poster.cursor
        #expect(synthesizer.mouseClick(.left, clickCount: clickCount) == .posted(eventCount: clickCount * 2))
        let expected = (1...clickCount).flatMap { state in
            [
                event(.mouseDown(.left, clickState: state), at: cursor),
                event(.mouseUp(.left, clickState: state), at: cursor),
            ]
        }
        #expect(poster.take() == expected)
        #expect(synthesizer.tracker.isIdle)
    }

    @Test(arguments: [0, -1, 4, Int.max])
    func outOfRangeClickCountsPostNothing(_ clickCount: Int) {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.mouseClick(.middle, clickCount: clickCount) == .noChange)
        #expect(poster.events.isEmpty)
    }

    @Test func clickOfAHeldButtonIsSkipped() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.mouseDown(.left)
        _ = poster.take()
        #expect(synthesizer.mouseClick(.left, clickCount: 1) == .noChange)
        #expect(synthesizer.mouseClick(.right, clickCount: 1) == .posted(eventCount: 2))
        #expect(synthesizer.tracker.isHeld(.left))
    }

    @Test func clicksCarryHeldModifierFlags() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(0x38, modifiers: [])  // Shift held on its own: shift-click.
        _ = poster.take()
        synthesizer.mouseClick(.left, clickCount: 1)
        #expect(poster.take().allSatisfy { $0.modifiers == [.shift] })
    }

    @Test func motionWithoutButtonsIsAMove() {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.moveMouse(deltaX: 10, deltaY: -5) == .posted(eventCount: 1))
        #expect(poster.take() == [event(.mouseMoved(deltaX: 10, deltaY: -5), at: ScreenPoint(x: 110, y: 195))])
    }

    @Test(arguments: MouseButton.allCases)
    func motionWhileAButtonIsHeldIsAButtonMatchedDrag(_ button: MouseButton) {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.mouseDown(button)
        synthesizer.moveMouse(deltaX: 3, deltaY: 4)
        synthesizer.moveMouse(deltaX: -1.25, deltaY: 0.75)
        synthesizer.mouseUp(button)
        synthesizer.moveMouse(deltaX: 1, deltaY: 0)
        #expect(
            poster.take() == [
                event(.mouseDown(button, clickState: 1), at: ScreenPoint(x: 100, y: 200)),
                event(.mouseDragged(button, deltaX: 3, deltaY: 4), at: ScreenPoint(x: 103, y: 204)),
                event(.mouseDragged(button, deltaX: -1, deltaY: 1), at: ScreenPoint(x: 101.75, y: 204.75)),
                event(.mouseUp(button, clickState: 1), at: ScreenPoint(x: 101.75, y: 204.75)),
                event(.mouseMoved(deltaX: 1, deltaY: 0), at: ScreenPoint(x: 102.75, y: 204.75)),
            ])
    }

    @Test func dragCarriesHeldModifierFlags() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(0x3A, modifiers: [])  // Option held on its own.
        synthesizer.mouseDown(.middle)
        _ = poster.take()
        synthesizer.moveMouse(deltaX: 2, deltaY: 2)
        #expect(
            poster.take() == [
                event(.mouseDragged(.middle, deltaX: 2, deltaY: 2), [.option], at: ScreenPoint(x: 102, y: 202))
            ])
    }

    @Test func motionIsClampedToTheDisplayButKeepsTheRequestedDelta() {
        let poster = RecordingEventPoster(cursor: ScreenPoint(x: 1915, y: 3))
        let (synthesizer, _, _) = makeSynthesizer(poster: poster)
        synthesizer.moveMouse(deltaX: 50, deltaY: -20)
        #expect(poster.take() == [event(.mouseMoved(deltaX: 50, deltaY: -20), at: ScreenPoint(x: 1919, y: 0))])
    }

    @Test func zeroOrInvalidMotionPostsNothing() {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.moveMouse(deltaX: 0, deltaY: 0) == .noChange)
        #expect(synthesizer.moveMouse(deltaX: .nan, deltaY: 1) == .noChange)
        #expect(synthesizer.moveMouse(deltaX: 1, deltaY: .infinity) == .noChange)
        #expect(poster.events.isEmpty)
    }

    @Test func scrollUnitsAndZeroDelta() {
        let (synthesizer, poster, _) = makeSynthesizer()
        #expect(synthesizer.scroll(deltaX: 0, deltaY: 3, unit: .line) == .posted(eventCount: 1))
        #expect(synthesizer.scroll(deltaX: -7, deltaY: 2, unit: .pixel) == .posted(eventCount: 1))
        #expect(synthesizer.scroll(deltaX: 0, deltaY: 0, unit: .line) == .noChange)
        #expect(
            poster.take() == [
                event(.scroll(deltaX: 0, deltaY: 3, unit: .line)),
                event(.scroll(deltaX: -7, deltaY: 2, unit: .pixel)),
            ])
    }
}

@MainActor
@Suite("CGEventSynthesizer: releaseAll and Accessibility gating")
struct CGEventSynthesizerSafetyTests {
    @Test func releaseAllPostsKeysThenButtonsThenModifiers() {
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.keyDown(keyS, modifiers: [.shift])
        synthesizer.mouseDown(.left)
        synthesizer.keyDown(keyA, modifiers: [.command])
        _ = poster.take()
        #expect(synthesizer.releaseAll() == .posted(eventCount: 5))
        #expect(
            poster.take() == [
                event(.keyUp(keyA), [.command, .shift]),
                event(.keyUp(keyS), [.command, .shift]),
                event(.mouseUp(.left, clickState: 1), [.command, .shift], at: ScreenPoint(x: 100, y: 200)),
                event(.modifierUp(.command), [.shift]),
                event(.modifierUp(.shift), []),
            ])
        #expect(synthesizer.tracker.isIdle)
        #expect(synthesizer.releaseAll() == .noChange)
        #expect(poster.events.isEmpty)
    }

    @Test func untrustedPressesAreNeitherPostedNorTracked() {
        let (synthesizer, poster, _) = makeSynthesizer(trusted: false)
        #expect(synthesizer.keyDown(keyA, modifiers: [.command]) == .accessibilityNotTrusted)
        #expect(synthesizer.keyTap(keyA, modifiers: []) == .accessibilityNotTrusted)
        #expect(synthesizer.mouseDown(.left) == .accessibilityNotTrusted)
        #expect(synthesizer.mouseClick(.left, clickCount: 1) == .accessibilityNotTrusted)
        #expect(synthesizer.moveMouse(deltaX: 1, deltaY: 1) == .accessibilityNotTrusted)
        #expect(synthesizer.scroll(deltaX: 0, deltaY: 1, unit: .line) == .accessibilityNotTrusted)
        #expect(poster.events.isEmpty)
        #expect(synthesizer.tracker.isIdle)
        #expect(synthesizer.accessibilityStatus == .notTrusted)
        #expect(synthesizer.accessibilityStatus.guidance?.contains("Accessibility") == true)
        #expect(synthesizer.releaseAll() == .noChange)
    }

    @Test func releasesAfterRevocationStillClearStateAndArePostedBestEffort() {
        let (synthesizer, poster, access) = makeSynthesizer()
        synthesizer.keyDown(keyA, modifiers: [.control])
        synthesizer.mouseDown(.right)
        synthesizer.keyDown(keyS, modifiers: [])
        _ = poster.take()
        access.isTrusted = false
        #expect(synthesizer.keyUp(keyS, modifiers: []) == .accessibilityNotTrusted)
        #expect(poster.take() == [event(.keyUp(keyS), [.control])])
        #expect(synthesizer.releaseAll() == .accessibilityNotTrusted)
        #expect(
            poster.take().map(\.kind) == [
                .keyUp(keyA), .mouseUp(.right, clickState: 1), .modifierUp(.control),
            ])
        #expect(synthesizer.tracker.isIdle)
        // Once access is back, a new press posts a fresh down.
        access.isTrusted = true
        #expect(synthesizer.keyDown(keyA, modifiers: []) == .posted(eventCount: 1))
    }

    @Test func mouseUpAfterRevocationIsBestEffort() {
        let (synthesizer, poster, access) = makeSynthesizer()
        synthesizer.mouseDown(.middle)
        _ = poster.take()
        access.isTrusted = false
        #expect(synthesizer.mouseUp(.middle) == .accessibilityNotTrusted)
        #expect(poster.take().map(\.kind) == [.mouseUp(.middle, clickState: 1)])
        #expect(synthesizer.tracker.isIdle)
    }

    @Test func statusChangesAreReportedOnce() {
        let (synthesizer, _, access) = makeSynthesizer()
        var reported: [AccessibilityStatus] = []
        synthesizer.onAccessibilityStatusChange = { reported.append($0) }
        #expect(synthesizer.accessibilityStatus == .unknown)
        #expect(synthesizer.refreshAccessibilityStatus() == .trusted)
        synthesizer.keyTap(keyA, modifiers: [])
        access.isTrusted = false
        synthesizer.keyTap(keyA, modifiers: [])
        synthesizer.keyTap(keyA, modifiers: [])
        access.isTrusted = true
        synthesizer.scroll(deltaX: 0, deltaY: 1, unit: .line)
        #expect(reported == [.trusted, .notTrusted, .trusted])
        #expect(AccessibilityStatus.trusted.guidance == nil)
    }

    @Test func refreshingStatusPostsNothing() {
        let (synthesizer, poster, access) = makeSynthesizer(trusted: false)
        #expect(synthesizer.refreshAccessibilityStatus() == .notTrusted)
        #expect(access.checks == 1)
        #expect(poster.events.isEmpty)
        #expect(poster.cursorReads == 0)
    }

    @Test func continuousMouseWithHeldButtonLifecycle() {
        // `continuousMouse` with `holdMouseButton: middle`: deflect, drag over several ticks,
        // then the device disconnects mid-drag and the runtime calls releaseAll().
        let (synthesizer, poster, _) = makeSynthesizer()
        synthesizer.mouseDown(.middle)
        for _ in 0..<3 {
            synthesizer.moveMouse(deltaX: 4, deltaY: 0)
        }
        synthesizer.releaseAll()
        let kinds = poster.take().map(\.kind)
        #expect(
            kinds == [
                .mouseDown(.middle, clickState: 1),
                .mouseDragged(.middle, deltaX: 4, deltaY: 0),
                .mouseDragged(.middle, deltaX: 4, deltaY: 0),
                .mouseDragged(.middle, deltaX: 4, deltaY: 0),
                .mouseUp(.middle, clickState: 1),
            ])
        #expect(poster.cursor == ScreenPoint(x: 112, y: 200))
    }
}

@MainActor
@Suite("EventSynthesizing fake")
struct FakeEventSynthesizerTests {
    /// Drives any synthesizer through the protocol, as runtime components will.
    private func playHoldAndRelease(on synthesizer: any EventSynthesizing) {
        let combo = KeyCombo(keyCode: keyA, modifiers: [.command])
        synthesizer.keyDown(combo)
        synthesizer.keyDown(combo)
        synthesizer.mouseDown(.left)
        synthesizer.releaseAll()
        synthesizer.keyUp(combo)
    }

    @Test func fakeFollowsTheSameTrackingRules() {
        let fake = FakeEventSynthesizer()
        playHoldAndRelease(on: fake)
        #expect(
            fake.transitions == [
                .modifierDown(.command), .keyDown(keyA), .mouseDown(.left),
                .keyUp(keyA), .mouseUp(.left), .modifierUp(.command),
            ])
        #expect(fake.calls.last == .keyUp(keyA, [.command]))
        #expect(fake.tracker.isIdle)

        let (synthesizer, poster, _) = makeSynthesizer()
        playHoldAndRelease(on: synthesizer)
        #expect(poster.events.count == fake.transitions.count)
    }
}
