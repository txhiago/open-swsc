// Builds real `CGEvent` objects from `SyntheticEvent` descriptions and inspects their fields.
// Creating a `CGEvent` has no side effects; these tests never call `post`.

import CoreGraphics
import SWSCKit
import SWSCRuntime
import Testing

private let allModifierFlags: CGEventFlags = [
    .maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn,
]

private func make(_ kind: SyntheticEvent.Kind, _ modifiers: Set<KeyModifier> = [], at location: ScreenPoint? = nil)
    throws -> CGEvent
{
    try #require(SyntheticEvent(kind: kind, modifiers: modifiers, location: location).makeCGEvent(source: nil))
}

@Suite("CGEvent mapping: keyboard and flags")
struct CGEventKeyboardMappingTests {
    @Test(
        arguments: [
            (KeyModifier.command, CGEventFlags.maskCommand), (.shift, .maskShift), (.option, .maskAlternate),
            (.control, .maskControl), (.function, .maskSecondaryFn),
        ] as [(KeyModifier, CGEventFlags)])
    func modifierFlags(_ modifier: KeyModifier, _ flag: CGEventFlags) {
        #expect(modifier.eventFlag == flag)
    }

    @Test func combinedFlags() {
        #expect(KeyModifier.eventFlags([]) == [])
        #expect(KeyModifier.eventFlags(Set(KeyModifier.allCases)) == allModifierFlags)
        #expect(KeyModifier.eventFlags([.command, .shift]) == [.maskCommand, .maskShift])
    }

    @Test func keyDownAndUp() throws {
        let down = try make(.keyDown(0x7B), [.command, .option])
        #expect(down.type == .keyDown)
        #expect(down.getIntegerValueField(.keyboardEventKeycode) == 0x7B)
        #expect(down.flags.intersection(allModifierFlags) == [.maskCommand, .maskAlternate])

        let up = try make(.keyUp(0x7B))
        #expect(up.type == .keyUp)
        #expect(up.getIntegerValueField(.keyboardEventKeycode) == 0x7B)
        #expect(up.flags.intersection(allModifierFlags) == [])
    }

    @Test(arguments: KeyModifier.allCases)
    func modifierEdgesAreFlagsChangedEvents(_ modifier: KeyModifier) throws {
        let down = try make(.modifierDown(modifier), [modifier])
        #expect(down.type == .flagsChanged)
        #expect(down.getIntegerValueField(.keyboardEventKeycode) == Int64(modifier.virtualKeyCode))
        #expect(down.flags.intersection(allModifierFlags) == modifier.eventFlag)

        let up = try make(.modifierUp(modifier), [])
        #expect(up.type == .flagsChanged)
        #expect(up.flags.intersection(allModifierFlags) == [])
    }
}

@Suite("CGEvent mapping: mouse")
struct CGEventMouseMappingTests {
    @Test(
        arguments: [
            (
                MouseButton.left, Int64(0), CGEventType.leftMouseDown, CGEventType.leftMouseUp,
                CGEventType.leftMouseDragged
            ),
            (.right, 1, .rightMouseDown, .rightMouseUp, .rightMouseDragged),
            (.middle, 2, .otherMouseDown, .otherMouseUp, .otherMouseDragged),
            (.button4, 3, .otherMouseDown, .otherMouseUp, .otherMouseDragged),
            (.button5, 4, .otherMouseDown, .otherMouseUp, .otherMouseDragged),
            // swiftlint:disable:next large_tuple
        ] as [(MouseButton, Int64, CGEventType, CGEventType, CGEventType)])
    func buttonTable(
        _ button: MouseButton, _ number: Int64, _ down: CGEventType, _ up: CGEventType, _ dragged: CGEventType
    ) throws {
        #expect(button.buttonNumber == number)
        #expect(button.downEventType == down)
        #expect(button.upEventType == up)
        #expect(button.draggedEventType == dragged)

        let location = ScreenPoint(x: 640, y: 360)
        let downEvent = try make(.mouseDown(button, clickState: 2), [.shift], at: location)
        #expect(downEvent.type == down)
        #expect(downEvent.getIntegerValueField(.mouseEventButtonNumber) == number)
        #expect(downEvent.getIntegerValueField(.mouseEventClickState) == 2)
        #expect(downEvent.location == CGPoint(x: 640, y: 360))
        #expect(downEvent.flags.intersection(allModifierFlags) == .maskShift)

        let upEvent = try make(.mouseUp(button, clickState: 1), at: location)
        #expect(upEvent.type == up)
        #expect(upEvent.getIntegerValueField(.mouseEventButtonNumber) == number)
        #expect(upEvent.getIntegerValueField(.mouseEventClickState) == 1)

        let dragEvent = try make(.mouseDragged(button, deltaX: -6, deltaY: 9), at: location)
        #expect(dragEvent.type == dragged)
        #expect(dragEvent.getIntegerValueField(.mouseEventButtonNumber) == number)
        #expect(dragEvent.getIntegerValueField(.mouseEventDeltaX) == -6)
        #expect(dragEvent.getIntegerValueField(.mouseEventDeltaY) == 9)
        #expect(dragEvent.location == CGPoint(x: 640, y: 360))
    }

