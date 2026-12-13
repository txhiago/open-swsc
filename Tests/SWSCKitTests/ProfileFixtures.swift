import Foundation
import Testing

@testable import SWSCKit

/// Profile JSON fixtures and helpers shared by the profile test suites.
enum ProfileFixtures {
    /// The exact example from `docs/profile-schema.md` Section 5 (kept in sync by `goldenFixtureMatchesDocs`).
    static let goldenProfileJSON = #"""
        {
          "schemaVersion": 1,
          "id": "8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0",
          "name": "RTS Generic",
          "associatedBundleIDs": [
            "com.blizzard.starcraft2"
          ],
          "fallbackToBaseLayer": true,
          "tuningOverride": null,
          "defaultAxes": {
            "xy": {
              "type": "discreteDirections",
              "left": { "type": "keyHold", "combo": { "keyCode": 123, "modifiers": [], "displayHint": "←" } },
              "right": { "type": "keyHold", "combo": { "keyCode": 124, "modifiers": [], "displayHint": "→" } },
              "forward": { "type": "keyHold", "combo": { "keyCode": 126, "modifiers": [], "displayHint": "↑" } },
              "back": { "type": "keyHold", "combo": { "keyCode": 125, "modifiers": [], "displayHint": "↓" } }
            },
            "rz": {
              "type": "disabled"
            }
          },
          "layers": {
            "p1-s0": {
              "buttons": {
                "button1": {
                  "label": "Group 1",
                  "action": { "type": "keyTap", "combo": { "keyCode": 18, "modifiers": [], "displayHint": "1" } }
                },
                "button2": {
                  "label": "Attack-Move",
                  "action": { "type": "keyTap", "combo": { "keyCode": 0, "modifiers": [], "displayHint": "A" } }
                },
                "zoomIn": {
                  "label": "Zoom In",
                  "action": { "type": "scrollStep", "deltaX": 0, "deltaY": 3 }
                },
                "zoomOut": {
                  "label": "Zoom Out",
                  "action": { "type": "scrollStep", "deltaX": 0, "deltaY": -3 }
                }
              },
              "axesOverride": null
            },
            "p1-s1": {
              "buttons": {
                "button1": {
                  "label": "Assign Group 1",
                  "action": { "type": "keyTap", "combo": { "keyCode": 18, "modifiers": ["control"], "displayHint": "⌃1" } }
                }
              },
              "axesOverride": null
            }
          }
        }
        """#

    static let goldenProfileID = UUID(uuidString: "8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0")!

    /// The Section 5 example built in Swift.
    static var goldenProfile: Profile {
        func arrow(_ keyCode: UInt16, _ hint: String) -> Action {
            .keyHold(KeyCombo(keyCode: keyCode, displayHint: hint))
        }
        return Profile(
            id: goldenProfileID,
            name: "RTS Generic",
            associatedBundleIDs: ["com.blizzard.starcraft2"],
            fallbackToBaseLayer: true,
            tuningOverride: nil,
            defaultAxes: AxisConfig(
                xy: .discreteDirections(
                    left: arrow(123, "←"), right: arrow(124, "→"), forward: arrow(126, "↑"), back: arrow(125, "↓")
                ),
                rz: .disabled
            ),
            layers: [
                LayerKey(position: .position1, shiftMask: .base): Layer(buttons: [
                    .button1: ButtonBinding(label: "Group 1", action: .keyTap(KeyCombo(keyCode: 18, displayHint: "1"))),
                    .button2: ButtonBinding(
                        label: "Attack-Move", action: .keyTap(KeyCombo(keyCode: 0, displayHint: "A"))),
                    .zoomIn: ButtonBinding(label: "Zoom In", action: .scrollStep(deltaX: 0, deltaY: 3)),
                    .zoomOut: ButtonBinding(label: "Zoom Out", action: .scrollStep(deltaX: 0, deltaY: -3)),
                ]),
                LayerKey(position: .position1, shiftMask: .shift1): Layer(buttons: [
                    .button1: ButtonBinding(
                        label: "Assign Group 1",
                        action: .keyTap(KeyCombo(keyCode: 18, modifiers: [.control], displayHint: "⌃1"))
                    )
                ]),
            ]
        )
    }

    /// A profile exercising every action, macro step, axis binding, and tuning field.
    static var kitchenSinkProfile: Profile {
        let macro = MacroDefinition(
            name: "Build Order",
            playbackMode: .repeatWhileHeld,
            overlapPolicy: .ignoreWhileRunning,
            steps: [
                .keyDown(keyCode: 56, modifiers: [.shift]),
                .delay(milliseconds: 0),
                .keyUp(keyCode: 56, modifiers: [.shift]),
                .keyTap(KeyCombo(keyCode: 1, modifiers: [.command, .option], displayHint: "⌘⌥S")),
                .mouseClick(button: .button5, clickCount: 3),
                .delay(milliseconds: 60_000),
            ]
        )
        return Profile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            name: "Kitchen Sink",
            associatedBundleIDs: ["com.apple.finder", "com.example.game"],
            fallbackToBaseLayer: false,
            tuningOverride: HardwareTuning(
                xyDiscreteEngage: 20,
                xyDiscreteRelease: 19,
                rzDiscreteEngage: 500,
                rzDiscreteRelease: 10,
                xyContinuousDeadzone: 10,
                rzContinuousDeadzone: 450,
                shiftTransitionPuckSuppressionMs: 300,
                shiftDebounce: DebounceConfig(pressMs: 0, releaseMs: 150),
                buttonDebounceOverrides: [.shift2: DebounceConfig(pressMs: 5, releaseMs: 60), .button1: .none]
            ),
            defaultAxes: AxisConfig(
                xy: .continuousMouse(
                    speed: 1.5, invertX: true, invertY: false, curve: .quadratic, holdMouseButton: .middle),
                rz: .continuousScroll(axis: .horizontal, speed: 0.75, invert: true, curve: .cubic)
            ),
            layers: [
                LayerKey(position: .position1): Layer(buttons: [
                    .button1: ButtonBinding(action: .none),
                    .button2: ButtonBinding(label: "Absorb", action: .disabled),
                    .button3: ButtonBinding(action: .keyHold(KeyCombo(keyCode: 49, modifiers: [.function, .control]))),
                    .button4: ButtonBinding(action: .mouseButtonHold(.right)),
                    .button5: ButtonBinding(action: .mouseClick(button: .left, clickCount: 2)),
                    .button6: ButtonBinding(action: .macro(macro)),
                    .rec: ButtonBinding(label: "Pause", action: .keyTap(KeyCombo(keyCode: 35))),
                ]),
                LayerKey(position: .position2, shiftMask: [.shift1, .shift3]): Layer(
                    buttons: [.zoomIn: ButtonBinding(action: .scrollStep(deltaX: -2, deltaY: 0))],
                    axesOverride: AxisConfig(
                        xy: .continuousScroll(speed: 2, invertX: false, invertY: true, curve: .linear),
                        rz: .discreteDirections(counterClockwise: .keyTap(KeyCombo(keyCode: 6)), clockwise: nil)
                    )
                ),
                LayerKey(position: .position3, shiftMask: [.shift1, .shift2, .shift3]): Layer(
                    axesOverride: AxisConfig(
                        xy: .discreteDirections(left: Action.none, right: nil, forward: .disabled, back: nil),
                        rz: .disabled
                    )
                ),
            ]
        )
    }

    /// A unique, empty temporary directory removed by `cleanUp`.
    static func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-swsc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func cleanUp(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Parses JSON into Foundation objects for structural comparison (key order and whitespace ignored).
    static func jsonObject(_ data: Data) throws -> NSObject {
        try #require(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? NSObject)
    }

    static func jsonObject(_ text: String) throws -> NSObject {
        try jsonObject(Data(text.utf8))
    }

    /// Encodes without validation (used to produce invalid JSON on purpose).
    static func rawEncode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    /// Runs `body` and returns the `ProfileStoreError` it threw, or `nil`.
    static func storeError(_ body: () throws -> Void) -> ProfileStoreError? {
        do {
            try body()
            return nil
        } catch let error as ProfileStoreError {
            return error
        } catch {
            Issue.record("Expected ProfileStoreError, got \(error)")
            return nil
        }
    }

    /// Replaces the first occurrence of `target` in a JSON string (for hand-made invalid fixtures).
    static func goldenJSON(replacing target: String, with replacement: String) throws -> Data {
        let range = try #require(goldenProfileJSON.range(of: target))
        return Data(goldenProfileJSON.replacingCharacters(in: range, with: replacement).utf8)
    }
}
