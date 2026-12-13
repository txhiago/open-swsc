// The Menu Bar menu: live status, pause, the quick profile picker, permissions, and quit.

import AppKit
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

struct MenuBarView: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let snapshot = model.snapshot

        Section {
            if case let .error(error) = snapshot.connectionState {
                // Menu items do not wrap, so the full message and guidance live in the Hardware section.
                Text(Self.shortTitle(of: error))
                Button("Details in Configuration…") { open(.hardware) }
                Button("Retry Connection") { model.retryDeviceConnect() }
            } else {
                Text(AppModel.describe(snapshot.connectionState))
            }
            Text(
                "Profile: \(snapshot.activeProfile?.name ?? "None") (\(AppModel.describe(snapshot.profileResolutionReason)))"
            )
            Text("Switch: \(snapshot.profileSwitchPosition.rawValue) · Layer: \(AppModel.describe(snapshot.shiftMask))")
            if !snapshot.activeMacroButtons.isEmpty {
                Text("Macros running: \(Self.names(of: snapshot.activeMacroButtons))")
            }
            switch snapshot.macroRecording.phase {
            case .idle:
                EmptyView()
            case .awaitingTarget:
                Text("REC: Press Button 1–6 to choose target")
                Button("Cancel Recording") { model.cancelMacroRecording() }
            case let .recording(target, stepCount):
                Text("REC: Recording \(target.button.physicalButton.displayName) (\(stepCount) steps)")
                Button("Cancel Recording") { model.cancelMacroRecording() }
            }
        }

        Divider()

        Toggle(
            "Pause Mapping",
            isOn: Binding(
                get: { model.snapshot.isPaused },
                set: { model.setPaused($0) }
            )
        )
        .keyboardShortcut("p")

        Picker(
            "Profile",
            selection: Binding<UUID?>(
                get: { model.snapshot.manualPinnedProfileID },
                set: { model.setManualProfilePin($0) }
            )
        ) {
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
        !missingPermissions(snapshot).isEmpty
    }

    /// The permissions known to be missing; empty until the first permission check.
    static func missingPermissions(_ snapshot: RuntimeSnapshot) -> [MissingPermission] {
        let checked = snapshot.permissions != .unknown
        var missing: [MissingPermission] = []
        if checked && snapshot.permissions.inputMonitoring != .granted {
            missing.append(.inputMonitoring)
        }
        if (checked && snapshot.permissions.accessibility != .trusted) || snapshot.isAccessibilityBlocked {
            missing.append(.accessibility)
        }
        return missing
    }

    /// A short, menu-width summary of a connection error.
    static func shortTitle(of error: DeviceSessionError) -> String {
        switch error {
        case .monitoringFailed: return "Can't watch for the controller"
        case .openFailed: return "Can't open the controller"
        case .inputReportsFailed: return "Can't read the controller"
        }
    }

    static func names(of buttons: Set<MappableButton>) -> String {
        MappableButton.allCases
            .filter(buttons.contains)
            .map(\.physicalButton.displayName)
            .joined(separator: ", ")
    }
}

/// A macOS permission OpenSWSC needs.
enum MissingPermission: Hashable {
    case inputMonitoring
    case accessibility
}
