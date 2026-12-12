// The Configuration Window: a permissions banner, a section sidebar, and the section roots.
// Wave 6 work lives in `Views/<Area>/`; this file already wires every root view.

import SwiftUI
import SWSCKit
import SWSCRuntime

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
