import SWSCKit
import SWSCRuntime
import Testing

private let keyA: UInt16 = 0x00
private let keyB: UInt16 = 0x0B
private let keyS: UInt16 = 0x01
private let leftShiftKey: UInt16 = 0x38
private let rightShiftKey: UInt16 = 0x3C
private let leftCommandKey: UInt16 = 0x37

@Suite("ActiveOutputTracker: keys and modifiers")
struct ActiveOutputTrackerKeyTests {
    @Test func plainKeyHold() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.isIdle)
        #expect(tracker.pressKey(keyA, modifiers: []) == [.keyDown(keyA)])
        #expect(tracker.activeKeys == [keyA])
        #expect(!tracker.isIdle)
        #expect(tracker.releaseKey(keyA, modifiers: []) == [.keyUp(keyA)])
        #expect(tracker.isIdle)
    }

    @Test func comboPressesModifiersBeforeKeyAndReleasesThemAfter() {
        var tracker = ActiveOutputTracker()
        #expect(
            tracker.pressKey(keyA, modifiers: [.shift, .command]) == [
                .modifierDown(.command), .modifierDown(.shift), .keyDown(keyA),
            ])
        #expect(tracker.activeModifiers == [.command, .shift])
        #expect(
            tracker.releaseKey(keyA, modifiers: [.shift, .command]) == [
                .keyUp(keyA), .modifierUp(.shift), .modifierUp(.command),
            ])
        #expect(tracker.isIdle)
    }

    @Test func duplicatePressDoesNotEmitASecondDown() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.pressKey(keyA, modifiers: []) == [.keyDown(keyA)])
        #expect(tracker.pressKey(keyA, modifiers: []) == [])
        #expect(tracker.holdCount(ofKey: keyA) == 2)
        #expect(tracker.releaseKey(keyA, modifiers: []) == [])
        #expect(tracker.isHeld(key: keyA))
        #expect(tracker.releaseKey(keyA, modifiers: []) == [.keyUp(keyA)])
        #expect(tracker.isIdle)
    }

    @Test func overlappingHoldsShareAModifierUntilTheLastRelease() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.pressKey(keyA, modifiers: [.command]) == [.modifierDown(.command), .keyDown(keyA)])
        #expect(tracker.pressKey(keyB, modifiers: [.command]) == [.keyDown(keyB)])
        #expect(tracker.holdCount(of: .command) == 2)
        #expect(tracker.releaseKey(keyA, modifiers: [.command]) == [.keyUp(keyA)])
        #expect(tracker.activeModifiers == [.command])
        #expect(tracker.releaseKey(keyB, modifiers: [.command]) == [.keyUp(keyB), .modifierUp(.command)])
        #expect(tracker.isIdle)
    }

    @Test func overlappingHoldsReleasedInPressOrder() {
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(keyA, modifiers: [.command])
        _ = tracker.pressKey(keyB, modifiers: [.command, .shift])
        #expect(tracker.releaseKey(keyB, modifiers: [.command, .shift]) == [.keyUp(keyB), .modifierUp(.shift)])
        #expect(tracker.releaseKey(keyA, modifiers: [.command]) == [.keyUp(keyA), .modifierUp(.command)])
        #expect(tracker.isIdle)
    }

    @Test func sameKeyWithDifferentModifiersReleasesTheMatchingHold() {
        // Button 1 holds Cmd+A, button 2 holds plain A; button 1 is released first.
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(keyA, modifiers: [.command])
        #expect(tracker.pressKey(keyA, modifiers: []) == [])
        #expect(tracker.releaseKey(keyA, modifiers: [.command]) == [.modifierUp(.command)])
        #expect(tracker.activeKeys == [keyA])
        #expect(tracker.activeModifiers.isEmpty)
        #expect(tracker.releaseKey(keyA, modifiers: []) == [.keyUp(keyA)])
        #expect(tracker.isIdle)
    }

    @Test func mismatchedReleaseModifiersReleaseOnlyWhatTheHoldPressed() {
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(keyA, modifiers: [.command])
        _ = tracker.pressKey(keyB, modifiers: [.shift])
        // A release that names the wrong modifiers ends the oldest hold of A and releases Cmd, not Shift.
        #expect(tracker.releaseKey(keyA, modifiers: [.shift]) == [.keyUp(keyA), .modifierUp(.command)])
        #expect(tracker.activeModifiers == [.shift])
        #expect(tracker.activeKeys == [keyB])
    }

    @Test func unmatchedReleasesAreIgnoredWithoutUnderflow() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.releaseKey(keyA, modifiers: [.command]) == [])
        #expect(tracker.releaseMouseButton(.left) == [])
        #expect(tracker.isIdle)
        _ = tracker.pressKey(keyA, modifiers: [])
        #expect(tracker.releaseKey(keyA, modifiers: []) == [.keyUp(keyA)])
        #expect(tracker.releaseKey(keyA, modifiers: []) == [])
        #expect(tracker.holdCount(ofKey: keyA) == 0)
        #expect(tracker.pressKey(keyA, modifiers: []) == [.keyDown(keyA)])
    }

    @Test func modifierKeyCodesHoldTheModifier() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.pressKey(leftShiftKey, modifiers: []) == [.modifierDown(.shift)])
        #expect(tracker.activeKeys.isEmpty)
        #expect(tracker.activeModifiers == [.shift])
        #expect(tracker.isHeld(key: leftShiftKey))
        // A combo that also needs Shift shares the hold.
        #expect(tracker.pressKey(keyA, modifiers: [.shift]) == [.keyDown(keyA)])
        #expect(tracker.releaseKey(leftShiftKey, modifiers: []) == [])
        #expect(tracker.releaseKey(keyA, modifiers: [.shift]) == [.keyUp(keyA), .modifierUp(.shift)])
        #expect(tracker.isIdle)
    }

    @Test func rightHandModifierKeyCodesMapToTheSameModifier() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.pressKey(rightShiftKey, modifiers: []) == [.modifierDown(.shift)])
        #expect(tracker.pressKey(leftShiftKey, modifiers: []) == [])
        #expect(tracker.releaseKey(rightShiftKey, modifiers: []) == [])
        #expect(tracker.releaseKey(leftShiftKey, modifiers: []) == [.modifierUp(.shift)])
    }

    @Test(
        arguments: [
            (UInt16(0x37), KeyModifier.command), (0x36, .command), (0x38, .shift), (0x3C, .shift),
            (0x3A, .option), (0x3D, .option), (0x3B, .control), (0x3E, .control), (0x3F, .function),
        ] as [(UInt16, KeyModifier)])
    func modifierKeyCodeTable(_ keyCode: UInt16, _ modifier: KeyModifier) {
        #expect(KeyModifier(virtualKeyCode: keyCode) == modifier)
        #expect(KeyModifier(virtualKeyCode: modifier.virtualKeyCode) == modifier)
    }

    @Test(arguments: [UInt16(0x00), 0x39, 0x35, 0x7B, 0xFFFF])
    func nonModifierKeyCodes(_ keyCode: UInt16) {
        #expect(KeyModifier(virtualKeyCode: keyCode) == nil)
    }
}

