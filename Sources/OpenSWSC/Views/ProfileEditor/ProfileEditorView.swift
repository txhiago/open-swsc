// The profile, binding, and macro editor shown next to the controller visualizer.
//
// Layout (top to bottom): the profile bar (edited profile, active state, profile commands), any store
// error, then two tabs: "Bindings" (layer selector + binding inspector for the control selected in the
// visualizer) and "Profile" (name, default, fallback, and app associations). Selecting a control in the
// visualizer switches to "Bindings".
//
// Every edit is saved through `AppModel.saveProfile(_:)` as soon as it is committed. Edits address the
// profile by ID, so a text field that commits while disappearing (because another profile was chosen)
// still saves to the profile it was editing, and a deleted profile is never re-created.

import SwiftUI
import SWSCKit
import SWSCRuntime

struct ProfileEditorView: View {
    @Bindable var model: AppModel

    @State private var tab: EditorTab = .bindings
    @State private var isNewProfilePresented = false
    @State private var newProfileName = ""
    @State private var profilePendingDeletion: Profile?

    var body: some View {
        VStack(spacing: 0) {
            if model.profiles.isEmpty {
                storeErrorBanner
                EmptyProfilesView(model: model, requestNew: requestNewProfile)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ProfileBar(model: model, requestNew: requestNewProfile) { profilePendingDeletion = $0 }
                    Picker("Editor", selection: $tab) {
                        ForEach(EditorTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)

                storeErrorBanner

                if let profile = model.selectedProfile {
                    editor(for: profile)
                } else {
                    ContentUnavailableView(
                        "No Profile Selected",
                        systemImage: "rectangle.stack",
                        description: Text("Choose a profile above to edit its bindings.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.selectedControl) { _, _ in tab = .bindings }
        .alert("New Profile", isPresented: $isNewProfilePresented) {
            TextField("Name", text: $newProfileName)
            Button("Create", action: createProfile)
                .keyboardShortcut(.defaultAction)
                .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The new profile starts empty. Associate apps with it in the Profile tab.")
        }
        .confirmationDialog(
            "Delete \"\(profilePendingDeletion?.name ?? "")\"?",
            isPresented: Binding(
                get: { profilePendingDeletion != nil },
                set: { if !$0 { profilePendingDeletion = nil } }
            ),
            presenting: profilePendingDeletion
        ) { profile in
            Button("Delete Profile", role: .destructive) {
                model.deleteProfile(id: profile.id)
                profilePendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { profilePendingDeletion = nil }
        } message: { profile in
            Text(deletionMessage(for: profile))
        }
    }

    @ViewBuilder
    private func editor(for profile: Profile) -> some View {
        let binding = profileBinding(for: profile)
        Form {
            switch tab {
            case .bindings:
                LayerSelectorSections(model: model, profile: profile)
                BindingInspectorSections(
                    profile: binding,
                    layer: LayerSelectorSections.layer(of: model),
                    control: Binding(get: { model.selectedControl }, set: { model.selectControl($0) })
                )
            case .profile:
                ProfileSettingsSections(model: model, profile: binding)
                AppAssociationSections(profile: binding)
                    .id(profile.id)
            }
        }
        .formStyle(.grouped)
    }

    /// The store error, if any, with a dismiss button.
    @ViewBuilder
    private var storeErrorBanner: some View {
        if let error = model.lastStoreError {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(error)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    model.lastStoreError = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Dismiss")
                .accessibilityLabel("Dismiss error")
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
    }

    /// A binding to one profile by ID: reads the latest saved version and saves edits through the model.
    /// Writes to a profile that no longer exists are dropped, so a late commit cannot re-create it.
    private func profileBinding(for profile: Profile) -> Binding<Profile> {
        let id = profile.id
        return Binding(
            get: { model.profiles.first { $0.id == id } ?? profile },
            set: { updated in
                guard model.profiles.contains(where: { $0.id == id }) else { return }
                model.saveProfile(updated)
            }
        )
    }

    private func requestNewProfile() {
        newProfileName = ""
        isNewProfilePresented = true
    }

    private func createProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if model.createProfile(name: name) != nil {
            tab = .bindings
        }
    }

    private func deletionMessage(for profile: Profile) -> String {
        var notes = ["Its bindings and macros are removed. Export it first to keep a copy."]
        if model.settings.defaultProfileID == profile.id {
            notes.append("It is the default profile, so no profile will be the default.")
        }
        if model.profiles.count == 1 {
            notes.append("It is the last profile; you can create or import another afterwards.")
        }
        return notes.joined(separator: " ")
    }

    static func title(of profile: Profile, settings: AppSettings) -> String {
        settings.defaultProfileID == profile.id ? "\(profile.name) (default)" : profile.name
    }
}

/// The editor's two tabs.
enum EditorTab: String, CaseIterable, Identifiable {
    case bindings
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bindings: return "Bindings"
        case .profile: return "Profile"
        }
    }
}
