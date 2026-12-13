// `VisualizerState`, `BlinkCadence`, `BindingSummary`, and `ActionSummary`: pure values built from hand-written
// snapshots and profiles, so no runtime, store, or device is involved.

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

private enum VisualizerFixtures {
    static let profileID = UUID.fixture("00000000-0000-4000-8000-00000000C003")
    static let otherID = UUID.fixture("00000000-0000-4000-8000-00000000C004")

    static let mouseAxes = AxisConfig(
        xy: .continuousMouse(speed: 1, invertX: false, invertY: false, curve: .linear, holdMouseButton: nil),
        rz: .continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear)
    )
    static let directionAxes = AxisConfig(
        xy: .discreteDirections(left: nil, right: nil, forward: nil, back: nil),
        rz: .discreteDirections(counterClockwise: nil, clockwise: nil)
    )

    /// Position 1 base: `Button 1` taps `A`, `Button 2` is disabled, `Button 3` holds `S` labelled "Attack",
    /// `Button 4` is disabled with a label, and the axes are overridden. Shift 1: `Button 5` taps `S`.
    static func profile(fallback: Bool = true) -> Profile {
        Profile(
            id: profileID,
            name: "Visual",
            fallbackToBaseLayer: fallback,
            tuningOverride: HardwareTuning(xyDiscreteEngage: 300),
            defaultAxes: directionAxes,
            layers: [
                CoreFixtures.p1Base: Layer(
                    buttons: [
                        .button1: ButtonBinding(action: .keyTap(CoreFixtures.keyA)),
                        .button2: ButtonBinding(action: .disabled),
                        .button3: ButtonBinding(label: "  Attack  ", action: .keyHold(CoreFixtures.keyS)),
                        .button4: ButtonBinding(label: "Off!", action: .disabled),
                    ],
                    axesOverride: mouseAxes
                ),
                CoreFixtures.p1Shift1: Layer(buttons: [.button5: ButtonBinding(action: .keyTap(CoreFixtures.keyS))]),
            ]
        )
    }

    static func ledReport(_ modes: [LEDMode]) -> LEDStateReport {
        LEDPolicyEvaluator.report(from: modes)
    }

    static func blink(_ onTime: UInt8, _ offTime: UInt8) throws -> BlinkTimingReport {
        try BlinkTimingReport(onTime: onTime, offTime: offTime)
    }

    static func state(
        snapshot: RuntimeSnapshot = RuntimeSnapshot(),
        profile: Profile? = profile(),
        settings: AppSettings = .default,
        layer: LayerKey = CoreFixtures.p1Base,
        follows: Bool = true,
        selected: EditableControl = .button(.button1)
    ) -> VisualizerState {
        VisualizerState(
            snapshot: snapshot,
            profile: profile,
            settings: settings,
            editingLayer: layer,
            followsHardwareSwitch: follows,
            selectedControl: selected
        )
    }
}

@Suite("VisualizerState")
struct VisualizerStateTests {
    @Test("Without a controller the LEDs are a policy preview with the settings' blink cadence")
    func previewLEDs() {
        let settings = AppSettings.default
        let profile = VisualizerFixtures.profile()
        let state = VisualizerFixtures.state(profile: profile, settings: settings)

        #expect(state.ledSource == .preview)
        #expect(!state.isConnected)
        #expect(
            state.ledModes
                == LEDPolicyEvaluator(settings: settings.ledSettings).modes(
                    profile: profile, layer: CoreFixtures.p1Base)
        )
        #expect(state.ledModes[0] == .solid)
        #expect(state.ledModes[5] == .off)
        #expect(state.blinkCadence == BlinkCadence(settings.ledSettings.blinkTimingReport))

