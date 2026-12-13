import Foundation
import Testing

@testable import SWSCKit

@Suite("Profile schema v1: golden JSON")
struct GoldenProfileJSONTests {
    @Test func goldenFixtureMatchesDocs() throws {
        let docsURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/profile-schema.md")
        let markdown = try String(contentsOf: docsURL, encoding: .utf8)
        let section = try #require(markdown.range(of: "## 5. Complete Example Profile JSON"))
        let start = try #require(markdown.range(of: "```json\n", range: section.upperBound..<markdown.endIndex))
        let end = try #require(markdown.range(of: "\n```", range: start.upperBound..<markdown.endIndex))
        let docsJSON = String(markdown[start.upperBound..<end.lowerBound])
        #expect(
            try ProfileFixtures.jsonObject(docsJSON) == ProfileFixtures.jsonObject(ProfileFixtures.goldenProfileJSON))
        // The docs example itself decodes cleanly.
        #expect(try ProfileJSON.decodeProfile(from: Data(docsJSON.utf8)) == ProfileFixtures.goldenProfile)
    }

    @Test func decodesGoldenExample() throws {
        let profile = try ProfileJSON.decodeProfile(from: Data(ProfileFixtures.goldenProfileJSON.utf8))
        #expect(profile == ProfileFixtures.goldenProfile)
        #expect(profile.schemaVersion == 1)
        #expect(profile.id == ProfileFixtures.goldenProfileID)
        #expect(profile.name == "RTS Generic")
        #expect(profile.associatedBundleIDs == ["com.blizzard.starcraft2"])
        #expect(profile.fallbackToBaseLayer)
        #expect(profile.tuningOverride == nil)
        #expect(profile.defaultAxes.rz == .disabled)
        #expect(Set(profile.layers.keys.map(\.rawValue)) == ["p1-s0", "p1-s1"])
        let base = try #require(profile.layers[LayerKey(position: .position1)])
        #expect(base.axesOverride == nil)
        #expect(base.buttons.count == 4)
        #expect(base.buttons[.zoomOut] == ButtonBinding(label: "Zoom Out", action: .scrollStep(deltaX: 0, deltaY: -3)))
        let shifted = try #require(profile.layers[LayerKey(position: .position1, shiftMask: .shift1)])
        #expect(
            shifted.buttons[.button1]?.action
                == .keyTap(KeyCombo(keyCode: 18, modifiers: [.control], displayHint: "⌃1")))
        #expect(profile.effectiveAxes(for: LayerKey(position: .position1)) == profile.defaultAxes)
    }

    @Test func plainJSONDecoderAlsoValidates() throws {
        let profile = try JSONDecoder().decode(Profile.self, from: Data(ProfileFixtures.goldenProfileJSON.utf8))
        #expect(profile == ProfileFixtures.goldenProfile)
    }

    @Test func encodesGoldenExampleExactly() throws {
        let data = try ProfileJSON.encode(ProfileFixtures.goldenProfile)
        #expect(try ProfileFixtures.jsonObject(data) == ProfileFixtures.jsonObject(ProfileFixtures.goldenProfileJSON))
    }

    @Test func encodingIsPrettySortedAndStable() throws {
        let data = try ProfileJSON.encode(ProfileFixtures.goldenProfile)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(
            text.hasPrefix(
                "{\n  \"associatedBundleIDs\" : [\n    \"com.blizzard.starcraft2\"\n  ],\n  \"defaultAxes\" : {"))
        #expect(text.hasSuffix("\"schemaVersion\" : 1,\n  \"tuningOverride\" : null\n}\n"))
        #expect(text.contains("\"layers\" : {\n    \"p1-s0\" : {"))
        #expect(text.contains("\"buttons\" : {\n        \"button1\" : {"))
        // Re-encoding the decoded output is byte-identical.
        let reencoded = try ProfileJSON.encode(try ProfileJSON.decodeProfile(from: data))
        #expect(reencoded == data)
    }
}

@Suite("Profile schema v1: discriminated unions")
struct DiscriminatedUnionTests {
    /// Checks hand-written JSON both ways: decoding yields `value`, encoding yields the same JSON object.
    func check<T: Codable & Equatable>(_ json: String, _ value: T, sourceLocation: SourceLocation = #_sourceLocation)
        throws
    {
        #expect(try JSONDecoder().decode(T.self, from: Data(json.utf8)) == value, sourceLocation: sourceLocation)
        #expect(
            try ProfileFixtures.jsonObject(ProfileFixtures.rawEncode(value)) == ProfileFixtures.jsonObject(json),
            sourceLocation: sourceLocation
        )
    }

