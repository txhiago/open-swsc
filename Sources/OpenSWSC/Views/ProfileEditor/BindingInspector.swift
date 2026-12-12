// The binding inspector for the control selected in the visualizer (or in the picker here): a button's
// label and action, or the puck's X/Y or twist axis mode, in the edited layer.

import SwiftUI
import SWSCKit

struct BindingInspectorSections: View {
    let profile: Binding<Profile>
    let layer: LayerKey
    let control: Binding<EditableControl>

    var body: some View {
        Section {
            Picker("Control", selection: control) {
                ForEach(EditableControl.allCases, id: \.self) { value in
                    Text(value.displayName).tag(value)
                }
            }
        } header: {
            Text("Binding")
        } footer: {
            Text("Click a control on the controller picture, or choose it here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        switch control.wrappedValue {
        case let .button(button):
            ButtonBindingSections(profile: profile, button: button, layer: layer)
                .id("\(button.rawValue)-\(layer.rawValue)-\(profile.wrappedValue.id)")
        case .puckXY:
            AxisBindingSections(profile: profile, layer: layer, axis: .xy)
                .id("xy-\(layer.rawValue)-\(profile.wrappedValue.id)")
        case .puckRz:
            AxisBindingSections(profile: profile, layer: layer, axis: .rz)
                .id("rz-\(layer.rawValue)-\(profile.wrappedValue.id)")
        }
    }
}

// MARK: - Buttons

private struct ButtonBindingSections: View {
    let profile: Binding<Profile>
    let button: MappableButton
    let layer: LayerKey

    private var own: ButtonBinding? {
        ProfileEdits.ownBinding(of: button, in: layer, profile: profile.wrappedValue)
    }

    var body: some View {
        let own = own
        let action = own?.action ?? .none
        Section {
            origin(own: own)
            CommittingTextField(
                title: "Label",
                value: own?.label ?? "",
                prompt: "Shown on the controller picture"
            ) { text in
                store { current in ButtonBinding(label: text, action: current?.action ?? .none) }
                return true
            }
            ActionEditorView(
                action: action,
                newMacroName: own?.label ?? button.physicalButton.displayName
            ) { newAction in
                store { current in ButtonBinding(label: current?.label, action: newAction) }
            }
            if own != nil {
                HStack {
                    Spacer()
                    Button("Clear Binding", role: .destructive) { store { _ in nil } }
                        .help(layer.shiftMask == .base ? "Remove this button's binding."
                            : "Remove this layer's binding, so the button uses the Base layer again (if fallback is on).")
                }
            }
        } header: {
            Text("\(button.physicalButton.displayName) · \(EditorFormatting.describe(layer))")
        }

        if case let .macro(macro) = action {
            MacroEditorSections(macro: macro) { newMacro in
                store { current in ButtonBinding(label: current?.label, action: .macro(newMacro)) }
            }
        }
    }

    @ViewBuilder
    private func origin(own: ButtonBinding?) -> some View {
        let value = profile.wrappedValue
        if let inherited = ProfileEdits.inheritedAction(of: button, in: layer, profile: value) {
            EditorNote(
                text: "Inherits from Base: \(EditorFormatting.text(for: inherited)). Bind an action here to override it, or choose Disabled to block it.",
                systemImage: "arrow.turn.down.right",
                tint: .accentColor
            )
        } else if own?.action == .disabled, layer.shiftMask != .base {
            EditorNote(text: "Disabled here: the Base-layer binding is blocked in this layer.", systemImage: "nosign")
        } else if layer.shiftMask != .base, !value.fallbackToBaseLayer, (own?.action ?? Action.none) == Action.none {
            EditorNote(text: "Base-layer fallback is off for this profile, so this button does nothing here.")
        }
    }

    /// Reads the binding fresh, applies `change`, and saves (with pruning).
    private func store(_ change: (ButtonBinding?) -> ButtonBinding?) {
        let current = profile.wrappedValue
        let existing = ProfileEdits.ownBinding(of: button, in: layer, profile: current)
        let updated = ProfileEdits.setting(change(existing), for: button, in: layer, of: current)
        if updated != current { profile.wrappedValue = updated }
    }
}

// MARK: - Axes

enum EditedAxis {
    case xy
    case rz
}

private struct AxisBindingSections: View {
    let profile: Binding<Profile>
    let layer: LayerKey
    let axis: EditedAxis