@Suite("ActiveOutputTracker: taps")
struct ActiveOutputTrackerTapTests {
    @Test func tapWrapsTheKeyInItsModifiers() {
        let tracker = ActiveOutputTracker()
        #expect(
            tracker.tapTransitions(keyS, modifiers: [.shift, .command]) == [
                .modifierDown(.command), .modifierDown(.shift), .keyDown(keyS), .keyUp(keyS),
                .modifierUp(.shift), .modifierUp(.command),
            ])
    }

    @Test func tapKeepsAlreadyHeldModifiersHeld() {
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(leftCommandKey, modifiers: [])
        let before = tracker
        #expect(
            tracker.tapTransitions(keyS, modifiers: [.command, .shift]) == [
                .modifierDown(.shift), .keyDown(keyS), .keyUp(keyS), .modifierUp(.shift),
            ])
        #expect(tracker == before)
    }

    @Test func tapOfAHeldKeyIsSkipped() {
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(keyA, modifiers: [])
        #expect(tracker.tapTransitions(keyA, modifiers: [.command]) == [])
    }

    @Test func tapOfAModifierKey() {
        var tracker = ActiveOutputTracker()
        #expect(
            tracker.tapTransitions(leftShiftKey, modifiers: [.command]) == [
                .modifierDown(.command), .modifierDown(.shift), .modifierUp(.shift), .modifierUp(.command),
            ])
        _ = tracker.pressKey(keyA, modifiers: [.shift])
        #expect(tracker.tapTransitions(rightShiftKey, modifiers: []) == [])
    }
}

