// Xcode previews of the visualizer, built from synthetic values only: no `AppModel`, runtime,
// `ProfileStore`, or USB device is involved.

#if DEBUG
    import OpenSWSCCore
    import SwiftUI
    import SWSCKit
    import SWSCRuntime

    /// Synthetic values for the previews.
    private enum PreviewFixtures {
        static let profile = Profile(
            name: "Photo Editing",
            defaultAxes: AxisConfig(
                xy: .discreteDirections(
                    left: .keyTap(KeyCombo(keyCode: 123)),
                    right: .keyTap(KeyCombo(keyCode: 124)),
                    forward: .keyTap(KeyCombo(keyCode: 126)),
                    back: .keyTap(KeyCombo(keyCode: 125))
                ),
                rz: .continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear)
            ),
            layers: [
                LayerKey(position: .position2): Layer(buttons: [
                    .button1: ButtonBinding(
                        label: "Save", action: .keyTap(KeyCombo(keyCode: 1, modifiers: [.command]))),
                    .button2: ButtonBinding(action: .keyTap(KeyCombo(keyCode: 6, modifiers: [.command, .shift]))),
                    .button3: ButtonBinding(label: "Export", action: .macro(MacroDefinition(name: "Export JPEG"))),
                    .button4: ButtonBinding(action: .disabled),
                    .button5: ButtonBinding(action: .mouseClick(button: .left, clickCount: 2)),
                    .zoomIn: ButtonBinding(
                        label: "Zoom In", action: .keyTap(KeyCombo(keyCode: 24, modifiers: [.command]))),
                    .zoomOut: ButtonBinding(
                        label: "Zoom Out", action: .keyTap(KeyCombo(keyCode: 27, modifiers: [.command]))),
                    .rec: ButtonBinding(
                        label: "Record", action: .keyTap(KeyCombo(keyCode: 15, modifiers: [.command, .option]))),
                ]),
                LayerKey(position: .position2, shiftMask: .shift1): Layer(buttons: [
                    .button1: ButtonBinding(
                        label: "Save As", action: .keyTap(KeyCombo(keyCode: 1, modifiers: [.command, .shift])))
                ]),
            ]
        )

        static let liveLayer = LayerKey(position: .position2, shiftMask: .shift1)

        /// Connected, `Shift 1` held, puck deflected right and forward, `Button 3` and `REC` blinking.
        static var connected: RuntimeSnapshot {
            var modes = LEDPolicyEvaluator().modes(profile: profile, layer: liveLayer, recLEDMode: .fastBlink)
            modes[2] = .fastBlink
            let leds = LEDPolicyEvaluator.report(from: modes)
            return RuntimeSnapshot(
                isRunning: true,
                connectionState: .connected(HIDDeviceInfo(product: "SideWinder Strategic Commander")),
                openMode: .shared,
                rawPuck: RawPuckValues(x: 300, y: -140, rz: -260),
                conditionedPuck: ConditionedPuckValues(x: 0.46, y: -0.05, rz: -0.13),
                pressedButtons: [.button2, .shift1],
                engagedDirections: [.right],
                profileSwitchPosition: .position2,
                shiftMask: .shift1,
                activeLayer: liveLayer,
                activeProfile: profile,
                desiredLEDs: leds,
                appliedLEDs: leds
            )
        }

        static func state(
            snapshot: RuntimeSnapshot,
            editingLayer: LayerKey,
            follows: Bool,
            selected: EditableControl
        ) -> VisualizerState {
            VisualizerState(
                snapshot: snapshot,
                profile: profile,
                settings: .default,
                editingLayer: editingLayer,
                followsHardwareSwitch: follows,
                selectedControl: selected
            )
        }
    }

    #Preview("Connected") {
        ControllerSchematicView(
            state: PreviewFixtures.state(
                snapshot: PreviewFixtures.connected,
                editingLayer: PreviewFixtures.liveLayer,
                follows: true,
                selected: .button(.button1)
            ),
            actions: .inert
        )
        .frame(width: 560, height: 780)
    }

    #Preview("Offline, narrow") {
        ControllerSchematicView(
            state: PreviewFixtures.state(
                snapshot: RuntimeSnapshot(isRunning: true, connectionState: .waitingForDevice),
                editingLayer: LayerKey(position: .position2),
                follows: false,
                selected: .puckXY
            ),
            actions: .inert
        )
        .frame(width: 380, height: 900)
        .preferredColorScheme(.dark)
    }
#endif
