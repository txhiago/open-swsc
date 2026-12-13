// The controller schematic: header (connection and layers), the device shell with every control, and a
// color legend. Stylized, not to scale: it keeps the device's groups (profile switch, zoom rocker, REC,
// floating puck, `Button 1...6` in two rows of three, thumb `Shift` buttons) in a layout that also fits
// the narrow `HSplitView` pane.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

/// What the schematic can ask the app to do. `DeviceVisualizerView` wires these to `AppModel`.
@MainActor
struct VisualizerActions {
    var selectControl: (EditableControl) -> Void
    /// Toggles one `Shift` bit of the edited layer.
    var toggleShift: (ShiftMask) -> Void
    /// Edits one switch position (stops following the hardware switch).
    var selectSwitchPosition: (ProfileSwitchPosition) -> Void
    /// Makes the edited switch position follow the hardware switch again.
    var followHardwareSwitch: () -> Void

    /// Does nothing (previews).
    static var inert: VisualizerActions {
        VisualizerActions(
            selectControl: { _ in }, toggleShift: { _ in }, selectSwitchPosition: { _ in }, followHardwareSwitch: {})
    }
}

struct ControllerSchematicView: View {
    let state: VisualizerState
    let actions: VisualizerActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VisualizerHeader(state: state)
                deviceShell
                VisualizerLegend(state: state)
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var deviceShell: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    switchView
                    Spacer(minLength: 8)
                    ZoomRockerView(state: state, select: actions.selectControl)
                    RecButtonView(state: state, select: actions.selectControl)
                }
                VStack(alignment: .leading, spacing: 12) {
                    switchView
                    HStack(alignment: .bottom, spacing: 12) {
                        ZoomRockerView(state: state, select: actions.selectControl)
                        RecButtonView(state: state, select: actions.selectControl)
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    reticle
                    gauge
                }
                VStack(spacing: 12) {
                    reticle
                    gauge
                }
            }
            .frame(maxWidth: .infinity)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ActionButtonBank(state: state, select: actions.selectControl)
                    ShiftClusterView(state: state, toggle: actions.toggleShift)
                }
                VStack(alignment: .leading, spacing: 12) {
                    ActionButtonBank(state: state, select: actions.selectControl)
                    ShiftClusterView(state: state, toggle: actions.toggleShift)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.background.secondary)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(VisualizerPalette.outline, lineWidth: 1)
        )
        .opacity(state.isConnected ? 1 : 0.92)
    }

    private var switchView: some View {
        ProfileSwitchView(
            state: state,
            selectPosition: actions.selectSwitchPosition,
            followHardware: actions.followHardwareSwitch
        )
    }

    private var reticle: some View {
        PuckReticleView(state: state) { actions.selectControl(.puckXY) }
    }

    private var gauge: some View {
        TwistGaugeView(state: state) { actions.selectControl(.puckRz) }
    }
}

// MARK: - Header

/// Connection and pause badges, the live layer, the edited layer, and a notice when they differ.
struct VisualizerHeader: View {
    let state: VisualizerState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                connectionBadge
                if state.snapshot.isPaused {
                    VisualizerBadge(text: "Paused", systemImage: "pause.fill", tint: .orange)
                }
                if state.snapshot.isSuspendedForSleep {
                    VisualizerBadge(text: "Asleep", systemImage: "moon.fill")
                }
                Spacer(minLength: 0)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                if state.isConnected {
                    GridRow {
                        Text("Live")
                            .foregroundStyle(.secondary)
                        Text(liveDescription)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                GridRow {
                    Text("Editing")
                        .foregroundStyle(.secondary)
                    Text(editingDescription)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(.callout)
            if state.editingDiffersFromLive {
                VisualizerBadge(
                    text: state.isEditingActiveProfile
                        ? "Editing a different layer than the live one"
                        : "Editing a different profile than the live one",
                    systemImage: "arrow.triangle.branch",
                    tint: .accentColor
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var connectionBadge: some View {
        switch state.snapshot.connectionState {
        case let .connected(info):
            VisualizerBadge(
                text: "\(info.product ?? "Strategic Commander") · \(state.snapshot.openMode.rawValue)",
                systemImage: "cable.connector",
                tint: .green
            )
        case .error:
            VisualizerBadge(
                text: "Controller error, see Hardware", systemImage: "exclamationmark.triangle.fill", tint: .orange)
        case .waitingForDevice, .stopped:
            VisualizerBadge(text: "Controller not connected", systemImage: "cable.connector.slash")
        }
    }

    private var liveDescription: String {
        let profile = state.snapshot.activeProfile?.name ?? "No profile"
        return "\(ActionSummary.describe(state.snapshot.activeLayer)) · \(profile)"
    }

    private var editingDescription: String {
        "\(ActionSummary.describe(state.editingLayer)) · \(state.profileName ?? "No profile")"
    }
}

// MARK: - Legend

/// The color key and where the LED states come from.
struct VisualizerLegend: View {
    let state: VisualizerState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                item("Live input") { Circle().fill(VisualizerPalette.live) }
                item("Selected / edited") { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
                item("Button LED") { Circle().fill(VisualizerPalette.amberLED) }
                item("REC LED") { Circle().fill(VisualizerPalette.recLED) }
            }
            Text(ledSourceDescription)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private var ledSourceDescription: String {
        let cadence = "Blink: \(state.blinkCadence.accessibilityDescription)."
        switch state.ledSource {
        case .live:
            return "LEDs show the controller's live state. \(cadence)"
        case .preview:
            return "No controller: LEDs preview the edited layer. \(cadence)"
        }
    }

    private func item(_ title: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 4) {
            swatch()
                .frame(width: 9, height: 9)
            Text(title)
                .lineLimit(1)
        }
    }
}