        let paused = VisualizerFixtures.state(snapshot: RuntimeSnapshot(isPaused: true))
        #expect(paused.ledModes == Array(repeating: .off, count: HardwareConstants.ledSlotCount))
    }

    @Test("With a controller the LEDs show appliedLEDs, else desiredLEDs, and the live blink cadence")
    func liveLEDs() throws {
        let desired = VisualizerFixtures.ledReport([.solid, .fastBlink])
        let applied = VisualizerFixtures.ledReport([.off, .off, .solid, .off, .off, .off, .fastBlink])
        let desiredTiming = try VisualizerFixtures.blink(10, 20)
        let appliedTiming = try VisualizerFixtures.blink(30, 40)

        let desiredOnly = VisualizerFixtures.state(
            snapshot: RuntimeSnapshot(
                connectionState: .connected(HIDDeviceInfo()),
                desiredLEDs: desired,
                desiredBlinkTiming: desiredTiming
            )
        )
        #expect(desiredOnly.ledSource == .live)
        #expect(desiredOnly.ledModes == [.solid, .fastBlink, .off, .off, .off, .off, .off])
        #expect(desiredOnly.blinkCadence == BlinkCadence(desiredTiming))

        let withApplied = VisualizerFixtures.state(
            snapshot: RuntimeSnapshot(
                connectionState: .connected(HIDDeviceInfo()),
                desiredLEDs: desired,
                appliedLEDs: applied,
                desiredBlinkTiming: desiredTiming,
                appliedBlinkTiming: appliedTiming
            )
        )
        #expect(withApplied.ledModes == [.off, .off, .solid, .off, .off, .off, .fastBlink])
        #expect(withApplied.blinkCadence == BlinkCadence(appliedTiming))
        #expect(withApplied.ledMode(of: .button3) == .solid)
        #expect(withApplied.ledMode(of: .rec) == .fastBlink)
        #expect(withApplied.ledMode(of: .zoomIn) == nil)
        #expect(withApplied.ledMode(of: .zoomOut) == nil)
    }

    @Test("REC shows Macro Recorder in macro recorder mode and its own binding otherwise")
    func recBinding() {
        let recorder = VisualizerFixtures.state()
        #expect(recorder.binding(of: .rec) == BindingSummary(text: "Macro Recorder", source: .own))

        var settings = AppSettings.default
        settings.recButtonMode = .regularButton
        let regular = VisualizerFixtures.state(settings: settings)
        #expect(regular.binding(of: .rec) == BindingSummary(text: "Unbound", source: .unbound))
    }

    @Test("Bindings, axes, and tuning follow the edited layer and profile")
    func bindingsAxesAndTuning() {
        let base = VisualizerFixtures.state()
        #expect(base.profileName == "Visual")
        #expect(base.bindings.count == MappableButton.allCases.count)
        #expect(base.binding(of: .button1) == BindingSummary(text: "A", source: .own))
        #expect(base.axes == VisualizerFixtures.mouseAxes)
        #expect(base.tuning.xyDiscreteEngage == 300)

        let shifted = VisualizerFixtures.state(layer: CoreFixtures.p1Shift1)
        #expect(shifted.axes == VisualizerFixtures.mouseAxes)
        let otherPosition = VisualizerFixtures.state(layer: CoreFixtures.p2Base)
        #expect(otherPosition.axes == VisualizerFixtures.directionAxes)

        var settings = AppSettings.default
        settings.globalTuning.xyDiscreteEngage = 222
        let noProfile = VisualizerFixtures.state(profile: nil, settings: settings)
        #expect(noProfile.profileName == nil)
        #expect(noProfile.axes == .disabled)
        #expect(noProfile.tuning == settings.globalTuning)
        #expect(noProfile.binding(of: .button1) == BindingSummary(text: "No profile", source: .unbound))
        #expect(noProfile.ledModes[0] == .off)
    }

    @Test("editingDiffersFromLive compares the edited profile and layer with the live ones")
    func editingDiffersFromLive() {
        let profile = VisualizerFixtures.profile()
        let other = Profile(id: VisualizerFixtures.otherID, name: "Other")
        func connected(active: Profile?, layer: LayerKey) -> RuntimeSnapshot {
            RuntimeSnapshot(connectionState: .connected(HIDDeviceInfo()), activeLayer: layer, activeProfile: active)
        }

        let disconnected = VisualizerFixtures.state(snapshot: RuntimeSnapshot(activeProfile: other))
        #expect(!disconnected.editingDiffersFromLive)

        let same = VisualizerFixtures.state(snapshot: connected(active: profile, layer: CoreFixtures.p1Base))
        #expect(same.isEditingActiveProfile)
        #expect(!same.editingDiffersFromLive)

        let otherLayer = VisualizerFixtures.state(snapshot: connected(active: profile, layer: CoreFixtures.p2Base))
        #expect(otherLayer.editingDiffersFromLive)

        let otherProfile = VisualizerFixtures.state(snapshot: connected(active: other, layer: CoreFixtures.p1Base))
        #expect(!otherProfile.isEditingActiveProfile)
        #expect(otherProfile.editingDiffersFromLive)
    }

    @Test("Pressed buttons, selection, and puck deflection come from the snapshot and the editor")
    func liveInputHelpers() {
        let state = VisualizerFixtures.state(
            snapshot: RuntimeSnapshot(rawPuck: RawPuckValues(x: 0, y: -3, rz: 0), pressedButtons: [.shift2]),
            follows: false,
            selected: .puckRz
        )

        #expect(state.isPressed(.shift2))
        #expect(!state.isPressed(.button1))
        #expect(state.isSelected(.puckRz))
        #expect(!state.isSelected(.puckXY))
        #expect(!state.followsHardwareSwitch)
        #expect(state.isPuckXYDeflected)
        #expect(!state.isPuckRzDeflected)

        let twisted = VisualizerFixtures.state(snapshot: RuntimeSnapshot(rawPuck: RawPuckValues(x: 2, rz: 5)))
        #expect(twisted.isPuckXYDeflected)
        #expect(twisted.isPuckRzDeflected)
        let resting = VisualizerFixtures.state()
        #expect(!resting.isPuckXYDeflected)
        #expect(!resting.isPuckRzDeflected)
    }
}

