// Placeholder root of the profile, binding, and macro editor (Issue #14 replaces its contents).
// Shows the selected profile, the edited layer, and the binding of the control selected in the visualizer.

import SwiftUI
import SWSCKit
import SWSCRuntime

struct ProfileEditorView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                EditorPlaceholderHeader(
                    title: "Profile",
                    note: "Editing bindings, macros, and profiles arrives with Issue #14."
                )
            }

            Section("Profile") {
                Picker("Editing", selection: Binding(
                    get: { model.selectedProfileID },
                    set: { model.selectProfile($0) }
                )) {
                    ForEach(model.profiles) { profile in
                        Text(Self.title(of: profile, settings: model.settings)).tag(UUID?.some(profile.id))
                    }
                }
                LabeledContent("Active now", value: model.snapshot.activeProfile?.name ?? "None")
                if let profile = model.selectedProfile, !profile.associatedBundleIDs.isEmpty {
                    LabeledContent("Apps", value: profile.associatedBundleIDs.joined(separator: ", "))
                }
            }

            Section("Layer") {
                Toggle("Follow the profile switch", isOn: $model.followHardwareSwitch)
                Picker("Switch position", selection: $model.editingSwitchPosition) {
                    ForEach(ProfileSwitchPosition.allCases, id: \.self) { position in
                        Text("\(position.rawValue)").tag(position)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.followHardwareSwitch)
                Picker("Shift layer", selection: $model.editingShiftMask) {
                    ForEach(ShiftMask.classicLayers, id: \.self) { mask in
                        Text(AppModel.describe(mask)).tag(mask)
                    }
                }
                .pickerStyle(.segmented)
                LabeledContent("Layer", value: model.editingLayer.rawValue)
            }

            Section("Selected control") {
                LabeledContent("Control", value: model.selectedControl.displayName)
                LabeledContent("Binding", value: bindingDescription)
            }
        }
        .formStyle(.grouped)
    }

    private var bindingDescription: String {
        guard let profile = model.selectedProfile else { return "No profile selected" }
        let layer = model.editingLayer
        switch model.selectedControl {
        case let .button(button):
            guard let action = profile.layers[layer]?.buttons[button]?.action else {
                return "Not bound in this layer"
            }
            return action.typeName
        case .puckXY:
            return profile.effectiveAxes(for: layer).xy.typeName
        case .puckRz:
            return profile.effectiveAxes(for: layer).rz.typeName
        }
    }

    static func title(of profile: Profile, settings: AppSettings) -> String {
        settings.defaultProfileID == profile.id ? "\(profile.name) (default)" : profile.name
    }
}

/// This placeholder's title and "coming with Issue #14" note. Private, so Wave 6 views stay independent.
private struct EditorPlaceholderHeader: View {
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
