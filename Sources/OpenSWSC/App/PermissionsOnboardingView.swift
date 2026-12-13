// Input Monitoring and Accessibility status, requests, and System Settings shortcuts.
// Requests run only from a button press, never automatically.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

struct PermissionsOnboardingView: View {
    let model: AppModel

    var body: some View {
        let snapshot = model.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(
                    "OpenSWSC runs in the Menu Bar and turns the Strategic Commander into keyboard and mouse "
                        + "input. macOS asks you to allow two permissions for that. OpenSWSC re-checks them every "
                        + "time you come back to the app."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                PermissionCard(
                    title: "Input Monitoring",
                    systemImage: "keyboard",
                    status: Self.status(snapshot.permissions.inputMonitoring),
                    explanation: "Lets OpenSWSC read the controller while another app is in front.",
                    guidance: PermissionsMonitor.inputMonitoringGuidance(for: snapshot.permissions.inputMonitoring),
                    request: { model.requestInputMonitoring() },
                    openSettings: { model.openInputMonitoringSettings() },
                    refresh: { model.refreshPermissions() }
                )

                PermissionCard(
                    title: "Accessibility",
                    systemImage: "accessibility",
                    status: Self.status(
                        snapshot.isAccessibilityBlocked ? .notTrusted : snapshot.permissions.accessibility
                    ),
                    explanation:
                        "Lets OpenSWSC send the keys, clicks, scrolling, and macros you map to the controller.",
                    guidance: snapshot.isAccessibilityBlocked
                        ? PermissionsMonitor.accessibilityGuidance(for: .notTrusted) : nil,
                    request: { model.requestAccessibility() },
                    openSettings: { model.openAccessibilitySettings() },
                    refresh: { model.refreshPermissions() }
                )

                GroupBox("Tips") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("• After allowing Input Monitoring, quit and reopen OpenSWSC so macOS applies it.")
                        Text(
                            "• Development builds signed ad hoc (the default of scripts/bundle-app.sh) get a new "
                                + "code signature on every rebuild, so macOS may ask again. Sign with a local "
                                + "certificate through SWSC_CODESIGN_IDENTITY to keep the permissions.")
                        if Bundle.main.bundlePath.hasSuffix(".app") == false {
                            Text(
                                "• OpenSWSC is running outside OpenSWSC.app (for example with swift run), so macOS "
                                    + "attributes the permissions to the app that launched it."
                            )
                            .foregroundStyle(.orange)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }
            .padding(20)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    static func status(_ access: InputMonitoringAccess) -> PermissionCard.Status {
        switch access {
        case .granted: return .granted
        case .denied: return .denied
        case .unknown: return .notDetermined
        }
    }

    static func status(_ status: AccessibilityStatus) -> PermissionCard.Status {
        switch status {
        case .trusted: return .granted
        case .notTrusted: return .denied
        case .unknown: return .notDetermined
        }
    }
}

/// One permission: status badge, why it is needed, guidance, and actions.
struct PermissionCard: View {
    enum Status {
        case granted
        case denied
        case notDetermined

        var label: String {
            switch self {
            case .granted: return "Allowed"
            case .denied: return "Not Allowed"
            case .notDetermined: return "Not Set Up"
            }
        }

        var color: Color {
            switch self {
            case .granted: return .green
            case .denied: return .red
            case .notDetermined: return .orange
            }
        }

        var systemImage: String {
            switch self {
            case .granted: return "checkmark.circle.fill"
            case .denied: return "xmark.circle.fill"
            case .notDetermined: return "questionmark.circle.fill"
            }
        }
    }

    let title: String
    let systemImage: String
    let status: Status
    let explanation: String
    let guidance: String?
    let request: () -> Void
    let openSettings: () -> Void
    let refresh: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(title, systemImage: systemImage)
                        .font(.headline)
                    Spacer()
                    Label(status.label, systemImage: status.systemImage)
                        .foregroundStyle(status.color)
                        .font(.callout.weight(.semibold))
                }
                Text(explanation)
                    .fixedSize(horizontal: false, vertical: true)
                if let guidance, status != .granted {
                    Text(guidance)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if status != .granted {
                        Button("Grant Access", action: request)
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Open System Settings", action: openSettings)
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                }
            }
            .padding(6)
        }
    }
}