@Suite("ActiveOutputTracker: mouse buttons and releaseAll")
struct ActiveOutputTrackerMouseTests {
    @Test func mouseButtonHoldsAreReferenceCounted() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.pressMouseButton(.right) == [.mouseDown(.right)])
        #expect(tracker.pressMouseButton(.right) == [])
        #expect(tracker.holdCount(of: .right) == 2)
        #expect(tracker.releaseMouseButton(.right) == [])
        #expect(tracker.isHeld(.right))
        #expect(tracker.releaseMouseButton(.right) == [.mouseUp(.right)])
        #expect(tracker.releaseMouseButton(.right) == [])
        #expect(tracker.isIdle)
    }

    @Test func dragButtonFollowsDeclarationOrder() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.dragButton == nil)
        _ = tracker.pressMouseButton(.button5)
        #expect(tracker.dragButton == .button5)
        _ = tracker.pressMouseButton(.middle)
        #expect(tracker.dragButton == .middle)
        _ = tracker.pressMouseButton(.right)
        #expect(tracker.dragButton == .right)
        #expect(tracker.activeMouseButtons == [.right, .middle, .button5])
        _ = tracker.releaseMouseButton(.right)
        #expect(tracker.dragButton == .middle)
    }

    @Test func releaseAllOrderIsKeysThenMouseButtonsThenModifiers() {
        var tracker = ActiveOutputTracker()
        _ = tracker.pressKey(keyB, modifiers: [.option])
        _ = tracker.pressMouseButton(.middle)
        _ = tracker.pressKey(keyA, modifiers: [.command, .shift])
        _ = tracker.pressKey(keyA, modifiers: [])
        _ = tracker.pressKey(0x3B, modifiers: [])  // Control key held on its own.
        _ = tracker.pressMouseButton(.left)
        _ = tracker.pressMouseButton(.left)
        #expect(
            tracker.releaseAll() == [
                .keyUp(keyA), .keyUp(keyB),
                .mouseUp(.left), .mouseUp(.middle),
                .modifierUp(.command), .modifierUp(.shift), .modifierUp(.option), .modifierUp(.control),
            ])
        #expect(tracker.isIdle)
        #expect(tracker == ActiveOutputTracker())
    }

    @Test func releaseAllIsIdempotent() {
        var tracker = ActiveOutputTracker()
        #expect(tracker.releaseAll() == [])
        _ = tracker.pressKey(keyA, modifiers: [.function])
        #expect(tracker.releaseAll().count == 2)
        #expect(tracker.releaseAll() == [])
        // A release after releaseAll is unmatched and ignored.
        #expect(tracker.releaseKey(keyA, modifiers: [.function]) == [])
        // A fresh press after releaseAll emits a down again.
        #expect(tracker.pressKey(keyA, modifiers: []) == [.keyDown(keyA)])
    }

    @Test func randomizedSequencesNeverLeaveAnythingHeld() throws {
        // Deterministic pseudo-random press/release interleavings: every down has exactly one up.
        var generator = SplitMix64(seed: 0x5157_5343)
        let keys: [UInt16] = [keyA, keyB, keyS, leftShiftKey, rightShiftKey, leftCommandKey]
        let modifierSets: [[KeyModifier]] = [[], [.command], [.shift], [.command, .shift], [.option, .control]]
        for _ in 0..<200 {
            var tracker = ActiveOutputTracker()
            var transitions: [OutputTransition] = []
            var pressed: [(UInt16, [KeyModifier])] = []
            var pressedButtons: [MouseButton] = []
            for _ in 0..<30 {
                switch generator.next() % 5 {
                case 0, 1:
                    let hold = (
                        try #require(keys.randomElement(using: &generator)),
                        try #require(modifierSets.randomElement(using: &generator))
                    )
                    pressed.append(hold)
                    transitions += tracker.pressKey(hold.0, modifiers: hold.1)
                case 2 where !pressed.isEmpty:
                    let hold = pressed.remove(at: Int(generator.next() % UInt64(pressed.count)))
                    transitions += tracker.releaseKey(hold.0, modifiers: hold.1)
                case 3:
                    let button = try #require(MouseButton.allCases.randomElement(using: &generator))
                    pressedButtons.append(button)
                    transitions += tracker.pressMouseButton(button)
                default:
                    if let button = pressedButtons.popLast() {
                        transitions += tracker.releaseMouseButton(button)
                    } else {
                        transitions += tracker.releaseKey(0x7F, modifiers: [.command])  // Unmatched.
                    }
                }
            }
            transitions += tracker.releaseAll()
            #expect(tracker.isIdle)
            #expect(Self.isBalanced(transitions))
        }
    }

    /// Every output goes down before it goes up, never twice in a row, and ends up released.
    private static func isBalanced(_ transitions: [OutputTransition]) -> Bool {
        var keys: Set<UInt16> = []
        var modifiers: Set<KeyModifier> = []
        var buttons: Set<MouseButton> = []
        for transition in transitions {
            switch transition {
            case let .keyDown(key): guard keys.insert(key).inserted else { return false }
            case let .keyUp(key): guard keys.remove(key) != nil else { return false }
            case let .modifierDown(modifier): guard modifiers.insert(modifier).inserted else { return false }
            case let .modifierUp(modifier): guard modifiers.remove(modifier) != nil else { return false }
            case let .mouseDown(button): guard buttons.insert(button).inserted else { return false }
            case let .mouseUp(button): guard buttons.remove(button) != nil else { return false }
            }
        }
        return keys.isEmpty && modifiers.isEmpty && buttons.isEmpty
    }
}

/// A small deterministic generator so the randomized test is reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
