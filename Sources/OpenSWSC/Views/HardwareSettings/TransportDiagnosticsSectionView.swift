// HID transport open mode, auto-switch behavior, live device metadata, storage, and copyable diagnostics.

import AppKit
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

/// Configures HID open mode and self-app switching, and displays live device metadata and copyable diagnostics.
struct TransportDiagnosticsSectionView: View {
    let settings: AppSettings
    let snapshot: RuntimeSnapshot
    let storeLocation: URL
    let storeWarnings: [String]
    let loginItemStatus: LoginItemStatus
    let loginItemError: String?
    let diagnosticSummary: () -> String
    let onCommitSettings: (AppSettings) -> Void
    let onRetryConnect: () -> Void
    let onToggleLaunchAtLogin: (Bool) -> Void
    let onOpenLoginItemsSettings: () -> Void

    @State private var copiedToken = 0
    @State private var showCopiedConfirmation = false
    @State private var isPreviewExpanded = false

    var body: some View {
        Group {
            Section {
                Toggle(
                    "Launch OpenSWSC at Login",
                    isOn: Binding(
                        get: { loginItemStatus.isRegisteredOrPending },
                        set: { enabled in
                            onToggleLaunchAtLogin(enabled)
                        }
                    )
                )
                .disabled(!loginItemStatus.isAvailable)

                LabeledContent("Status", value: LoginItemManager.statusTitle(for: loginItemStatus))
                    .font(.callout)

                Text(LoginItemManager.statusDescription(for: loginItemStatus))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if loginItemStatus == .requiresApproval || loginItemStatus == .notFound {
                    Button("Open Login Items Settings…", action: onOpenLoginItemsSettings)
                }

                if let loginItemError {
                    Label(loginItemError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Startup")
            }

            Section {
                Picker(
                    "HID Open Mode",
                    selection: Binding(
                        get: { settings.hidOpenMode },
                        set: { mode in
                            guard mode != settings.hidOpenMode else { return }
                            var updated = settings
                            updated.hidOpenMode = mode
                            onCommitSettings(updated)
                        }
                    )
                ) {
                    ForEach(HIDOpenMode.allCases, id: \.self) { mode in
                        Text(HardwareSettingsFormatting.openModeTitle(mode)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(HardwareSettingsFormatting.openModeDescription(settings.hidOpenMode))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(
                    "Keep active profile while OpenSWSC is in front",
                    isOn: Binding(
                        get: { settings.ignoreSelfAppForAutoSwitch },
                        set: { enabled in
                            guard enabled != settings.ignoreSelfAppForAutoSwitch else { return }
                            var updated = settings
                            updated.ignoreSelfAppForAutoSwitch = enabled
                            onCommitSettings(updated)
                        }
                    ))
            } header: {
                Text("HID Transport & Switching")
            } footer: {
                Text("Changing HID Open Mode immediately reopens the controller if connected.")
            }

            Section("Controller Connection") {
                HStack(spacing: 10) {
                    Circle()
                        .fill(connectionStatusColor)
                        .frame(width: 9, height: 9)
                    Text(AppModel.describe(snapshot.connectionState))
                        .font(.body.weight(.medium))
                    Spacer()
                    Button("Retry Connection", action: onRetryConnect)
                }

                LabeledContent(
                    "Active Open Mode", value: "\(snapshot.openMode.rawValue) (\(snapshot.openMode.ioKitOptionName))")

                if let error = snapshot.lastTransportError {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(error.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.red)
                        Text(error.guidance)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }

                if let warning = snapshot.lastWarning {
                    LabeledContent("Last Warning") {
                        Text(HardwareSettingsFormatting.describeWarning(warning))
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }

            Section("Connected Device Metadata") {
                if let info = snapshot.connectedDevice {
                    ForEach(HardwareSettingsFormatting.deviceMetadataRows(info), id: \.label) { row in
                        LabeledContent(row.label) {
                            Text(row.value)
                                .font(.callout.monospacedDigit())
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    Text("No Microsoft SideWinder Strategic Commander (0x045e:0x0033) is currently open.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Storage") {
                LabeledContent("Profiles & Settings Folder") {
                    Text(storeLocation.path)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                if !storeWarnings.isEmpty {
                    ForEach(storeWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        copyDiagnostics()
                    } label: {
                        Label("Copy Diagnostic Summary", systemImage: "doc.on.doc")
                    }

                    if showCopiedConfirmation {
                        Label("Copied to clipboard", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    Spacer()
                }

                DisclosureGroup("Preview Diagnostic Summary", isExpanded: $isPreviewExpanded) {
                    Text(diagnosticSummary())
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text(
                    "Diagnostic snapshots include connection, permissions, LED state, and version info — never your profile bindings or macros."
                )
            }
        }
        .task(id: copiedToken) {
            guard copiedToken > 0 else { return }
            showCopiedConfirmation = true
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled {
                showCopiedConfirmation = false
            }
        }
    }

    private var connectionStatusColor: Color {
        switch snapshot.connectionState {
        case .connected: .green
        case .waitingForDevice: .orange
        case .error: .red
        case .stopped: .secondary
        }
    }

    private func copyDiagnostics() {
        let report = diagnosticSummary()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        copiedToken &+= 1
    }
}