    var body: some View {
        let value = profile.wrappedValue
        let hasOverride = ProfileEdits.hasAxesOverride(in: layer, profile: value)
        let config = ProfileEdits.editedAxes(in: layer, profile: value)

        Section {
            Picker("Applies to", selection: Binding(
                get: { hasOverride },
                set: { enabled in
                    let current = profile.wrappedValue
                    let updated = ProfileEdits.settingAxesOverride(enabled, in: layer, of: current)
                    if updated != current { profile.wrappedValue = updated }
                }
            )) {
                Text("Use profile default axes").tag(false)
                Text("Override axes for this layer").tag(true)
            }
            .pickerStyle(.radioGroup)
            if !hasOverride, ProfileEdits.inheritsBaseAxesOverride(in: layer, profile: value) {
                EditorNote(
                    text: "This layer currently uses the Base layer's axis override, so changes to the profile default do not affect it. Override this layer to change it here.",
                    systemImage: "arrow.turn.down.right",
                    tint: .accentColor
                )
            } else if !hasOverride {
                EditorNote(text: "Changes apply to every layer of this profile without its own axis override.")
            }
        } header: {
            Text("\(axis == .xy ? "Puck X/Y" : "Puck Twist (Rz)") · \(EditorFormatting.describe(layer))")
        }

        switch axis {
        case .xy:
            PuckXYEditor(binding: config.xy) { newBinding in
                save { $0.xy = newBinding }
            }
        case .rz:
            TwistEditor(binding: config.rz) { newBinding in
                save { $0.rz = newBinding }
            }
        }
    }

    private func save(_ change: (inout AxisConfig) -> Void) {
        let current = profile.wrappedValue
        var config = ProfileEdits.editedAxes(in: layer, profile: current)
        change(&config)
        let updated = ProfileEdits.settingEditedAxes(config, in: layer, of: current)
        if updated != current { profile.wrappedValue = updated }
    }
}

/// The `X`/`Y` modes.
private enum PuckXYMode: String, CaseIterable, Identifiable {
    case disabled
    case discreteDirections
    case continuousScroll
    case continuousMouse

    var id: String { rawValue }

    init(_ binding: PuckXYBinding) {
        switch binding {
        case .disabled: self = .disabled
        case .discreteDirections: self = .discreteDirections
        case .continuousScroll: self = .continuousScroll
        case .continuousMouse: self = .continuousMouse
        }
    }

    var title: String {
        switch self {
        case .disabled: return "Off"
        case .discreteDirections: return "Directions (keys or actions)"
        case .continuousScroll: return "Scroll"
        case .continuousMouse: return "Mouse Pointer"
        }
    }
}

private struct PuckXYEditor: View {
    let binding: PuckXYBinding
    let onChange: (PuckXYBinding) -> Void

