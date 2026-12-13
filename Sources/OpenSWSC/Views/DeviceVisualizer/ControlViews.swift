// The buttons and switches of the schematic: `Button 1...6` with amber LEDs, `REC` with its red LED, the
// `Zoom +/-` rocker, the thumb `Shift 1/2/3` cluster, and the 3-position profile switch.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

// MARK: - Mappable buttons

/// One mappable button: its printed name, the binding in the edited layer, live press, and its LED (if any).
struct MappableButtonKey: View {
    let button: MappableButton
    let title: String
    let state: VisualizerState
    let select: () -> Void
    var minHeight: CGFloat = 64

    private var isSelected: Bool { state.isSelected(.button(button)) }
    private var isPressed: Bool { state.isPressed(button.physicalButton) }
    private var binding: BindingSummary { state.binding(of: button) }
    private var ledMode: LEDMode? { state.ledMode(of: button) }
    private var ledColor: Color { button == .rec ? VisualizerPalette.recLED : VisualizerPalette.amberLED }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(title)
                        .font(.headline.monospacedDigit())
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let ledMode {
                        LEDLamp(mode: ledMode, color: ledColor, cadence: state.blinkCadence)
                    }
                }
                BindingText(summary: binding)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .controlFace(isPressed: isPressed, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .help("\(button.physicalButton.displayName): \(binding.accessibilityDescription)")
        .controlAccessibility(
            label: button.physicalButton.displayName, value: accessibilityValue, isSelected: isSelected)
    }

    private var accessibilityValue: String {
        var parts = [binding.accessibilityDescription]
        if let ledMode {
            let color = button == .rec ? "red" : "amber"
            parts.append("\(color) LED \(ActionSummary.describe(ledMode))")
        }
        if isPressed { parts.append("pressed") }
        return parts.joined(separator: ", ")
    }
}

/// The binding text, styled by where the binding comes from.
private struct BindingText: View {
    let summary: BindingSummary

    var body: some View {
        switch summary.source {
        case .own:
            Text(summary.text)
                .font(.caption)
                .lineLimit(2)
        case .baseFallback:
            Text("\(Image(systemName: "arrow.turn.down.right")) \(summary.text)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        case .disabled:
            Label(summary.text, systemImage: "nosign")
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        case .unbound:
            Text(summary.text)
                .font(.caption.italic())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

/// `Button 1...6` in two rows of three (`1 2 3` above `4 5 6`), as on the device.
struct ActionButtonBank: View {
    let state: VisualizerState
    let select: (EditableControl) -> Void

    private static let rows: [[MappableButton]] = [
        [.button1, .button2, .button3],
        [.button4, .button5, .button6],
    ]

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Self.rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { button in
                        MappableButtonKey(
                            button: button,
                            title: "\(button.hidButtonNumber)",
                            state: state,
                            select: { select(.button(button)) },
                            minHeight: 70
                        )
                        .frame(minWidth: 82)
                    }
                }
            }
        }
    }
}

/// The two-way `Zoom +/-` rocker.
struct ZoomRockerView: View {
    let state: VisualizerState
    let select: (EditableControl) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Zoom")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                MappableButtonKey(
                    button: .zoomOut, title: "−", state: state, select: { select(.button(.zoomOut)) }, minHeight: 52)
                MappableButtonKey(
                    button: .zoomIn, title: "+", state: state, select: { select(.button(.zoomIn)) }, minHeight: 52)
            }
        }
        .frame(minWidth: 170, maxWidth: 240)
    }
}

/// The `REC` button with its red LED.
struct RecButtonView: View {
    let state: VisualizerState
    let select: (EditableControl) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Record")
                .font(.caption)
                .foregroundStyle(.secondary)
            MappableButtonKey(
                button: .rec, title: "REC", state: state, select: { select(.button(.rec)) }, minHeight: 52)
        }
        .frame(minWidth: 92, maxWidth: 130)
    }
}

// MARK: - Thumb Shift cluster

/// The thumb `Shift 1/2/3` buttons. Teal fill = physically pressed, teal dot = the debounced live layer
/// bit, accent border = the bit in the edited layer. Clicking toggles the bit in the edited layer.
struct ShiftClusterView: View {
    let state: VisualizerState
    let toggle: (ShiftMask) -> Void

    private static let shifts: [(PhysicalButton, ShiftMask)] = [
        (.shift1, .shift1), (.shift2, .shift2), (.shift3, .shift3),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Thumb")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(Self.shifts, id: \.0) { entry in
                let (physical, bit) = entry
                let isPressed = state.isPressed(physical)
                let isLive = state.isConnected && state.snapshot.shiftMask.contains(bit)
                let isEdited = state.editingLayer.shiftMask.contains(bit)
                Button {
                    toggle(bit)
                } label: {
                    HStack(spacing: 6) {
                        Text(physical.displayName)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Circle()
                            .fill(VisualizerPalette.live)
                            .frame(width: 7, height: 7)
                            .opacity(isLive ? 1 : 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .controlFace(isPressed: isPressed, isSelected: isEdited, cornerRadius: 15)
                }
                .buttonStyle(.plain)
                .help("Toggles \(physical.displayName) in the edited layer.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(physical.displayName)
                .accessibilityValue(shiftAccessibilityValue(isPressed: isPressed, isLive: isLive, isEdited: isEdited))
                .accessibilityHint("Toggles this Shift in the edited layer.")
                .accessibilityAddTraits(isEdited ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(minWidth: 110, maxWidth: 150)
    }

    private func shiftAccessibilityValue(isPressed: Bool, isLive: Bool, isEdited: Bool) -> String {
        var parts = [isEdited ? "in the edited layer" : "not in the edited layer"]
        if isLive { parts.append("active on the controller") }
        if isPressed { parts.append("pressed") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Profile switch

/// The 3-position profile switch. Teal = physical position (while connected), accent border = edited
/// position. Clicking a position edits it and stops following the hardware switch.
struct ProfileSwitchView: View {
    let state: VisualizerState
    let selectPosition: (ProfileSwitchPosition) -> Void
    let followHardware: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Profile switch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if state.followsHardwareSwitch {
                    VisualizerBadge(text: "Following hardware", systemImage: "link", tint: VisualizerPalette.live)
                } else {
                    Button("Follow Hardware", action: followHardware)
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            HStack(spacing: 4) {
                ForEach(ProfileSwitchPosition.allCases, id: \.self) { position in
                    let isPhysical = state.isConnected && state.snapshot.profileSwitchPosition == position
                    let isEdited = state.editingLayer.position == position
                    Button {
                        selectPosition(position)
                    } label: {
                        Text("\(position.rawValue)")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .frame(width: 38, height: 28)
                            .controlFace(isPressed: isPhysical, isSelected: isEdited, cornerRadius: 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Profile switch position \(position.rawValue)")
                    .accessibilityValue(switchAccessibilityValue(isPhysical: isPhysical, isEdited: isEdited))
                    .accessibilityHint("Edits this switch position.")
                    .accessibilityAddTraits(isEdited ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VisualizerPalette.controlFill))
        }
    }

    private func switchAccessibilityValue(isPhysical: Bool, isEdited: Bool) -> String {
        var parts = [isEdited ? "edited" : "not edited"]
        if isPhysical { parts.append("current physical position") }
        return parts.joined(separator: ", ")
    }
}
