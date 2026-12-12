// The Menu Bar menu: live status, pause, the quick profile picker, permissions, and quit.

import AppKit
import SwiftUI
import SWSCKit
import SWSCRuntime

struct MenuBarView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let snapshot = model.snapshot

        Section {
            Text(AppModel.describe(snapshot.connectionState))
            if case let .error(error) = snapshot.connectionState {
                Text(error.guidance)
                Button("Retry Connection") { model.retryDeviceConnect() }
            }
            Text("Profile: \(snapshot.activeProfile?.name ?? "None") (\(AppModel.describe(snapshot.profileResolutionReason)))")
            Text("Switch: \(snapshot.profileSwitchPosition.rawValue) · Layer: \(AppModel.describe(snapshot.shiftMask))")
            if !snapshot.activeMacroButtons.isEmpty {
                Text("Macros running: \(Self.names(of: snapshot.activeMacroButtons))")
            }
        }

        Divider()

        Toggle("Pause Mapping", isOn: Binding(
            get: { model.snapshot.isPaused },
            set: { model.setPaused($0) }
        ))
        .keyboardShortcut("p")

        Picker("Profile", selection: Binding<UUID?>(
            get: { model.snapshot.manualPinnedProfileID },
            set: { model.setManualProfilePin($0) }
        )) {
            Text("Automatic (Follow Active App)").tag(UUID?.none)
            Divider()
            ForEach(model.profiles) { profile in
                Text(profile.name).tag(UUID?.some(profile.id))
            }
        }

        if Self.needsPermissions(snapshot) {
            Divider()
            Button("Permissions Needed…") { open(.permissions) }
        }

        Divider()

        Button("Open Configuration…") { open(nil) }
            .keyboardShortcut(",")
        Button("Copy Diagnostics") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.diagnosticSummary(), forType: .string)
        }

        Divider()

        Button("Quit OpenSWSC") {
            model.shutdown()
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    /// Opens the Configuration Window, optionally on a section.
    private func open(_ section: MainSection?) {
        if let section { model.selectedSection = section }
        ActivationPolicy.enterRegular()
        openWindow(id: MainWindowView.windowID)
    }

    static func needsPermissions(_ snapshot: RuntimeSnapshot) -> Bool {
        (snapshot.permissions != .unknown && !snapshot.permissions.allGranted) || snapshot.isAccessibilityBlocked
    }

    static func names(of buttons: Set<MappableButton>) -> String {
        MappableButton.allCases
            .filter(buttons.contains)
            .map(\.physicalButton.displayName)
            .joined(separator: ", ")
    }
}
