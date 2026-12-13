// Previews of the editor parts, built only from synthetic profiles kept in `@State`. They never create an
// `AppModel`, so they never read `~/Library/Application Support/open-swsc` or open the controller.

#if DEBUG
    import OpenSWSCCore
    import SwiftUI
    import SWSCKit

    private enum PreviewData {
        static let base = LayerKey(position: .position1)
        static let shift1 = LayerKey(position: .position1, shiftMask: .shift1)

        static let buildOrder = MacroDefinition(
            name: "Build Order",
            playbackMode: .playOnce,
            overlapPolicy: .ignoreWhileRunning,
            steps: [
                .keyTap(EditorFormatting.combo(keyCode: 11, modifiers: [])),
                .delay(milliseconds: 40),
                .keyDown(keyCode: 56, modifiers: []),
                .mouseClick(button: .left, clickCount: 1),
                .keyUp(keyCode: 56, modifiers: []),
            ]
        )

        static let profile = Profile(
            name: "RTS: Generic",
            associatedBundleIDs: ["com.blizzard.starcraft2", "com.example.not-installed"],
            defaultAxes: AxisConfig(
                xy: .discreteDirections(
                    left: .keyHold(EditorFormatting.combo(keyCode: 123, modifiers: [])),
                    right: .keyHold(EditorFormatting.combo(keyCode: 124, modifiers: [])),
                    forward: .keyHold(EditorFormatting.combo(keyCode: 126, modifiers: [])),
                    back: .keyHold(EditorFormatting.combo(keyCode: 125, modifiers: []))
                ),
                rz: .continuousScroll(axis: .vertical, speed: 1.5, invert: false, curve: .quadratic)
            ),
            layers: [
                base: Layer(buttons: [
                    .button1: ButtonBinding(
                        label: "Select All", action: .keyTap(EditorFormatting.combo(keyCode: 0, modifiers: [.command]))),
                    .button2: ButtonBinding(action: .mouseClick(button: .right, clickCount: 2)),
                    .button3: ButtonBinding(label: "Build", action: .macro(buildOrder)),
                ]),
                shift1: Layer(buttons: [
                    .button2: ButtonBinding(action: .disabled)
                ]),
            ]
        )
    }

    private struct InspectorPreview: View {
        @State private var profile = PreviewData.profile
        @State private var control: EditableControl
        let layer: LayerKey

        init(control: EditableControl, layer: LayerKey) {
            _control = State(initialValue: control)
            self.layer = layer
        }

        var body: some View {
            Form {
                BindingInspectorSections(profile: $profile, layer: layer, control: $control)
            }
            .formStyle(.grouped)
            .frame(width: 360, height: 720)
        }
    }

    private struct MacroPreview: View {
        @State private var macro = PreviewData.buildOrder

        var body: some View {
            Form {
                MacroEditorSections(macro: $macro)
            }
            .formStyle(.grouped)
            .frame(width: 360, height: 640)
        }
    }

    private struct AppsPreview: View {
        @State private var profile = PreviewData.profile

        var body: some View {
            Form {
                AppAssociationSections(profile: $profile)
            }
            .formStyle(.grouped)
            .frame(width: 360, height: 360)
        }
    }

    #Preview("Button macro, Base layer") {
        InspectorPreview(control: .button(.button3), layer: PreviewData.base)
    }

    #Preview("Inherited binding, Shift 1 (dark)") {
        InspectorPreview(control: .button(.button1), layer: PreviewData.shift1)
            .preferredColorScheme(.dark)
    }

    #Preview("Puck X/Y directions") {
        InspectorPreview(control: .puckXY, layer: PreviewData.base)
    }

    #Preview("Twist scroll") {
        InspectorPreview(control: .puckRz, layer: PreviewData.shift1)
    }

    #Preview("Macro editor") {
        MacroPreview()
    }

    #Preview("App associations") {
        AppsPreview()
    }
#endif