    @Test func actions() throws {
        let combo = KeyCombo(keyCode: 1, modifiers: [.command, .shift], displayHint: "⌘⇧S")
        let comboJSON = #"{"keyCode": 1, "modifiers": ["command", "shift"], "displayHint": "⌘⇧S"}"#
        try check(#"{"type": "none"}"#, Action.none)
        try check(#"{"type": "disabled"}"#, Action.disabled)
        try check(#"{"type": "keyHold", "combo": \#(comboJSON)}"#, Action.keyHold(combo))
        try check(#"{"type": "keyTap", "combo": \#(comboJSON)}"#, Action.keyTap(combo))
        try check(#"{"type": "mouseButtonHold", "button": "middle"}"#, Action.mouseButtonHold(.middle))
        try check(
            #"{"type": "mouseClick", "button": "right", "clickCount": 2}"#,
            Action.mouseClick(button: .right, clickCount: 2))
        try check(#"{"type": "scrollStep", "deltaX": -1, "deltaY": 4}"#, Action.scrollStep(deltaX: -1, deltaY: 4))
        try check(
            #"""
            {"type": "macro", "macro": {"name": "M", "playbackMode": "toggleRepeat", "overlapPolicy": "cancelPrevious",
             "steps": [{"type": "delay", "milliseconds": 50}]}}
            """#,
            Action.macro(
                MacroDefinition(
                    name: "M", playbackMode: .toggleRepeat, overlapPolicy: .cancelPrevious,
                    steps: [.delay(milliseconds: 50)]))
        )
    }

    @Test func keyComboWithoutDisplayHint() throws {
        try check(#"{"keyCode": 0, "modifiers": [], "displayHint": null}"#, KeyCombo(keyCode: 0))
        // A missing optional key decodes as nil.
        #expect(
            try JSONDecoder().decode(KeyCombo.self, from: Data(#"{"keyCode": 0, "modifiers": []}"#.utf8))
                == KeyCombo(keyCode: 0))
    }

    @Test func macroSteps() throws {
        try check(#"{"type": "keyDown", "keyCode": 1, "modifiers": []}"#, MacroStep.keyDown(keyCode: 1, modifiers: []))
        try check(
            #"{"type": "keyUp", "keyCode": 1, "modifiers": ["option"]}"#,
            MacroStep.keyUp(keyCode: 1, modifiers: [.option]))
        try check(
            #"{"type": "keyTap", "combo": {"keyCode": 36, "modifiers": ["function"], "displayHint": null}}"#,
            MacroStep.keyTap(KeyCombo(keyCode: 36, modifiers: [.function]))
        )
        try check(
            #"{"type": "mouseClick", "button": "left", "clickCount": 1}"#,
            MacroStep.mouseClick(button: .left, clickCount: 1))
        try check(#"{"type": "delay", "milliseconds": 50}"#, MacroStep.delay(milliseconds: 50))
    }

    @Test func puckXYBindings() throws {
        try check(#"{"type": "disabled"}"#, PuckXYBinding.disabled)
        try check(
            #"{"type": "discreteDirections", "left": {"type": "disabled"}, "right": null, "forward": null, "back": {"type": "none"}}"#,
            PuckXYBinding.discreteDirections(left: .disabled, right: nil, forward: nil, back: Action.none)
        )
        try check(
            #"{"type": "continuousScroll", "speed": 1.25, "invertX": false, "invertY": true, "curve": "quadratic"}"#,
            PuckXYBinding.continuousScroll(speed: 1.25, invertX: false, invertY: true, curve: .quadratic)
        )
        try check(
            #"{"type": "continuousMouse", "speed": 3, "invertX": true, "invertY": false, "curve": "cubic", "holdMouseButton": "right"}"#,
            PuckXYBinding.continuousMouse(
                speed: 3, invertX: true, invertY: false, curve: .cubic, holdMouseButton: .right)
        )
        try check(
            #"{"type": "continuousMouse", "speed": 1, "invertX": false, "invertY": false, "curve": "linear", "holdMouseButton": null}"#,
            PuckXYBinding.continuousMouse(
                speed: 1, invertX: false, invertY: false, curve: .linear, holdMouseButton: nil)
        )
        // Missing direction keys decode as nil.
        #expect(
            try JSONDecoder().decode(PuckXYBinding.self, from: Data(#"{"type": "discreteDirections"}"#.utf8))
                == .discreteDirections(left: nil, right: nil, forward: nil, back: nil))
    }

    @Test func twistBindings() throws {
        try check(#"{"type": "disabled"}"#, TwistBinding.disabled)
        try check(
            #"{"type": "discreteDirections", "counterClockwise": {"type": "keyTap", "combo": {"keyCode": 12, "modifiers": [], "displayHint": "Q"}}, "clockwise": null}"#,
            TwistBinding.discreteDirections(
                counterClockwise: .keyTap(KeyCombo(keyCode: 12, displayHint: "Q")), clockwise: nil)
        )
        try check(
            #"{"type": "continuousScroll", "axis": "horizontal", "speed": 0.5, "invert": true, "curve": "linear"}"#,
            TwistBinding.continuousScroll(axis: .horizontal, speed: 0.5, invert: true, curve: .linear)
        )
    }

    @Test(arguments: [
        #"{"type": "teleport"}"#,
        #"{"combo": {"keyCode": 1, "modifiers": []}}"#,
        #"{"type": "keyTap"}"#,
        #"{"type": "mouseClick", "button": "side", "clickCount": 1}"#,
        #"{"type": "keyTap", "combo": {"keyCode": 70000, "modifiers": []}}"#,
        #"{"type": "keyTap", "combo": {"keyCode": 1, "modifiers": ["hyper"]}}"#,
    ])
    func malformedActionsAreRejected(_ json: String) throws {
        let data = try ProfileFixtures.goldenJSON(
            replacing: #"{ "type": "scrollStep", "deltaX": 0, "deltaY": 3 }"#, with: json
        )
        let error = ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) }
        guard case .malformedJSON = error else {
            Issue.record("Expected malformedJSON, got \(String(describing: error))")
            return
        }
    }
}

@Suite("Profile schema v1: round trips")
struct ProfileRoundTripTests {
    @Test func kitchenSinkRoundTrip() throws {
        let profile = ProfileFixtures.kitchenSinkProfile
        try profile.validate()
        let data = try ProfileJSON.encode(profile)
        #expect(try ProfileJSON.decodeProfile(from: data) == profile)
    }

    @Test func dictionariesEncodeAsFlatObjects() throws {
        let object = try ProfileFixtures.jsonObject(ProfileJSON.encode(ProfileFixtures.kitchenSinkProfile))
        let root = try #require(object as? [String: Any])
        let layers = try #require(root["layers"] as? [String: Any])
        #expect(Set(layers.keys) == ["p1-s0", "p2-s5", "p3-s7"])
        let baseButtons = try #require((layers["p1-s0"] as? [String: Any])?["buttons"] as? [String: Any])
        #expect(Set(baseButtons.keys) == ["button1", "button2", "button3", "button4", "button5", "button6", "rec"])
        let tuning = try #require(root["tuningOverride"] as? [String: Any])
        let overrides = try #require(tuning["buttonDebounceOverrides"] as? [String: Any])
        #expect(Set(overrides.keys) == ["shift2", "button1"])
        #expect(overrides["shift2"] as? [String: Int] == ["pressMs": 5, "releaseMs": 60])
    }

    @Test func settingsRoundTrip() throws {
        let settings = AppSettings(
            defaultProfileID: ProfileFixtures.goldenProfileID,
            hidOpenMode: .seize,
            recButtonMode: .regularButton,
            showAdvancedMultiShiftLayers: true,
            ignoreSelfAppForAutoSwitch: false,
            launchAtLogin: true,
            globalTuning: try #require(ProfileFixtures.kitchenSinkProfile.tuningOverride),
            ledSettings: LEDSettings(
                policy: .alwaysSolid, blinkOnActiveMacro: false, blinkOnMilliseconds: 14,
                blinkOffMilliseconds: 3468, turnOffLEDsOnQuitOrSleep: false
            ),
            macroRecordingSettings: MacroRecordingSettings(
                delayMode: .fixed,
                fixedDelayMilliseconds: 50,
                cancelOnEscape: false,
                timeoutSeconds: 60
            )
        )
        let data = try ProfileJSON.encode(settings)
        #expect(try ProfileJSON.decodeSettings(from: data) == settings)
    }

    @Test func defaultSettingsJSON() throws {
        let expected = #"""
            {
              "schemaVersion": 1,
              "defaultProfileID": null,
              "hidOpenMode": "shared",
              "recButtonMode": "macroRecorder",
              "showAdvancedMultiShiftLayers": false,
              "ignoreSelfAppForAutoSwitch": true,
              "launchAtLogin": false,
              "globalTuning": {
                "xyDiscreteEngage": 260,
                "xyDiscreteRelease": 180,
                "rzDiscreteEngage": 300,
                "rzDiscreteRelease": 200,
                "xyContinuousDeadzone": 120,
                "rzContinuousDeadzone": 220,
                "shiftTransitionPuckSuppressionMs": 0,
                "shiftDebounce": { "pressMs": 0, "releaseMs": 30 },
                "buttonDebounceOverrides": {}
              },
              "ledSettings": {
                "policy": "mappedIndicators",
                "blinkOnActiveMacro": true,
                "blinkOnMilliseconds": 400,
                "blinkOffMilliseconds": 400,
                "turnOffLEDsOnQuitOrSleep": true
              },
              "macroRecordingSettings": {
                "delayMode": "realTime",
                "fixedDelayMilliseconds": 30,
                "cancelOnEscape": true,
                "timeoutSeconds": 30
              }
            }
            """#
        #expect(
            try ProfileFixtures.jsonObject(ProfileJSON.encode(AppSettings.default))
                == ProfileFixtures.jsonObject(expected))
        #expect(try ProfileJSON.decodeSettings(from: Data(expected.utf8)) == .default)
    }

    @Test func legacyMVPSettingsWithoutMacroRecordingSettingsDecodesWithDefaults() throws {
        let legacyMVP = #"""
            {
              "schemaVersion": 1,
              "defaultProfileID": null,
              "hidOpenMode": "shared",
              "recButtonMode": "regularButton",
              "showAdvancedMultiShiftLayers": false,
              "ignoreSelfAppForAutoSwitch": true,
              "launchAtLogin": false,
              "globalTuning": {
                "xyDiscreteEngage": 260,
                "xyDiscreteRelease": 180,
                "rzDiscreteEngage": 300,
                "rzDiscreteRelease": 200,
                "xyContinuousDeadzone": 120,
                "rzContinuousDeadzone": 220,
                "shiftTransitionPuckSuppressionMs": 0,
                "shiftDebounce": { "pressMs": 0, "releaseMs": 30 },
                "buttonDebounceOverrides": {}
              },
              "ledSettings": {
                "policy": "mappedIndicators",
                "blinkOnActiveMacro": true,
                "blinkOnMilliseconds": 400,
                "blinkOffMilliseconds": 400,
                "turnOffLEDsOnQuitOrSleep": true
              }
            }
            """#
        let decoded = try ProfileJSON.decodeSettings(from: Data(legacyMVP.utf8))
        #expect(decoded.recButtonMode == .regularButton)
        #expect(decoded.macroRecordingSettings == .default)
    }

    @Test func decodingNormalizesNameAndBundleIDs() throws {
        let data = try ProfileFixtures.goldenJSON(
            replacing: #""name": "RTS Generic",\#n  "associatedBundleIDs": [\#n    "com.blizzard.starcraft2"\#n  ],"#,
            with:
                #""name": "  RTS Generic \n", "associatedBundleIDs": ["Com.Blizzard.StarCraft2", " com.blizzard.starcraft2 ", "", "com.Apple.Finder"],"#
        )
        let profile = try ProfileJSON.decodeProfile(from: data)
        #expect(profile.name == "RTS Generic")
        #expect(profile.associatedBundleIDs == ["com.blizzard.starcraft2", "com.apple.finder"])
    }

    @Test func initializerNormalizes() {
        let profile = Profile(name: "  Mine  ", associatedBundleIDs: ["A.B", "a.b", "C.D"])
        #expect(profile.name == "Mine")
        #expect(profile.associatedBundleIDs == ["a.b", "c.d"])
    }

    @Test func effectiveTuningAndAxes() {
        var profile = ProfileFixtures.kitchenSinkProfile
        let shiftedKey = LayerKey(position: .position2, shiftMask: [.shift1, .shift3])
        #expect(profile.effectiveAxes(for: shiftedKey) == profile.layers[shiftedKey]?.axesOverride)
        #expect(profile.effectiveAxes(for: LayerKey(position: .position1)) == profile.defaultAxes)
        #expect(profile.effectiveAxes(for: LayerKey(position: .position3)) == profile.defaultAxes)
        #expect(profile.effectiveTuning(global: .default) == profile.tuningOverride)
        profile.tuningOverride = nil
        #expect(profile.effectiveTuning(global: .default) == .default)
    }

    @Test func collectionLookup() {
        let golden = ProfileFixtures.goldenProfile
        let collection = ProfileCollection(
            profiles: [golden, ProfileFixtures.kitchenSinkProfile],
            settings: AppSettings(defaultProfileID: golden.id)
        )
        #expect(collection.defaultProfile == golden)
        #expect(collection.profile(withID: UUID()) == nil)
        #expect(ProfileCollection().defaultProfile == nil)
    }
}

@Suite("Profile schema v1: Section 4 validation")
struct ProfileValidationTests {
    struct InvalidProfileCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let mutate: @Sendable (inout Profile) -> Void
        let expected: ProfileStoreError
        /// `false` when JSON cannot represent the value (e.g. infinity), so only `validate()` is checked.
        var jsonRepresentable = true
    }

    static func tuning(_ edit: @escaping @Sendable (inout HardwareTuning) -> Void) -> @Sendable (inout Profile) -> Void
    {
        { profile in
            var tuning = HardwareTuning.default
            edit(&tuning)
            profile.tuningOverride = tuning
        }
    }

    static func baseButton(_ action: Action) -> @Sendable (inout Profile) -> Void {
        { profile in
            profile.layers[LayerKey(position: .position1)]?.buttons[.button6] = ButtonBinding(action: action)
        }
    }

    static func range(_ field: String, _ value: Int, _ range: String) -> ProfileStoreError {
        .invalidValue(field: field, value: String(value), expected: range)
    }

    static let cases: [InvalidProfileCase] = [
        // 1. schemaVersion
        InvalidProfileCase(
            testDescription: "schemaVersion 0", mutate: { $0.schemaVersion = 0 },
            expected: .unsupportedSchemaVersion(found: 0, supported: 1)),
        InvalidProfileCase(
            testDescription: "schemaVersion 2", mutate: { $0.schemaVersion = 2 },
            expected: .unsupportedSchemaVersion(found: 2, supported: 1)),
        // 2. discrete thresholds & deadzones
        InvalidProfileCase(
            testDescription: "xyDiscreteEngage 19", mutate: tuning { $0.xyDiscreteEngage = 19 },
            expected: range("tuningOverride.xyDiscreteEngage", 19, "20...500")),
        InvalidProfileCase(
            testDescription: "xyDiscreteEngage 501", mutate: tuning { $0.xyDiscreteEngage = 501 },
            expected: range("tuningOverride.xyDiscreteEngage", 501, "20...500")),
        InvalidProfileCase(
            testDescription: "xyDiscreteRelease 9", mutate: tuning { $0.xyDiscreteRelease = 9 },
            expected: range("tuningOverride.xyDiscreteRelease", 9, "10...259")),
        InvalidProfileCase(
            testDescription: "xyDiscreteRelease == engage", mutate: tuning { $0.xyDiscreteRelease = 260 },
            expected: range("tuningOverride.xyDiscreteRelease", 260, "10...259")),
        InvalidProfileCase(
            testDescription: "xyDiscreteRelease > lowered engage",
            mutate: tuning {
                $0.xyDiscreteEngage = 100
                $0.xyDiscreteRelease = 180
            },
            expected: range("tuningOverride.xyDiscreteRelease", 180, "10...99")),
        InvalidProfileCase(
            testDescription: "rzDiscreteEngage 19", mutate: tuning { $0.rzDiscreteEngage = 19 },
            expected: range("tuningOverride.rzDiscreteEngage", 19, "20...500")),
        InvalidProfileCase(
            testDescription: "rzDiscreteEngage 501", mutate: tuning { $0.rzDiscreteEngage = 501 },
            expected: range("tuningOverride.rzDiscreteEngage", 501, "20...500")),
        InvalidProfileCase(
            testDescription: "rzDiscreteRelease 9", mutate: tuning { $0.rzDiscreteRelease = 9 },
            expected: range("tuningOverride.rzDiscreteRelease", 9, "10...299")),
        InvalidProfileCase(
            testDescription: "rzDiscreteRelease == engage", mutate: tuning { $0.rzDiscreteRelease = 300 },
            expected: range("tuningOverride.rzDiscreteRelease", 300, "10...299")),
        InvalidProfileCase(
            testDescription: "xyContinuousDeadzone 9", mutate: tuning { $0.xyContinuousDeadzone = 9 },
            expected: range("tuningOverride.xyContinuousDeadzone", 9, "10...450")),
        InvalidProfileCase(
            testDescription: "xyContinuousDeadzone 451", mutate: tuning { $0.xyContinuousDeadzone = 451 },
            expected: range("tuningOverride.xyContinuousDeadzone", 451, "10...450")),
        InvalidProfileCase(
            testDescription: "rzContinuousDeadzone 9", mutate: tuning { $0.rzContinuousDeadzone = 9 },
            expected: range("tuningOverride.rzContinuousDeadzone", 9, "10...450")),
        InvalidProfileCase(
            testDescription: "rzContinuousDeadzone 451", mutate: tuning { $0.rzContinuousDeadzone = 451 },
            expected: range("tuningOverride.rzContinuousDeadzone", 451, "10...450")),
        // 2. continuous speeds
        InvalidProfileCase(
            testDescription: "xy continuousScroll speed 0",
            mutate: { $0.defaultAxes.xy = .continuousScroll(speed: 0, invertX: false, invertY: false, curve: .linear) },
            expected: .invalidValue(field: "defaultAxes.xy.speed", value: "0.0", expected: "a finite value > 0")),
        InvalidProfileCase(
            testDescription: "xy continuousMouse speed -1",
            mutate: {
                $0.defaultAxes.xy = .continuousMouse(
                    speed: -1, invertX: false, invertY: false, curve: .linear, holdMouseButton: nil)
            },
            expected: .invalidValue(field: "defaultAxes.xy.speed", value: "-1.0", expected: "a finite value > 0")),
        InvalidProfileCase(
            testDescription: "xy continuousScroll speed infinity",
            mutate: {
                $0.defaultAxes.xy = .continuousScroll(speed: .infinity, invertX: false, invertY: false, curve: .linear)
            },
            expected: .invalidValue(field: "defaultAxes.xy.speed", value: "inf", expected: "a finite value > 0"),
            jsonRepresentable: false),
        InvalidProfileCase(
            testDescription: "rz continuousScroll speed NaN",
            mutate: {
                $0.defaultAxes.rz = .continuousScroll(axis: .vertical, speed: .nan, invert: false, curve: .linear)
            },
            expected: .invalidValue(field: "defaultAxes.rz.speed", value: "nan", expected: "a finite value > 0"),
            jsonRepresentable: false),
        InvalidProfileCase(
            testDescription: "rz continuousScroll speed 0 in layer override",
            mutate: {
                $0.layers[LayerKey(position: .position1, shiftMask: .shift1)]?.axesOverride =
                    AxisConfig(rz: .continuousScroll(axis: .vertical, speed: 0, invert: false, curve: .linear))
            },
            expected: .invalidValue(
                field: "layers.p1-s1.axesOverride.rz.speed", value: "0.0", expected: "a finite value > 0")),
        // 3. debounce & suppression
        InvalidProfileCase(
            testDescription: "shiftTransitionPuckSuppressionMs -1",
            mutate: tuning { $0.shiftTransitionPuckSuppressionMs = -1 },
            expected: range("tuningOverride.shiftTransitionPuckSuppressionMs", -1, "0...300")),
        InvalidProfileCase(
            testDescription: "shiftTransitionPuckSuppressionMs 301",
            mutate: tuning { $0.shiftTransitionPuckSuppressionMs = 301 },
            expected: range("tuningOverride.shiftTransitionPuckSuppressionMs", 301, "0...300")),
        InvalidProfileCase(
            testDescription: "shiftDebounce pressMs -1", mutate: tuning { $0.shiftDebounce.pressMs = -1 },
            expected: range("tuningOverride.shiftDebounce.pressMs", -1, "0...150")),
        InvalidProfileCase(
            testDescription: "shiftDebounce releaseMs 151", mutate: tuning { $0.shiftDebounce.releaseMs = 151 },
            expected: range("tuningOverride.shiftDebounce.releaseMs", 151, "0...150")),
        InvalidProfileCase(
            testDescription: "shift2 override releaseMs 151",
            mutate: tuning { $0.buttonDebounceOverrides[.shift2] = DebounceConfig(pressMs: 0, releaseMs: 151) },
            expected: range("tuningOverride.buttonDebounceOverrides.shift2.releaseMs", 151, "0...150")),
        InvalidProfileCase(
            testDescription: "button1 override pressMs 151",
            mutate: tuning { $0.buttonDebounceOverrides[.button1] = DebounceConfig(pressMs: 151, releaseMs: 0) },
            expected: range("tuningOverride.buttonDebounceOverrides.button1.pressMs", 151, "0...150")),
        // 5. macro delay & click counts
        InvalidProfileCase(
            testDescription: "macro delay -1",
            mutate: baseButton(
                .macro(MacroDefinition(name: "M", steps: [.delay(milliseconds: 10), .delay(milliseconds: -1)]))),
            expected: range("layers.p1-s0.buttons.button6.action.macro.steps[1].milliseconds", -1, "0...60000")),
        InvalidProfileCase(
            testDescription: "macro delay 60001",
            mutate: baseButton(.macro(MacroDefinition(name: "M", steps: [.delay(milliseconds: 60_001)]))),
            expected: range("layers.p1-s0.buttons.button6.action.macro.steps[0].milliseconds", 60_001, "0...60000")),
        InvalidProfileCase(
            testDescription: "macro mouseClick clickCount 0",
            mutate: baseButton(.macro(MacroDefinition(name: "M", steps: [.mouseClick(button: .left, clickCount: 0)]))),
            expected: range("layers.p1-s0.buttons.button6.action.macro.steps[0].clickCount", 0, "1...3")),
        InvalidProfileCase(
            testDescription: "action mouseClick clickCount 4",
            mutate: baseButton(.mouseClick(button: .left, clickCount: 4)),
            expected: range("layers.p1-s0.buttons.button6.action.clickCount", 4, "1...3")),
        InvalidProfileCase(
            testDescription: "xy direction mouseClick clickCount 0",
            mutate: {
                $0.defaultAxes.xy = .discreteDirections(
                    left: .mouseClick(button: .left, clickCount: 0), right: nil, forward: nil, back: nil)
            },
            expected: range("defaultAxes.xy.left.clickCount", 0, "1...3")),
        InvalidProfileCase(
            testDescription: "rz direction macro delay 60001",
            mutate: {
                $0.defaultAxes.rz = .discreteDirections(
                    counterClockwise: nil,
                    clockwise: .macro(MacroDefinition(name: "M", steps: [.delay(milliseconds: 60_001)])))
            },
            expected: range("defaultAxes.rz.clockwise.macro.steps[0].milliseconds", 60_001, "0...60000")),
        // 7. name
        InvalidProfileCase(testDescription: "empty name", mutate: { $0.name = "" }, expected: .emptyProfileName),
        InvalidProfileCase(
            testDescription: "whitespace name", mutate: { $0.name = " \n\t " }, expected: .emptyProfileName),
    ]

    @Test(arguments: cases)
    func validateRejects(_ testCase: InvalidProfileCase) {
        var profile = ProfileFixtures.goldenProfile
        testCase.mutate(&profile)
        #expect(ProfileFixtures.storeError { try profile.validate() } == testCase.expected)
    }

    @Test(arguments: cases.filter(\.jsonRepresentable))
    func decodeRejects(_ testCase: InvalidProfileCase) throws {
        var profile = ProfileFixtures.goldenProfile
        testCase.mutate(&profile)
        let data = try ProfileFixtures.rawEncode(profile)
        #expect(ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) } == testCase.expected)
        #expect(
            ProfileFixtures.storeError { _ = try JSONDecoder().decode(Profile.self, from: data) } == testCase.expected)
    }

    @Test(arguments: cases)
    func saveRejects(_ testCase: InvalidProfileCase) throws {
        let directory = try ProfileFixtures.makeTemporaryDirectory()
        defer { ProfileFixtures.cleanUp(directory) }
        let store = ProfileStore(rootDirectory: directory)
        var profile = ProfileFixtures.goldenProfile
        testCase.mutate(&profile)
        #expect(ProfileFixtures.storeError { try store.saveProfile(profile) } == testCase.expected)
        #expect(!store.containsProfile(id: profile.id))
    }

    @Test func boundaryValuesAreAccepted() throws {
        try ProfileFixtures.kitchenSinkProfile.validate()
        var profile = ProfileFixtures.goldenProfile
        profile.tuningOverride = HardwareTuning(
            xyDiscreteEngage: 500, xyDiscreteRelease: 499, rzDiscreteEngage: 20, rzDiscreteRelease: 19,
            xyContinuousDeadzone: 450, rzContinuousDeadzone: 10, shiftTransitionPuckSuppressionMs: 0,
            shiftDebounce: DebounceConfig(pressMs: 150, releaseMs: 0),
            buttonDebounceOverrides: Dictionary(
                uniqueKeysWithValues: PhysicalButton.allCases.map { ($0, DebounceConfig(pressMs: 150, releaseMs: 150)) }
            )
        )
        profile.layers[LayerKey(position: .position3, shiftMask: [.shift2, .shift3])] = Layer(buttons: [
            .rec: ButtonBinding(action: .mouseClick(button: .button4, clickCount: 1)),
            .zoomIn: ButtonBinding(
                action: .macro(
                    MacroDefinition(name: "", steps: [.delay(milliseconds: 0), .delay(milliseconds: 60_000)]))),
        ])
        profile.defaultAxes.rz = .continuousScroll(
            axis: .vertical, speed: .leastNonzeroMagnitude, invert: false, curve: .linear)
        try profile.validate()
        #expect(try ProfileJSON.decodeProfile(from: ProfileJSON.encode(profile)) == profile)
    }

    @Test func nonNormalizedProfilesFailValidationButSaveNormalizes() throws {
        var profile = ProfileFixtures.goldenProfile
        profile.name = " RTS "
        #expect(
            ProfileFixtures.storeError { try profile.validate() }
                == .invalidValue(field: "name", value: " RTS ", expected: "a trimmed name"))
        profile.name = "RTS"
        profile.associatedBundleIDs = ["Com.A", "com.a"]
        #expect(
            ProfileFixtures.storeError { try profile.validate() }
                == .invalidValue(
                    field: "associatedBundleIDs", value: #"["Com.A", "com.a"]"#,
                    expected: "lowercased, trimmed, deduplicated bundle IDs"
                ))
        try profile.normalized().validate()
        #expect(profile.normalized().associatedBundleIDs == ["com.a"])
    }

    @Test(arguments: ["p0-s0", "p4-s1", "p1-s8", "p1-s", "P1-S0", "base", "p1-s0x"])
    func invalidLayerKeyInJSON(_ key: String) throws {
        let data = try ProfileFixtures.goldenJSON(replacing: #""p1-s1""#, with: "\"\(key)\"")
        #expect(ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) } == .invalidLayerKey(key))
    }

    @Test(arguments: ["shift1", "button7", "Button1", "REC"])
    func unknownLayerButtonInJSON(_ name: String) throws {
        let data = try ProfileFixtures.goldenJSON(replacing: #""button2""#, with: "\"\(name)\"")
        #expect(ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) } == .unknownButton(name))
    }

    @Test func unknownDebounceOverrideButtonInJSON() throws {
        let tuningJSON = try #require(String(bytes: ProfileFixtures.rawEncode(HardwareTuning.default), encoding: .utf8))
            .replacingOccurrences(
                of: #""buttonDebounceOverrides":{}"#,
                with: #""buttonDebounceOverrides":{"button13":{"pressMs":0,"releaseMs":0}}"#)
        let data = try ProfileFixtures.goldenJSON(
            replacing: #""tuningOverride": null"#, with: #""tuningOverride": \#(tuningJSON)"#)
        #expect(
            ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) } == .unknownButton("button13"))
    }

    @Test func missingRequiredFieldIsMalformed() throws {
        let data = try ProfileFixtures.goldenJSON(replacing: #""fallbackToBaseLayer": true,"#, with: "")
        #expect(
            ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) }
                == .malformedJSON(#"Missing key "fallbackToBaseLayer" at (root)."#))
    }

    @Test func versionIsCheckedBeforeTheRestOfTheShape() throws {
        // A future file with an unknown shape still reports the version, not a shape error.
        let data = Data(#"{"schemaVersion": 2, "profileName": "future"}"#.utf8)
        #expect(
            ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: data) }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
        #expect(
            ProfileFixtures.storeError { _ = try JSONDecoder().decode(Profile.self, from: data) }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
        #expect(ProfileFixtures.storeError { _ = try ProfileJSON.decodeProfile(from: Data("[]".utf8)) } != nil)
    }
}

@Suite("Settings validation")
struct SettingsValidationTests {
    struct InvalidSettingsCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let mutate: @Sendable (inout AppSettings) -> Void
        let expected: ProfileStoreError
    }

    static let cases: [InvalidSettingsCase] = [
        InvalidSettingsCase(
            testDescription: "schemaVersion 0", mutate: { $0.schemaVersion = 0 },
            expected: .unsupportedSchemaVersion(found: 0, supported: 1)),
        InvalidSettingsCase(
            testDescription: "schemaVersion 2", mutate: { $0.schemaVersion = 2 },
            expected: .unsupportedSchemaVersion(found: 2, supported: 1)),
        InvalidSettingsCase(
            testDescription: "globalTuning xyDiscreteEngage 501", mutate: { $0.globalTuning.xyDiscreteEngage = 501 },
            expected: .invalidValue(field: "globalTuning.xyDiscreteEngage", value: "501", expected: "20...500")),
        InvalidSettingsCase(
            testDescription: "globalTuning shift3 override",
            mutate: {
                $0.globalTuning.buttonDebounceOverrides[.shift3] = DebounceConfig(pressMs: -5, releaseMs: 0)
            },
            expected: .invalidValue(
                field: "globalTuning.buttonDebounceOverrides.shift3.pressMs", value: "-5", expected: "0...150")),
        InvalidSettingsCase(
            testDescription: "blinkOnMilliseconds 13", mutate: { $0.ledSettings.blinkOnMilliseconds = 13 },
            expected: .invalidValue(field: "ledSettings.blinkOnMilliseconds", value: "13", expected: "14...3468")),
        InvalidSettingsCase(
            testDescription: "blinkOnMilliseconds 3469", mutate: { $0.ledSettings.blinkOnMilliseconds = 3469 },
            expected: .invalidValue(field: "ledSettings.blinkOnMilliseconds", value: "3469", expected: "14...3468")),
        InvalidSettingsCase(
            testDescription: "blinkOffMilliseconds 0", mutate: { $0.ledSettings.blinkOffMilliseconds = 0 },
            expected: .invalidValue(field: "ledSettings.blinkOffMilliseconds", value: "0", expected: "14...3468")),
        InvalidSettingsCase(
            testDescription: "blinkOffMilliseconds 3469", mutate: { $0.ledSettings.blinkOffMilliseconds = 3469 },
            expected: .invalidValue(field: "ledSettings.blinkOffMilliseconds", value: "3469", expected: "14...3468")),
        InvalidSettingsCase(
            testDescription: "macroRecording fixedDelayMilliseconds -1",
            mutate: { $0.macroRecordingSettings.fixedDelayMilliseconds = -1 },
            expected: .invalidValue(
                field: "macroRecordingSettings.fixedDelayMilliseconds", value: "-1", expected: "0...5000")),
        InvalidSettingsCase(
            testDescription: "macroRecording fixedDelayMilliseconds 5001",
            mutate: { $0.macroRecordingSettings.fixedDelayMilliseconds = 5001 },
            expected: .invalidValue(
                field: "macroRecordingSettings.fixedDelayMilliseconds", value: "5001", expected: "0...5000")),
        InvalidSettingsCase(
            testDescription: "macroRecording timeoutSeconds 4",
            mutate: { $0.macroRecordingSettings.timeoutSeconds = 4 },
            expected: .invalidValue(field: "macroRecordingSettings.timeoutSeconds", value: "4", expected: "5...300")),
        InvalidSettingsCase(
            testDescription: "macroRecording timeoutSeconds 301",
            mutate: { $0.macroRecordingSettings.timeoutSeconds = 301 },
            expected: .invalidValue(field: "macroRecordingSettings.timeoutSeconds", value: "301", expected: "5...300")),
    ]

    @Test(arguments: cases)
    func rejects(_ testCase: InvalidSettingsCase) throws {
        var settings = AppSettings.default
        testCase.mutate(&settings)
        #expect(ProfileFixtures.storeError { try settings.validate() } == testCase.expected)
        let data = try ProfileFixtures.rawEncode(settings)
        #expect(ProfileFixtures.storeError { _ = try ProfileJSON.decodeSettings(from: data) } == testCase.expected)

        let directory = try ProfileFixtures.makeTemporaryDirectory()
        defer { ProfileFixtures.cleanUp(directory) }
        let store = ProfileStore(rootDirectory: directory)
        #expect(ProfileFixtures.storeError { try store.saveSettings(settings) } == testCase.expected)
        #expect(!FileManager.default.fileExists(atPath: store.settingsURL.path))
    }

    @Test func unknownEnumValueIsMalformed() throws {
        let json = try #require(String(bytes: ProfileFixtures.rawEncode(AppSettings.default), encoding: .utf8))
            .replacingOccurrences(of: #""hidOpenMode":"shared""#, with: #""hidOpenMode":"exclusive""#)
        let error = ProfileFixtures.storeError { _ = try ProfileJSON.decodeSettings(from: Data(json.utf8)) }
        guard case .malformedJSON = error else {
            Issue.record("Expected malformedJSON, got \(String(describing: error))")
            return
        }
    }
}

@Suite("Blink cadence quantization")
struct BlinkQuantizationTests {
    static let edgeCases: [(Int, UInt8)] = [
        (0, 1), (-5, 1), (6, 1), (13, 1), (14, 1), (20, 1), (21, 2), (27, 2), (136, 10),
        (400, 29), (1360, 100), (3461, 254), (3462, 255), (3468, 255), (3469, 255), (100_000, 255), (Int.max / 2, 255),
    ]

    @Test(arguments: edgeCases)
    func quantizes(_ milliseconds: Int, _ units: UInt8) {
        #expect(LEDSettings.blinkTimingUnits(milliseconds: milliseconds) == units)
    }

    @Test func everyValidDurationMapsIntoHardwareRange() throws {
        var previous: UInt8 = 0
        for milliseconds in ProfileSchema.blinkMillisecondsRange {
            let units = LEDSettings.blinkTimingUnits(milliseconds: milliseconds)
            #expect(HardwareConstants.blinkTimingRange.contains(units))
            #expect(units >= previous)
            previous = units
        }
        #expect(LEDSettings.blinkTimingUnits(milliseconds: ProfileSchema.blinkMillisecondsRange.lowerBound) == 1)
        #expect(LEDSettings.blinkTimingUnits(milliseconds: ProfileSchema.blinkMillisecondsRange.upperBound) == 255)
    }

    @Test func defaultCadence() {
        let report = LEDSettings.default.blinkTimingReport
        #expect(report.onTime == 29)
        #expect(report.offTime == 29)
        #expect(report.bytes == [0x02, 29, 29])
    }

    @Test func matchesCapturedBlinkFrame() {
        // `blink --on 100 --off 100` read back from the real device.
        let settings = LEDSettings(blinkOnMilliseconds: 1360, blinkOffMilliseconds: 1360)
        #expect(settings.blinkTimingReport.bytes == CapturedFrames.blink100By100)
    }

    @Test func asymmetricCadenceAndExtremes() {
        let settings = LEDSettings(blinkOnMilliseconds: 14, blinkOffMilliseconds: 3468)
        #expect(settings.blinkTimingReport == (try? BlinkTimingReport(onTime: 1, offTime: 255)))
    }
}
