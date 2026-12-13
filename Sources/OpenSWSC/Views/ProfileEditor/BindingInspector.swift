// The binding inspector for the control selected in the visualizer (or in the picker here): a button's
// label and action, or the puck's X/Y or twist axis mode, in the edited layer.

import OpenSWSCCore
import SWSCKit
import SwiftUI

struct BindingInspectorSections: View {
    let profile: Binding<Profile>
    let layer: LayerKey
    let control: Binding<EditableControl>
    var settings: AppSettings = .default
    var onUpdateSettings: ((AppSettings) -> Void)?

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
            if button == .rec, let onUpdateSettings {
                RecButtonSettingsSection(settings: settings, onUpdateSettings: onUpdateSettings)
            }
            ButtonBindingSections(
                profile: profile,
                button: button,
                layer: layer,
                isRecRecorderActive: button == .rec && settings.recButtonMode == .macroRecorder
            )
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

// MARK: - REC Button Mode & Recording Settings

private struct RecButtonSettingsSection: View {
    let settings: AppSettings
    let onUpdateSettings: (AppSettings) -> Void

    private var recording: MacroRecordingSettings { settings.macroRecordingSettings }

    var body: some View {
        Section {
            Picker(
                "REC Button Mode",
                selection: Binding(
                    get: { settings.recButtonMode },
                    set: { mode in
                        guard mode != settings.recButtonMode else { return }
                        var updated = settings
                        updated.recButtonMode = mode
                        onUpdateSettings(updated)
                    }
                )
            ) {
                Text("On-the-Fly Macro Recorder").tag(RecButtonMode.macroRecorder)
                Text("Regular Programmable Button").tag(RecButtonMode.regularButton)
            }

            if settings.recButtonMode == .macroRecorder {
                EditorNote(
                    text:
                        "Press physical REC (red LED blinks), press Button 1–6 (hold Shift for a shifted layer), type keys on your keyboard, then press REC again to save.",
                    systemImage: "record.circle",
                    tint: .red
                )

                Picker(
                    "Recorded Delays",
                    selection: Binding(
                        get: { recording.delayMode },
                        set: { mode in
                            guard mode != recording.delayMode else { return }
                            updateRecording { $0.delayMode = mode }
                        }
                    )
                ) {
                    Text("Real-Time Delays").tag(MacroRecordingDelayMode.realTime)
                    Text("Fixed Delay").tag(MacroRecordingDelayMode.fixed)
                }
                .pickerStyle(.segmented)

                if recording.delayMode == .fixed {
                    Stepper(
                        value: Binding(
                            get: { recording.fixedDelayMilliseconds },
                            set: { value in
                                let clamped = min(
                                    max(value, ProfileSchema.macroRecordingFixedDelayRange.lowerBound),
                                    ProfileSchema.macroRecordingFixedDelayRange.upperBound
                                )
                                guard clamped != recording.fixedDelayMilliseconds else { return }
                                updateRecording { $0.fixedDelayMilliseconds = clamped }
                            }
                        ),
                        in: ProfileSchema.macroRecordingFixedDelayRange,
                        step: 10
                    ) {
                        LabeledContent("Fixed Delay") {
                            Text(
                                recording.fixedDelayMilliseconds == 0
                                    ? "None (0 ms)" : "\(recording.fixedDelayMilliseconds) ms"
                            )
                            .monospacedDigit()
                        }
                    }
                }

                Toggle(
                    "Cancel recording with Escape",
                    isOn: Binding(
                        get: { recording.cancelOnEscape },
                        set: { enabled in
                            guard enabled != recording.cancelOnEscape else { return }
                            updateRecording { $0.cancelOnEscape = enabled }
                        }
                    ))

                Stepper(
                    value: Binding(
                        get: { recording.timeoutSeconds },
                        set: { value in
                            let clamped = min(
                                max(value, ProfileSchema.macroRecordingTimeoutSecondsRange.lowerBound),
                                ProfileSchema.macroRecordingTimeoutSecondsRange.upperBound
                            )
                            guard clamped != recording.timeoutSeconds else { return }
                            updateRecording { $0.timeoutSeconds = clamped }
                        }
                    ),
                    in: ProfileSchema.macroRecordingTimeoutSecondsRange,
                    step: 5
                ) {
                    LabeledContent("Inactivity Timeout") {
                        Text("\(recording.timeoutSeconds) s")
                            .monospacedDigit()
                    }
                }
            } else {
                EditorNote(
                    text:
                        "REC acts as a normal programmable button in every profile. Switch back to Macro Recorder anytime to record macros from hardware.",
                    systemImage: "button.horizontal"
                )
            }
        } header: {
            Text("REC Button (Global)")
        } footer: {
            Text(
                "Applies across all profiles. On-the-fly recording requires Input Monitoring and Accessibility permissions."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func updateRecording(_ mutate: (inout MacroRecordingSettings) -> Void) {
        var updated = settings
        mutate(&updated.macroRecordingSettings)
        onUpdateSettings(updated)
    }
}

// MARK: - Buttons

private struct ButtonBindingSections: View {
    let profile: Binding<Profile>
    let button: MappableButton
    let layer: LayerKey
    var isRecRecorderActive: Bool = false

    @State private var labelResetToken = 0

    private var own: ButtonBinding? {
        ProfileEdits.ownBinding(of: button, in: layer, profile: profile.wrappedValue)
    }

    var body: some View {
        let own = own
        let action = own?.action ?? .none
        Section {
            if isRecRecorderActive {
                EditorNote(
                    text:
                        "REC is currently set to On-the-Fly Macro Recorder, so this regular button binding is inactive until you switch REC Button Mode to Regular Programmable Button.",
                    systemImage: "info.circle"
                )
            }
            origin(own: own)
            CommittingTextField(
                title: "Label",
                value: own?.label ?? "",
                prompt: "Shown on the controller picture",
                resetToken: labelResetToken
            ) { text in
                store { current in ButtonBinding(label: text, action: current?.action ?? .none) }
                return true
            }
            ActionEditorView(
                action: actionBinding,
                newMacroName: own?.label ?? button.physicalButton.displayName
            )
            if own != nil {
                HStack {
                    Spacer()
                    Button("Clear Binding", role: .destructive) {
                        labelResetToken &+= 1
                        store { _ in nil }
                    }
                    .help(
                        layer.shiftMask == .base
                            ? "Remove this button's binding."
                            : "Remove this layer's binding, so the button uses the Base layer again (if fallback is on)."
                    )
                }
            }
        } header: {
            Text("\(button.physicalButton.displayName) · \(EditorFormatting.describe(layer))")
        }

        if case let .macro(macro) = action {
            MacroEditorSections(macro: macroBinding(fallback: macro))
        }
    }

    private var actionBinding: Binding<Action> {
        Binding(
            get: {
                ProfileEdits.ownBinding(of: button, in: layer, profile: profile.wrappedValue)?.action ?? .none
            },
            set: { newAction in
                store { current in ButtonBinding(label: current?.label, action: newAction) }
            }
        )
    }

    /// Reads and writes the button's macro fresh; drops writes if the button is no longer bound to a macro
    /// (for example when `MacroEditorSections` disappears after switching action type or clearing the binding).
    private func macroBinding(fallback: MacroDefinition) -> Binding<MacroDefinition> {
        Binding(
            get: {
                if case let .macro(current) = ProfileEdits.ownBinding(
                    of: button, in: layer, profile: profile.wrappedValue)?.action
                {
                    return current
                }
                return fallback
            },
            set: { newMacro in
                store { current in
                    guard case .macro = current?.action else { return current }
                    return ButtonBinding(label: current?.label, action: .macro(newMacro))
                }
            }
        )
    }

    @ViewBuilder
    private func origin(own: ButtonBinding?) -> some View {
        let value = profile.wrappedValue
        if let inherited = ProfileEdits.inheritedAction(of: button, in: layer, profile: value) {
            EditorNote(
                text:
                    "Inherits from Base: \(EditorFormatting.text(for: inherited)). Bind an action here to override it, or choose Disabled to block it.",
                systemImage: "arrow.turn.down.right",
                tint: .accentColor
            )
        } else if ProfileEdits.inheritsBaseDisabled(of: button, in: layer, profile: value) {
            EditorNote(
                text: "Disabled on Base: this button does nothing here unless you bind an action to override it.",
                systemImage: "nosign"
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

        Section {
            Picker(
                "Applies to",
                selection: Binding(
                    get: { hasOverride },
                    set: { enabled in
                        let current = profile.wrappedValue
                        let updated = ProfileEdits.settingAxesOverride(enabled, in: layer, of: current)
                        if updated != current { profile.wrappedValue = updated }
                    }
                )
            ) {
                Text("Use profile default axes").tag(false)
                Text("Override axes for this layer").tag(true)
            }
            .pickerStyle(.radioGroup)
            if !hasOverride, ProfileEdits.inheritsBaseAxesOverride(in: layer, profile: value) {
                EditorNote(
                    text:
                        "This layer currently uses the Base layer's axis override, so changes to the profile default do not affect it. Override this layer to change it here.",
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
            PuckXYEditor(binding: xyBinding(expectedHasOverride: hasOverride))
                .id(hasOverride)
        case .rz:
            TwistEditor(binding: rzBinding(expectedHasOverride: hasOverride))
                .id(hasOverride)
        }
    }

    /// Fresh-reading X/Y binding scoped to `expectedHasOverride`; drops late writes if the override scope toggled.
    private func xyBinding(expectedHasOverride: Bool) -> Binding<PuckXYBinding> {
        Binding(
            get: { ProfileEdits.editedAxes(in: layer, profile: profile.wrappedValue).xy },
            set: { newBinding in
                save(expectedHasOverride: expectedHasOverride) { $0.xy = newBinding }
            }
        )
    }

    /// Fresh-reading Rz binding scoped to `expectedHasOverride`; drops late writes if the override scope toggled.
    private func rzBinding(expectedHasOverride: Bool) -> Binding<TwistBinding> {
        Binding(
            get: { ProfileEdits.editedAxes(in: layer, profile: profile.wrappedValue).rz },
            set: { newBinding in
                save(expectedHasOverride: expectedHasOverride) { $0.rz = newBinding }
            }
        )
    }

    private func save(expectedHasOverride: Bool, _ change: (inout AxisConfig) -> Void) {
        let current = profile.wrappedValue
        guard ProfileEdits.hasAxesOverride(in: layer, profile: current) == expectedHasOverride else { return }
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
    let binding: Binding<PuckXYBinding>

    private var current: PuckXYBinding { binding.wrappedValue }

    var body: some View {
        let value = current
        Section {
            Picker("Mode", selection: Binding(get: { PuckXYMode(value) }, set: { choose($0) })) {
                ForEach(PuckXYMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            switch value {
            case .disabled:
                EditorNote(text: "Puck movement on X and Y is ignored.")
            case .discreteDirections:
                EditorNote(text: "Each direction triggers its action past the engage threshold (Hardware & LEDs).")
            case let .continuousScroll(speed, invertX, invertY, curve):
                SpeedEditor(value: speed) { newSpeed in
                    guard case let .continuousScroll(_, x, y, c) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousScroll(speed: newSpeed, invertX: x, invertY: y, curve: c)
                }
                CurvePicker(curve: curve) { newCurve in
                    guard case let .continuousScroll(s, x, y, _) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousScroll(speed: s, invertX: x, invertY: y, curve: newCurve)
                }
                Toggle(
                    "Invert X",
                    isOn: Binding(
                        get: { invertX },
                        set: { newX in
                            guard case let .continuousScroll(s, _, y, c) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousScroll(speed: s, invertX: newX, invertY: y, curve: c)
                        }
                    ))
                Toggle(
                    "Invert Y",
                    isOn: Binding(
                        get: { invertY },
                        set: { newY in
                            guard case let .continuousScroll(s, x, _, c) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousScroll(speed: s, invertX: x, invertY: newY, curve: c)
                        }
                    ))
            case let .continuousMouse(speed, invertX, invertY, curve, hold):
                SpeedEditor(value: speed) { newSpeed in
                    guard case let .continuousMouse(_, x, y, c, h) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousMouse(
                        speed: newSpeed, invertX: x, invertY: y, curve: c, holdMouseButton: h)
                }
                CurvePicker(curve: curve) { newCurve in
                    guard case let .continuousMouse(s, x, y, _, h) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousMouse(
                        speed: s, invertX: x, invertY: y, curve: newCurve, holdMouseButton: h)
                }
                Toggle(
                    "Invert X",
                    isOn: Binding(
                        get: { invertX },
                        set: { newX in
                            guard case let .continuousMouse(s, _, y, c, h) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousMouse(
                                speed: s, invertX: newX, invertY: y, curve: c, holdMouseButton: h)
                        }
                    ))
                Toggle(
                    "Invert Y",
                    isOn: Binding(
                        get: { invertY },
                        set: { newY in
                            guard case let .continuousMouse(s, x, _, c, h) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousMouse(
                                speed: s, invertX: x, invertY: newY, curve: c, holdMouseButton: h)
                        }
                    ))
                Picker(
                    "Hold while moving",
                    selection: Binding(
                        get: { hold },
                        set: { newHold in
                            guard case let .continuousMouse(s, x, y, c, _) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousMouse(
                                speed: s, invertX: x, invertY: y, curve: c, holdMouseButton: newHold)
                        }
                    )
                ) {
                    Text("Nothing").tag(MouseButton?.none)
                    ForEach(MouseButton.allCases, id: \.self) { button in
                        Text("\(EditorFormatting.name(of: button)) Button (drag)").tag(MouseButton?.some(button))
                    }
                }
            }
        } header: {
            Text("X/Y Mode")
        }

        if case .discreteDirections = value {
            DirectionSection(
                title: "Left (X < 0)",
                action: directionBinding(
                    \.left, set: { _, r, f, b, new in .discreteDirections(left: new, right: r, forward: f, back: b) }))
            DirectionSection(
                title: "Right (X > 0)",
                action: directionBinding(
                    \.right, set: { l, _, f, b, new in .discreteDirections(left: l, right: new, forward: f, back: b) }))
            DirectionSection(
                title: "Forward (Y < 0)",
                action: directionBinding(
                    \.forward, set: { l, r, _, b, new in .discreteDirections(left: l, right: r, forward: new, back: b) }
                ))
            DirectionSection(
                title: "Back (Y > 0)",
                action: directionBinding(
                    \.back, set: { l, r, f, _, new in .discreteDirections(left: l, right: r, forward: f, back: new) }))
        }
    }

    private struct XYDirections {
        let left: Action?
        let right: Action?
        let forward: Action?
        let back: Action?
    }

    private func directionBinding(
        _ keyPath: KeyPath<XYDirections, Action?>,
        set rebuild: @escaping (Action?, Action?, Action?, Action?, Action?) -> PuckXYBinding
    ) -> Binding<Action> {
        Binding(
            get: {
                guard case let .discreteDirections(l, r, f, b) = binding.wrappedValue else { return .none }
                return XYDirections(left: l, right: r, forward: f, back: b)[keyPath: keyPath] ?? .none
            },
            set: { newAction in
                guard case let .discreteDirections(l, r, f, b) = binding.wrappedValue else { return }
                let stored: Action? = newAction == .none ? nil : newAction
                binding.wrappedValue = rebuild(l, r, f, b, stored)
            }
        )
    }

    /// Switches mode, keeping speed, curve, and invert flags between the two continuous modes.
    private func choose(_ mode: PuckXYMode) {
        let latest = binding.wrappedValue
        guard mode != PuckXYMode(latest) else { return }
        var speed = 1.0
        var invertX = false
        var invertY = false
        var curve = ResponseCurve.linear
        switch latest {
        case let .continuousScroll(s, x, y, c), let .continuousMouse(s, x, y, c, _):
            (speed, invertX, invertY, curve) = (s, x, y, c)
        default:
            break
        }
        switch mode {
        case .disabled: binding.wrappedValue = .disabled
        case .discreteDirections:
            binding.wrappedValue = .discreteDirections(left: nil, right: nil, forward: nil, back: nil)
        case .continuousScroll:
            binding.wrappedValue = .continuousScroll(speed: speed, invertX: invertX, invertY: invertY, curve: curve)
        case .continuousMouse:
            binding.wrappedValue = .continuousMouse(
                speed: speed, invertX: invertX, invertY: invertY, curve: curve, holdMouseButton: nil)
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
    let binding: Binding<TwistBinding>

    private var current: TwistBinding { binding.wrappedValue }

    var body: some View {
        let value = current
        Section {
            Picker("Mode", selection: Binding(get: { TwistMode(value) }, set: { choose($0) })) {
                ForEach(TwistMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            switch value {
            case .disabled:
                EditorNote(text: "Twisting the puck is ignored.")
            case .discreteDirections:
                EditorNote(text: "Each direction triggers its action past the engage threshold (Hardware & LEDs).")
            case let .continuousScroll(scrollAxis, speed, invert, curve):
                Picker(
                    "Scrolls",
                    selection: Binding(
                        get: { scrollAxis },
                        set: { newAxis in
                            guard case let .continuousScroll(_, s, i, c) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousScroll(axis: newAxis, speed: s, invert: i, curve: c)
                        }
                    )
                ) {
                    Text("Vertically").tag(ScrollAxis.vertical)
                    Text("Horizontally").tag(ScrollAxis.horizontal)
                }
                .pickerStyle(.segmented)
                SpeedEditor(value: speed) { newSpeed in
                    guard case let .continuousScroll(a, _, i, c) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousScroll(axis: a, speed: newSpeed, invert: i, curve: c)
                }
                CurvePicker(curve: curve) { newCurve in
                    guard case let .continuousScroll(a, s, i, _) = binding.wrappedValue else { return }
                    binding.wrappedValue = .continuousScroll(axis: a, speed: s, invert: i, curve: newCurve)
                }
                Toggle(
                    "Invert",
                    isOn: Binding(
                        get: { invert },
                        set: { newInvert in
                            guard case let .continuousScroll(a, s, _, c) = binding.wrappedValue else { return }
                            binding.wrappedValue = .continuousScroll(axis: a, speed: s, invert: newInvert, curve: c)
                        }
                    ))
            }
        } header: {
            Text("Twist Mode")
        }

        if case .discreteDirections = value {
            DirectionSection(title: "Counterclockwise (Rz < 0)", action: directionBinding(isClockwise: false))
            DirectionSection(title: "Clockwise (Rz > 0)", action: directionBinding(isClockwise: true))
        }
    }

    private func directionBinding(isClockwise: Bool) -> Binding<Action> {
        Binding(
            get: {
                guard case let .discreteDirections(ccw, cw) = binding.wrappedValue else { return .none }
                return (isClockwise ? cw : ccw) ?? .none
            },
            set: { newAction in
                guard case let .discreteDirections(ccw, cw) = binding.wrappedValue else { return }
                let stored: Action? = newAction == .none ? nil : newAction
                binding.wrappedValue =
                    isClockwise
                    ? .discreteDirections(counterClockwise: ccw, clockwise: stored)
                    : .discreteDirections(counterClockwise: stored, clockwise: cw)
            }
        )
    }

    private func choose(_ mode: TwistMode) {
        let latest = binding.wrappedValue
        guard mode != TwistMode(latest) else { return }
        switch mode {
        case .disabled: binding.wrappedValue = .disabled
        case .discreteDirections: binding.wrappedValue = .discreteDirections(counterClockwise: nil, clockwise: nil)
        case .continuousScroll:
            binding.wrappedValue = .continuousScroll(axis: .vertical, speed: 1, invert: false, curve: .linear)
        }
    }
}

/// One discrete direction with a compact action editor; `.none` is stored as `nil`.
private struct DirectionSection: View {
    let title: String
    let action: Binding<Action>

    var body: some View {
        Section(title) {
            ActionEditorView(
                action: action,
                allowsDisabled: false,
                editsMacroInSheet: true,
                newMacroName: title
            )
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
