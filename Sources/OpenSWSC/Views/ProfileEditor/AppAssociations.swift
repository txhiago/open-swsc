// The apps a profile is associated with (`Profile.associatedBundleIDs`): pick an `.app` bundle, pick a
// running app, or type a bundle ID.
//
// `NSWorkspace` is used only for one-shot lookups (running apps, an app's URL, icon, and name). OpenSWSC
// never observes `NSWorkspace` notifications here; frontmost-app monitoring belongs to `SWSCRuntime`.

import AppKit
import OpenSWSCCore
import SWSCKit
import SwiftUI
import UniformTypeIdentifiers

/// A resolved app for display: its name and icon when installed, else just the bundle ID.
struct AppIdentity: Identifiable {
    let bundleID: String
    let name: String?
    let icon: NSImage?

    var id: String { bundleID }
}

/// One-shot app lookups.
@MainActor
enum AppLookup {
    /// The installed app for `bundleID`, or an identity without name and icon when it is not installed.
    static func identity(for bundleID: String) -> AppIdentity {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return AppIdentity(bundleID: bundleID, name: nil, icon: nil)
        }
        return AppIdentity(
            bundleID: bundleID, name: displayName(of: url), icon: NSWorkspace.shared.icon(forFile: url.path))
    }

    /// The running regular (Dock) apps except OpenSWSC, deduplicated by normalized bundle ID and sorted by
    /// name.
    static func runningApps() -> [AppIdentity] {
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var seen = Set<String>()
        var result: [AppIdentity] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier.flatMap(ProfileEdits.normalizedBundleID),
                bundleID != ownBundleID,
                seen.insert(bundleID).inserted
            else { continue }
            result.append(AppIdentity(bundleID: bundleID, name: app.localizedName, icon: app.icon))
        }
        return result.sorted { lhs, rhs in
            (lhs.name ?? lhs.bundleID).localizedCaseInsensitiveCompare(rhs.name ?? rhs.bundleID) == .orderedAscending
        }
    }

    /// Asks for an `.app` bundle and returns its bundle ID, or throws a readable message when the chosen
    /// bundle has none. Returns `nil` when the panel is cancelled.
    static func chooseApplicationBundleID() throws(AppLookupError) -> String? {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Associate"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let bundleID = Bundle(url: url)?.bundleIdentifier.flatMap(ProfileEdits.normalizedBundleID) else {
            throw AppLookupError(
                message: "\(url.lastPathComponent) has no bundle identifier, so it cannot be associated.")
        }
        return bundleID
    }

    private static func displayName(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

struct AppLookupError: Error {
    let message: String
}

/// The "Apps" section of the profile settings.
struct AppAssociationSections: View {
    let profile: Binding<Profile>

    @State private var manualBundleID = ""
    @State private var errorMessage: String?
    @State private var isRunningAppsPresented = false

    var body: some View {
        let bundleIDs = profile.wrappedValue.associatedBundleIDs
        Section {
            if bundleIDs.isEmpty {
                EditorNote(text: "No apps yet. Without apps, this profile is used only as the default or when pinned.")
            }
            ForEach(bundleIDs, id: \.self) { bundleID in
                AppAssociationRow(bundleID: bundleID) {
                    save(ProfileEdits.removingBundleID(bundleID, from: profile.wrappedValue))
                }
            }

            HStack {
                Button("Choose App…", action: chooseApp)
                Button("Running App…") { isRunningAppsPresented = true }
                    .popover(isPresented: $isRunningAppsPresented, arrowEdge: .bottom) {
                        RunningAppPicker(excluded: Set(bundleIDs)) { bundleID in
                            add(bundleID)
                        }
                    }
                Spacer(minLength: 0)
            }

            HStack {
                TextField("Bundle ID", text: $manualBundleID, prompt: Text("com.example.game"))
                    .labelsHidden()
                    .onSubmit(addManual)
                Button("Add", action: addManual)
                    .disabled(manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Add a bundle ID")

            if let errorMessage {
                EditorNote(text: errorMessage, systemImage: "exclamationmark.triangle.fill", tint: .orange)
            }
        } header: {
            Text("Apps (\(bundleIDs.count))")
        } footer: {
            Text("When one of these apps is in front, this profile becomes active automatically.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func chooseApp() {
        do {
            if let bundleID = try AppLookup.chooseApplicationBundleID() {
                add(bundleID)
            }
        } catch {
            errorMessage = error.message
        }
    }

    private func addManual() {
        guard let bundleID = ProfileEdits.normalizedBundleID(manualBundleID) else {
            errorMessage = "Enter a bundle ID without spaces, for example com.blizzard.starcraft."
            return
        }
        add(bundleID)
        manualBundleID = ""
    }

    private func add(_ bundleID: String) {
        guard !profile.wrappedValue.associatedBundleIDs.contains(bundleID) else {
            errorMessage = "\(bundleID) is already associated with this profile."
            return
        }
        errorMessage = nil
        save(ProfileEdits.addingBundleIDs([bundleID], to: profile.wrappedValue))
    }

    private func save(_ updated: Profile) {
        if updated != profile.wrappedValue { profile.wrappedValue = updated }
    }
}

/// One associated app: icon and name when installed, else the raw bundle ID.
private struct AppAssociationRow: View {
    let bundleID: String
    let remove: () -> Void

    @State private var identity: AppIdentity?

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = identity?.icon {
                    Image(nsImage: icon)
                        .resizable()
                } else {
                    Image(systemName: "app.dashed")
                        .resizable()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(identity?.name ?? bundleID)
                    .lineLimit(1)
                if identity?.name != nil {
                    Text(bundleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if identity != nil {
                    Text("Not installed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .truncationMode(.middle)

            Spacer(minLength: 4)
            Button(role: .destructive, action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this app")
            .accessibilityLabel("Remove \(identity?.name ?? bundleID)")
        }
        .task(id: bundleID) {
            identity = AppLookup.identity(for: bundleID)
        }
    }
}

/// A popover listing the running regular apps, read once when it opens (with a manual refresh).
private struct RunningAppPicker: View {
    let excluded: Set<String>
    let pick: (String) -> Void

    @State private var apps: [AppIdentity] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Running Apps")
                    .font(.headline)
                Spacer()
                Button {
                    apps = AppLookup.runningApps()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh")
                .accessibilityLabel("Refresh running apps")
            }
            let choices = apps.filter { !excluded.contains($0.bundleID) }
            if choices.isEmpty {
                Text("No other running apps to add.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                List(choices) { app in
                    Button {
                        pick(app.bundleID)
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            if let icon = app.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(app.name ?? app.bundleID)
                                    .lineLimit(1)
                                Text(app.bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset)
                .frame(minHeight: 160, maxHeight: 320)
            }
        }
        .padding(12)
        .frame(width: 300)
        .onAppear { apps = AppLookup.runningApps() }
    }
}