    var body: some View {
        Section {
            Picker("Mode", selection: Binding(get: { PuckXYMode(binding) }, set: choose)) {
                ForEach(PuckXYMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            switch binding {
            case .disabled:
                EditorNote(text: "Puck movement on X and Y is ignored.")
            case .discreteDirections:
                EditorNote(text: "Each direction triggers its action past the engage threshold (Hardware & LEDs).")
            case let .continuousScroll(speed, invertX, invertY, curve):
                SpeedEditor(value: speed) { onChange(.continuousScroll(speed: $0, invertX: invertX, invertY: invertY, curve: curve)) }
                CurvePicker(curve: curve) { onChange(.continuousScroll(speed: speed, invertX: invertX, invertY: invertY, curve: $0)) }
                Toggle("Invert X", isOn: Binding(get: { invertX }, set: { onChange(.continuousScroll(speed: speed, invertX: $0, invertY: invertY, curve: curve)) }))
                Toggle("Invert Y", isOn: Binding(get: { invertY }, set: { onChange(.continuousScroll(speed: speed, invertX: invertX, invertY: $0, curve: curve)) }))
            case let .continuousMouse(speed, invertX, invertY, curve, hold):
                SpeedEditor(value: speed) { onChange(.continuousMouse(speed: $0, invertX: invertX, invertY: invertY, curve: curve, holdMouseButton: hold)) }
                CurvePicker(curve: curve) { onChange(.continuousMouse(speed: speed, invertX: invertX, invertY: invertY, curve: $0, holdMouseButton: hold)) }
                Toggle("Invert X", isOn: Binding(get: { invertX }, set: { onChange(.continuousMouse(speed: speed, invertX: $0, invertY: invertY, curve: curve, holdMouseButton: hold)) }))
                Toggle("Invert Y", isOn: Binding(get: { invertY }, set: { onChange(.continuousMouse(speed: speed, invertX: invertX, invertY: $0, curve: curve, holdMouseButton: hold)) }))
                Picker("Hold while moving", selection: Binding(
                    get: { hold },
                    set: { onChange(.continuousMouse(speed: speed, invertX: invertX, invertY: invertY, curve: curve, holdMouseButton: $0)) }
                )) {
                    Text("Nothing").tag(MouseButton?.none)
                    ForEach(MouseButton.allCases, id: \.self) { button in
                        Text("\(EditorFormatting.name(of: button)) Button (drag)").tag(MouseButton?.some(button))
                    }
                }
            }
        } header: {
            Text("X/Y Mode")
        }

        if case let .discreteDirections(left, right, forward, back) = binding {
            DirectionSection(title: "Left (X < 0)", action: left) {
                onChange(.discreteDirections(left: $0, right: right, forward: forward, back: back))
            }
            DirectionSection(title: "Right (X > 0)", action: right) {
                onChange(.discreteDirections(left: left, right: $0, forward: forward, back: back))
            }
            DirectionSection(title: "Forward (Y < 0)", action: forward) {
                onChange(.discreteDirections(left: left, right: right, forward: $0, back: back))
            }
            DirectionSection(title: "Back (Y > 0)", action: back) {
                onChange(.discreteDirections(left: left, right: right, forward: forward, back: $0))
            }
        }
    }

    /// Switches mode, keeping speed, curve, and invert flags between the two continuous modes.
    private func choose(_ mode: PuckXYMode) {
        guard mode != PuckXYMode(binding) else { return }
        var speed = 1.0, invertX = false, invertY = false, curve = ResponseCurve.linear
        switch binding {
        case let .continuousScroll(s, x, y, c), let .continuousMouse(s, x, y, c, _):
            (speed, invertX, invertY, curve) = (s, x, y, c)
        default:
            break
        }
        switch mode {
        case .disabled: onChange(.disabled)
        case .discreteDirections: onChange(.discreteDirections(left: nil, right: nil, forward: nil, back: nil))
        case .continuousScroll: onChange(.continuousScroll(speed: speed, invertX: invertX, invertY: invertY, curve: curve))
        case .continuousMouse:
            onChange(.continuousMouse(speed: speed, invertX: invertX, invertY: invertY, curve: curve, holdMouseButton: nil))
        }
    }
}

/// The `Rz` modes.
private enum TwistMode: String, CaseIterable, Identifiable {
    case disabled
    case discreteDirections
    case continuousScroll

    var id: String { rawValue }

    init(_ binding: TwistBinding) {
        switch binding {
        case .disabled: self = .disabled
        case .discreteDirections: self = .discreteDirections
        case .continuousScroll: self = .continuousScroll
        }
    }

    var title: String {
        switch self {
        case .disabled: return "Off"
        case .discreteDirections: return "Directions (keys or actions)"
        case .continuousScroll: return "Scroll"
        }
    }
}

private struct TwistEditor: View {
    let binding: TwistBinding
    let onChange: (TwistBinding) -> Void

    var body: some View {
        Section {
            Picker("Mode", selection: Binding(get: { TwistMode(binding) }, set: choose)) {
                ForEach(TwistMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            switch binding {
            case .disabled:
                EditorNote(text: "Twisting the puck is ignored.")
            case .discreteDirections:
                EditorNote(text: "Each direction triggers its action past the engage threshold (Hardware & LEDs).")
            case let .continuousScroll(scrollAxis, speed, invert, curve):
                Picker("Scrolls", selection: Binding(
                    get: { scrollAxis },
                    set: { onChange(.continuousScroll(axis: $0, speed: speed, invert: invert, curve: curve)) }
                )) {
                    Text("Vertically").tag(ScrollAxis.vertical)
                    Text("Horizontally").tag(ScrollAxis.horizontal)
                }
                .pickerStyle(.segmented)
                SpeedEditor(value: speed) { onChange(.continuousScroll(axis: scrollAxis, speed: $0, invert: invert, curve: curve)) }
                CurvePicker(curve: curve) { onChange(.continuousScroll(axis: scrollAxis, speed: speed, invert: invert, curve: $0)) }
                Toggle("Invert", isOn: Binding(get: { invert }, set: { onChange(.continuousScroll(axis: scrollAxis, speed: speed, invert: $0, curve: curve)) }))
            }
        } header: {
            Text("Twist Mode")
        }

        if case let .discreteDirections(counterClockwise, clockwise) = binding {
            DirectionSection(title: "Counterclockwise (Rz < 0)", action: counterClockwise) {
                onChange(.discreteDirections(counterClockwise: $0, clockwise: clockwise))
            }
            DirectionSection(title: "Clockwise (Rz > 0)", action: clockwise) {
                onChange(.discreteDirections(counterClockwise: counterClockwise, clockwise: $0))
            }
        }
    }

    private func choose(_ mode: TwistMode) {
        guard mode != TwistMode(binding) else { return }
        switch mode {
        case .disabled: onChange(.disabled)
        case .discreteDirections: onChange(.discreteDirections(counterClockwise: nil, clockwise: nil))
        case .continuousScroll: onChange(.continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear))
        }
    }
}

/// One discrete direction with a compact action editor; `.none` is stored as `nil`.
private struct DirectionSection: View {
    let title: String
    let action: Action?
    let onChange: (Action?) -> Void

    var body: some View {
        Section(title) {
            ActionEditorView(
                action: action ?? .none,
                allowsDisabled: false,
                editsMacroInSheet: true,
                newMacroName: title
            ) { newAction in
                onChange(newAction == .none ? nil : newAction)
            }
        }
    }
}

private struct CurvePicker: View {
    let curve: ResponseCurve
    let onChange: (ResponseCurve) -> Void

    var body: some View {
        Picker("Response", selection: Binding(get: { curve }, set: { onChange($0) })) {
            Text("Linear").tag(ResponseCurve.linear)
            Text("Quadratic").tag(ResponseCurve.quadratic)
            Text("Cubic").tag(ResponseCurve.cubic)
        }
        .help("Quadratic and cubic curves give finer control near the center.")
    }
}
