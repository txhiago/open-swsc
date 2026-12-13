// The Configuration Window: a permissions banner, a section sidebar, and the section roots.
// Wave 6 work lives in `Views/<Area>/`; this file already wires every root view.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

struct MainWindowView: View {
    /// The `Window` scene ID.
    static let windowID = "main"

    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(MainSection.allCases, selection: $model.selectedSection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .badge(section == .permissions && MenuBarView.needsPermissions(model.snapshot) ? Text("!") : nil)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            VStack(spacing: 0) {
                if MenuBarView.needsPermissions(model.snapshot) && model.selectedSection != .permissions {
                    PermissionsBanner(missing: MenuBarView.missingPermissions(model.snapshot)) {
                        model.selectedSection = .permissions
                    }
                }
                if let error = model.lastStoreError {
                    StoreErrorBanner(message: error) { model.lastStoreError = nil }
                }
                if model.snapshot.macroRecording.isActive || model.snapshot.macroRecording.lastNotice != nil {
                    MacroRecordingBanner(
                        recording: model.snapshot.macroRecording,
                        cancelOnEscape: model.settings.macroRecordingSettings.cancelOnEscape,
                        onCancel: { model.cancelMacroRecording() },
                        onDismiss: { model.dismissMacroRecordingNotice() },
                        onInspect: { target in
                            model.inspectRecordedMacro(target: target)
                            model.dismissMacroRecordingNotice()
                        },
                        onReviewPermissions: {
                            model.selectedSection = .permissions
                            model.dismissMacroRecordingNotice()
                        }
                    )
                }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(model.selectedSection.title)
            .toolbar {
                ToolbarItem {
                    Toggle(isOn: Binding(get: { model.snapshot.isPaused }, set: { model.setPaused($0) })) {
                        Label(
                            model.snapshot.isPaused ? "Resume Mapping" : "Pause Mapping",
                            systemImage: model.snapshot.isPaused ? "play.fill" : "pause.fill"
                        )
                    }
                    .help(model.snapshot.isPaused ? "Resume Mapping" : "Pause Mapping")
                }
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .onAppear { ActivationPolicy.enterRegular() }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.selectedSection {
        case .controls:
            HSplitView {
                DeviceVisualizerView(model: model)
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                ProfileEditorView(model: model)
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            }
        case .hardware:
            HardwareSettingsView(model: model)
        case .permissions:
            PermissionsOnboardingView(model: model)
        }
    }
}

/// A slim, non-blocking notice naming the missing permission(s).
private struct PermissionsBanner: View {
    let missing: [MissingPermission]
    let review: () -> Void

    private var message: String {
        let needsInput = missing.contains(.inputMonitoring)
        let needsAccessibility = missing.contains(.accessibility)
        switch (needsInput, needsAccessibility) {
        case (true, true):
            return "OpenSWSC needs Input Monitoring and Accessibility to read the controller and send keys."
        case (true, false):
            return "OpenSWSC needs Input Monitoring to read the controller while another app is in front."
        default:
            return "OpenSWSC needs Accessibility to send the keys, clicks, and macros you map."
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .lineLimit(2)
            Spacer()
            Button("Review Permissions", action: review)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }
}

/// The last failed profile or settings save, with a dismiss button.
private struct StoreErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text(message)
                .textSelection(.enabled)
                .lineLimit(4)
            Spacer()
            Button("Dismiss", action: dismiss)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.red.opacity(0.1))
    }
}

/// Live on-the-fly `REC` recording status, save confirmation, or cancellation/permission notice.
private struct MacroRecordingBanner: View {
    let recording: MacroRecordingSnapshot
    let cancelOnEscape: Bool
    let onCancel: () -> Void
    let onDismiss: () -> Void
    let onInspect: (MacroRecordingTarget) -> Void
    let onReviewPermissions: () -> Void

    var body: some View {
        switch recording.phase {
        case .awaitingTarget:
            banner(
                icon: "record.circle",
                tint: .red,
                text:
                    "Macro Recording: Press Button 1–6 on the controller (hold Shift for a shifted layer), or press REC again to cancel."
            ) {
                Button("Cancel", action: onCancel)
            }

        case let .recording(target, stepCount):
            let escapeHint = cancelOnEscape ? " or Esc to cancel" : ""
            banner(
                icon: "record.circle.fill",
                tint: .red,
                text:
                    "Recording \(target.button.physicalButton.displayName) (\(EditorFormatting.describe(target.layer))) · \(stepCount) step\(stepCount == 1 ? "" : "s"). Type keys, then press REC to save\(escapeHint)."
            ) {
                Button("Cancel", action: onCancel)
            }

        case .idle:
            if let notice = recording.lastNotice {
                noticeBanner(notice)
            }
        }
    }

    @ViewBuilder
    private func noticeBanner(_ notice: MacroRecordingNotice) -> some View {
        switch notice {
        case let .saved(target, macroName, stepCount):
            banner(
                icon: "checkmark.circle.fill",
                tint: .green,
                text:
                    "Saved \"\(macroName)\" (\(stepCount) step\(stepCount == 1 ? "" : "s")) to \(target.button.physicalButton.displayName) (\(EditorFormatting.describe(target.layer)))."
            ) {
                Button("Inspect") { onInspect(target) }
                Button("Dismiss", action: onDismiss)
            }

        case let .cancelled(reason):
            switch reason {
            case .permissionsMissing, .recorderStartFailed:
                banner(
                    icon: "exclamationmark.triangle.fill",
                    tint: .orange,
                    text: MacroRecordingCoordinator.describeCancelReason(reason)
                ) {
                    Button("Review Permissions", action: onReviewPermissions)
                    Button("Dismiss", action: onDismiss)
                }
            case .saveFailed:
                banner(
                    icon: "xmark.octagon.fill",
                    tint: .red,
                    text: MacroRecordingCoordinator.describeCancelReason(reason)
                ) {
                    Button("Dismiss", action: onDismiss)
                }
            default:
                banner(
                    icon: "info.circle.fill",
                    tint: .secondary,
                    text: MacroRecordingCoordinator.describeCancelReason(reason)
                ) {
                    Button("Dismiss", action: onDismiss)
                }
            }
        }
    }

    private func banner<Actions: View>(
        icon: String,
        tint: Color,
        text: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .lineLimit(3)
            Spacer()
            actions()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(tint.opacity(0.11))
    }
}