    @Test func mouseMovedCarriesDeltas() throws {
        let moved = try make(.mouseMoved(deltaX: 12, deltaY: -3), at: ScreenPoint(x: 10.5, y: 20.25))
        #expect(moved.type == .mouseMoved)
        #expect(moved.getIntegerValueField(.mouseEventDeltaX) == 12)
        #expect(moved.getIntegerValueField(.mouseEventDeltaY) == -3)
        #expect(moved.location == CGPoint(x: 10.5, y: 20.25))
    }
}

@Suite("CGEvent mapping: scroll")
struct CGEventScrollMappingTests {
    @Test func lineScroll() throws {
        let scroll = try make(.scroll(deltaX: 2, deltaY: 3, unit: .line), [.control])
        #expect(scroll.type == .scrollWheel)
        #expect(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 3)
        // Wheel 2 is positive to the left, so scrolling right is negative.
        #expect(scroll.getIntegerValueField(.scrollWheelEventDeltaAxis2) == -2)
        #expect(scroll.getIntegerValueField(.scrollWheelEventIsContinuous) == 0)
        #expect(scroll.flags.intersection(allModifierFlags) == .maskControl)
    }

    @Test func pixelScrollIsContinuous() throws {
        let scroll = try make(.scroll(deltaX: 0, deltaY: -40, unit: .pixel))
        #expect(scroll.type == .scrollWheel)
        #expect(scroll.getIntegerValueField(.scrollWheelEventIsContinuous) == 1)
        #expect(scroll.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -40)
    }

    @Test func extremeDeltasSaturate() throws {
        let scroll = try make(.scroll(deltaX: Int.min, deltaY: Int.max, unit: .line))
        #expect(scroll.type == .scrollWheel)
    }
}

@Suite("ScreenGeometry")
struct ScreenGeometryTests {
    private let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let left = CGRect(x: -1280, y: 100, width: 1280, height: 800)

    @Test func pointsOnAnyDisplayAreKept() {
        let point = ScreenPoint(x: -600, y: 500)
        #expect(ScreenGeometry.constrain(point, from: ScreenPoint(x: 10, y: 500), to: [main, left]) == point)
    }

    @Test func offscreenPointsClampToTheOriginDisplay() {
        let origin = ScreenPoint(x: 1900, y: 1070)
        #expect(
            ScreenGeometry.constrain(ScreenPoint(x: 2000, y: 1200), from: origin, to: [main, left])
                == ScreenPoint(x: 1919, y: 1079))
        // Moving left from the side display past its top edge stays on the side display.
        #expect(
            ScreenGeometry.constrain(
                ScreenPoint(x: -1300, y: 50), from: ScreenPoint(x: -1270, y: 120), to: [main, left])
                == ScreenPoint(x: -1280, y: 100))
    }

    @Test func originOffEveryDisplayUsesTheFirstDisplay() {
        #expect(
            ScreenGeometry.constrain(
                ScreenPoint(x: -5000, y: -5000), from: ScreenPoint(x: -4000, y: 0), to: [main, left])
                == ScreenPoint(x: 0, y: 0))
    }

    @Test func noDisplaysKeepsThePoint() {
        let point = ScreenPoint(x: -5, y: 99_999)
        #expect(ScreenGeometry.constrain(point, from: .zero, to: []) == point)
    }
}