@Suite("BlinkCadence")
struct BlinkCadenceTests {
    @Test("Phases are at least 20 ms and come from hardware units of ~13.6 ms")
    func phases() throws {
        let clamped = BlinkCadence(onSeconds: 0.001, offSeconds: -1)
        #expect(clamped.onSeconds == 0.02)
        #expect(clamped.offSeconds == 0.02)

        let report = BlinkCadence(try BlinkTimingReport(onTime: 10, offTime: 100))
        #expect(abs(report.onSeconds - 0.136) < 1e-9)
        #expect(abs(report.offSeconds - 1.36) < 1e-9)
        #expect(report.accessibilityDescription == "136 ms on, 1360 ms off")
    }

    @Test("Intensity ramps up and down within the On phase and is zero in the Off phase")
    func intensity() {
        let cadence = BlinkCadence(onSeconds: 1, offSeconds: 1)
        func at(_ seconds: Double) -> Double {
            cadence.intensity(at: Date(timeIntervalSinceReferenceDate: seconds))
        }

        #expect(abs(at(0.01) - 0.2) < 1e-9)
        #expect(at(0.5) == 1)
        #expect(abs(at(0.99) - 0.2) < 1e-6)
        #expect(at(1.5) == 0)
        #expect(at(2.5) == 1)
        #expect(cadence.accessibilityDescription == "1000 ms on, 1000 ms off")

        let short = BlinkCadence(onSeconds: 0.04, offSeconds: 0.04)
        #expect(at(0.0) == 0)
        #expect(short.intensity(at: Date(timeIntervalSinceReferenceDate: 0.02)) == 1)
    }
}

@Suite("BindingSummary")
struct BindingSummaryTests {
    @Test("Own bindings use the trimmed label, else the action text")
    func ownBindings() {
        let profile = VisualizerFixtures.profile()
        let layer = CoreFixtures.p1Base

        #expect(
            BindingSummary.resolve(.button1, in: layer, profile: profile) == BindingSummary(text: "A", source: .own))
        #expect(
            BindingSummary.resolve(.button2, in: layer, profile: profile)
                == BindingSummary(text: "Disabled", source: .disabled)
        )
        #expect(
            BindingSummary.resolve(.button3, in: layer, profile: profile)
                == BindingSummary(text: "Attack", source: .own)
        )
        #expect(
            BindingSummary.resolve(.button4, in: layer, profile: profile)
                == BindingSummary(text: "Off!", source: .disabled)
        )
        #expect(
            BindingSummary.resolve(.button6, in: layer, profile: profile)
                == BindingSummary(text: "Unbound", source: .unbound)
        )
        #expect(
            BindingSummary.resolve(.button1, in: layer, profile: nil)
                == BindingSummary(text: "No profile", source: .unbound)
        )
    }

    @Test("Shifted layers inherit from the base layer unless fallback is off")
    func inheritedBindings() {
        let profile = VisualizerFixtures.profile()
        let layer = CoreFixtures.p1Shift1

        #expect(
            BindingSummary.resolve(.button1, in: layer, profile: profile)
                == BindingSummary(text: "A", source: .baseFallback)
        )
        #expect(
            BindingSummary.resolve(.button2, in: layer, profile: profile)
                == BindingSummary(text: "Disabled in base layer", source: .disabled)
        )
        #expect(
            BindingSummary.resolve(.button3, in: layer, profile: profile)
                == BindingSummary(text: "Attack", source: .baseFallback)
        )
        #expect(
            BindingSummary.resolve(.button5, in: layer, profile: profile)
                == BindingSummary(text: "S", source: .own)
        )
        #expect(
            BindingSummary.resolve(.button6, in: layer, profile: profile)
                == BindingSummary(text: "Unbound", source: .unbound)
        )
        #expect(
            BindingSummary.resolve(.button1, in: layer, profile: VisualizerFixtures.profile(fallback: false))
                == BindingSummary(text: "Unbound", source: .unbound)
        )
    }

    @Test("Accessibility descriptions name the source")
    func accessibility() {
        #expect(BindingSummary(text: "A", source: .own).accessibilityDescription == "Bound to A")
        #expect(BindingSummary(text: "A", source: .baseFallback).accessibilityDescription == "Uses the base layer: A")
        #expect(BindingSummary(text: "Disabled", source: .disabled).accessibilityDescription == "Disabled")
        #expect(BindingSummary(text: "x", source: .unbound).accessibilityDescription == "Unbound")
    }
}

