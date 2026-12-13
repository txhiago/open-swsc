// Profile management: choose the edited profile, create, rename, duplicate, delete, import, and export it,
// and set the profile-wide options (default fallback profile, Base-layer fallback).

import AppKit
import OpenSWSCCore
import SWSCKit
import SwiftUI
import UniformTypeIdentifiers

/// The profile commands shared by the toolbar menu and the empty state.
@MainActor
struct ProfileCommands {
    let model: AppModel

    /// Asks for a profile file and imports it; errors appear in `AppModel.lastStoreError`.
    func importProfile(conflictPolicy: ProfileImportConflictPolicy) {
        let panel = NSOpenPanel()
        panel.title = conflictPolicy == .replaceExisting ? "Import and Replace Profile" : "Import Profile"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importProfile(from: url, conflictPolicy: conflictPolicy)
    }

    /// Asks where to save and exports the profile as portable JSON.
    func exportProfile(_ profile: Profile) {
        let panel = NSSavePanel()
        panel.title = "Export Profile"
        panel.prompt = "Export"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = ProfileEdits.exportFileName(for: profile.name)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportProfile(id: profile.id, to: url)
    }
}

/// The top bar: the edited profile, its "Active now" state, and the profile commands menu.
struct ProfileBar: View {
    let model: AppModel
    let requestNew: () -> Void
    let requestNewFromTemplate: (BuiltInProfileTemplate) -> Void
    let requestDelete: (Profile) -> Void

    var body: some View {
        let commands = ProfileCommands(model: model)
        let selected = model.selectedProfile
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker(
                    "Profile",
                    selection: Binding(
                        get: { model.selectedProfileID },
                        set: { model.selectProfile($0) }
                    )
                ) {
                    if selected == nil {
                        Text("Choose a profile").tag(UUID?.none)
                    }
                    ForEach(model.profiles) { profile in
                        Text(ProfileEditorView.title(of: profile, settings: model.settings)).tag(UUID?.some(profile.id))
                    }
                }
                .labelsHidden()
                .frame(minWidth: 120, maxWidth: .infinity)
                .accessibilityLabel("Edited profile")

                Menu {
                    Button("New Profile…", action: requestNew)
                    Menu("New from Template") {
                        ForEach(BuiltInProfiles.allTemplates) { template in
                            Button(template.displayName) {
                                requestNewFromTemplate(template)
                            }
                            .help(template.summary)
                        }
                    }
                    Button("Duplicate") {
                        if let selected { model.duplicateProfile(id: selected.id) }
                    }
                    .disabled(selected == nil)
                    Divider()
                    Button("Import Profile…") { commands.importProfile(conflictPolicy: .assignNewID) }
                    Button("Import and Replace Existing…") { commands.importProfile(conflictPolicy: .replaceExisting) }
                        .help("If the file has the same ID as an existing profile, overwrite that profile.")
                    Button("Export Profile…") {
                        if let selected { commands.exportProfile(selected) }
                    }
                    .disabled(selected == nil)
                    Divider()
                    Button("Delete Profile…", role: .destructive) {
                        if let selected { requestDelete(selected) }
                    }
                    .disabled(selected == nil)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Profile actions")
                .accessibilityLabel("Profile actions")
            }
            ActiveProfileStatus(model: model)
        }
    }
}

/// Which profile is active now. A separate view, so live snapshot updates redraw only this line.
private struct ActiveProfileStatus: View {
    let model: AppModel

    var body: some View {
        let active = model.snapshot.activeProfile
        let isSelectedActive = active != nil && active?.id == model.selectedProfileID
        Label {
            Text(
                isSelectedActive
                    ? "Active now (\(AppModel.describe(model.snapshot.profileResolutionReason)))"
                    : "Active now: \(active?.name ?? "none")"
            )
            .lineLimit(1)
            .truncationMode(.tail)
        } icon: {
            Image(systemName: isSelectedActive ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(isSelectedActive ? Color.green : Color.secondary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The profile-wide settings: name, default fallback profile, and Base-layer fallback.
struct ProfileSettingsSections: View {
    let model: AppModel
    let profile: Binding<Profile>

    var body: some View {
        let value = profile.wrappedValue
        let profileID = value.id
        Section("Profile") {
            CommittingTextField(title: "Name", value: value.name, prompt: "Profile name") { text in
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return false }
                guard name != profile.wrappedValue.name else { return true }
                var updated = profile.wrappedValue
                updated.name = name
                profile.wrappedValue = updated
                return profile.wrappedValue.name == name
            }
            Toggle(
                isOn: Binding(
                    get: { model.settings.defaultProfileID == profileID },
                    set: { isDefault in
                        if isDefault {
                            model.setDefaultProfile(profileID)
                        } else if model.settings.defaultProfileID == profileID {
                            model.setDefaultProfile(nil)
                        }
                    }
                )
            ) {
                Text("Default profile")
                Text("Used when no profile is associated with the app in front.")
            }
            Toggle(
                isOn: Binding(
                    get: { value.fallbackToBaseLayer },
                    set: { enabled in
                        var updated = profile.wrappedValue
                        updated.fallbackToBaseLayer = enabled
                        if updated != profile.wrappedValue { profile.wrappedValue = updated }
                    }
                )
            ) {
                Text("Shift layers fall back to Base")
                Text("A button without a binding in a Shift layer uses its Base-layer binding.")
            }
        }
    }
}

/// Shown when there are no profiles (for example after deleting the last one).
struct EmptyProfilesView: View {
    let model: AppModel
    let requestNew: () -> Void
    let requestNewFromTemplate: (BuiltInProfileTemplate) -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No Profiles", systemImage: "rectangle.stack.badge.plus")
        } description: {
            Text("Create a profile, start from a built-in template, or import one exported from another Mac.")
        } actions: {
            Button("New Profile…", action: requestNew)
                .buttonStyle(.borderedProminent)
            Menu("New from Template") {
                ForEach(BuiltInProfiles.allTemplates) { template in
                    Button(template.displayName) {
                        requestNewFromTemplate(template)
                    }
                    .help(template.summary)
                }
            }
            Button("Import Profile…") {
                ProfileCommands(model: model).importProfile(conflictPolicy: .assignNewID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