@Suite("ActionSummary")
struct ActionSummaryTests {
    @Test("Every action kind has a compact text")
    func actionTexts() {
        let macro = MacroDefinition(name: "  Build  ")
        let cases: [(Action, String)] = [
            (.none, "Unbound"),
            (.disabled, "Disabled"),
            (.keyTap(KeyCombo(keyCode: 0, modifiers: [.command])), "⌘A"),
            (.keyHold(KeyCombo(keyCode: 1)), "Hold S"),
            (.mouseButtonHold(.right), "Hold Right Mouse"),
            (.mouseClick(button: .left, clickCount: 0), "Left Click"),
            (.mouseClick(button: .left, clickCount: 1), "Left Click"),
            (.mouseClick(button: .middle, clickCount: 2), "Double Middle Click"),
            (.mouseClick(button: .right, clickCount: 3), "Right Click ×3"),
            (.scrollStep(deltaX: -1, deltaY: 4), "Scroll -1, 4"),
            (.macro(macro), "Macro: Build"),
            (.macro(MacroDefinition(name: "  ")), "Macro"),
        ]
        for (action, expected) in cases {
            #expect(ActionSummary.text(for: action) == expected)
        }
    }

    @Test("Combos use the trimmed display hint, else symbols in fn ⌃⌥⇧⌘ order and the key name")
    func comboTexts() {
        let all = KeyCombo(keyCode: 0, modifiers: [.command, .shift, .function, .control, .option])
        #expect(ActionSummary.text(for: all) == "fn ⌃⌥⇧⌘A")
        #expect(ActionSummary.text(for: KeyCombo(keyCode: 8, modifiers: [.command], displayHint: "  Copy ")) == "Copy")
        #expect(ActionSummary.text(for: KeyCombo(keyCode: 8, displayHint: "   ")) == "C")
        #expect(KeyModifier.allCases.map(ActionSummary.symbol(of:)) == ["⌘", "⇧", "⌥", "⌃", "fn "])
    }

    @Test("Key names cover letters, symbols, F-keys, navigation, and fall back to the code")
    func keyNames() {
        let cases: [(UInt16, String)] = [
            (0, "A"), (11, "B"), (18, "1"), (24, "="), (36, "↩"), (42, "\\"), (48, "⇥"), (49, "Space"),
            (50, "`"), (51, "⌫"), (53, "⎋"), (117, "⌦"), (122, "F1"), (111, "F12"), (115, "Home"),
            (119, "End"), (116, "Page Up"), (121, "Page Down"), (123, "←"), (124, "→"), (125, "↓"),
            (126, "↑"), (10, "Key 10"), (52, "Key 52"), (999, "Key 999"),
        ]
        for (code, expected) in cases {
            #expect(ActionSummary.keyName(code) == expected)
        }
    }

    @Test("Mouse buttons, axis modes, LED modes, masks, and layers have short names")
    func shortNames() {
        #expect(
            [MouseButton.left, .right, .middle, .button4, .button5].map(ActionSummary.name(of:))
                == ["Left", "Right", "Middle", "Button 4", "Button 5"]
        )
        let xy: [PuckXYBinding] = [
            .disabled,
            .discreteDirections(left: nil, right: nil, forward: nil, back: nil),
            .continuousScroll(speed: 1, invertX: false, invertY: false, curve: .linear),
            .continuousMouse(speed: 1, invertX: false, invertY: false, curve: .cubic, holdMouseButton: .left),
        ]
        #expect(xy.map(ActionSummary.modeName(of:)) == ["Off", "Directions", "Scroll", "Pointer"])
        let rz: [TwistBinding] = [
            .disabled,
            .discreteDirections(counterClockwise: nil, clockwise: nil),
            .continuousScroll(axis: .horizontal, speed: 1, invert: true, curve: .quadratic),
        ]
        #expect(rz.map(ActionSummary.modeName(of:)) == ["Off", "Directions", "Scroll"])
        #expect(LEDMode.allCases.map { ActionSummary.describe($0) } == ["off", "on", "blinking"])
        #expect(ActionSummary.describe(ShiftMask.base) == "Base")
        #expect(ActionSummary.describe(ShiftMask([.shift1, .shift3])) == "Shift 1 + Shift 3")
        #expect(ActionSummary.describe(LayerKey(position: .position2, shiftMask: .shift2)) == "Switch 2 · Shift 2")
        #expect(ActionSummary.describe(CoreFixtures.p1Base) == "Switch 1 · Base")
    }
}
