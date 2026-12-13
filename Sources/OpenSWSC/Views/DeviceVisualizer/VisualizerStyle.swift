// Shared look of the controller visualizer: colors, the control "key face", badges, and the LED lamp.
// Color language: teal = live hardware input, accent = what you are editing, amber = button LEDs,
// red = the `REC` LED (both LED colors verified on the device, `docs/mssc-hardware-reference.md` §4.2).

import OpenSWSCCore
import SWSCKit
import SwiftUI

enum VisualizerPalette {
    /// Live physical input (pressed controls, puck position, physical switch position).
    static let live = Color.teal
    /// The amber/orange LEDs of `Button 1...6` (the HID descriptor says green; the device lights amber).
    static let amberLED = Color(red: 1.0, green: 0.62, blue: 0.04)
    /// The red `REC` LED.
    static let recLED = Color(red: 0.94, green: 0.16, blue: 0.12)
    /// Thin outlines on the device shell and its controls.
    static let outline = Color.primary.opacity(0.14)
    /// The resting fill of a control.
    static let controlFill = Color.primary.opacity(0.06)
}

// MARK: - Control face

/// The face of a selectable control: a teal fill while physically pressed and an accent border while
/// selected in the editor.
struct ControlFace: ViewModifier {
    let isPressed: Bool
    let isSelected: Bool
    var cornerRadius: CGFloat = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(isPressed ? VisualizerPalette.live.opacity(0.32) : VisualizerPalette.controlFill))
            .overlay(
                shape.strokeBorder(
                    isSelected ? Color.accentColor : VisualizerPalette.outline,
                    lineWidth: isSelected ? 2.5 : 1
                )
            )
            .contentShape(shape)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isPressed)
    }
}

extension View {
    func controlFace(isPressed: Bool, isSelected: Bool, cornerRadius: CGFloat = 10) -> some View {
        modifier(ControlFace(isPressed: isPressed, isSelected: isSelected, cornerRadius: cornerRadius))
    }

    /// Accessibility for a selectable control: its name, live state, and the `.isSelected` trait.
    func controlAccessibility(label: String, value: String, isSelected: Bool) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityHint("Selects this control in the editor.")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Badges

/// A small capsule badge, tinted by `tint`.
struct VisualizerBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

// MARK: - LED lamp

/// One hardware LED: a tinted lens that lights up `solid` or blinks at the hardware cadence.
///
/// Blinking uses a `TimelineView` that runs only while this LED blinks. With Reduce Motion on, a blinking
/// LED shows steady half brightness with a dashed ring instead of animating.
struct LEDLamp: View {
    let mode: LEDMode
    let color: Color
    let cadence: BlinkCadence
    var diameter: CGFloat = 12

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch mode {
            case .off:
                lamp(intensity: 0)
            case .solid:
                lamp(intensity: 1)
            case .fastBlink:
                if reduceMotion {
                    lamp(intensity: 0.55)
                        .overlay(
                            Circle()
                                .strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                .padding(-3)
                        )
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        lamp(intensity: cadence.intensity(at: context.date))
                    }
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private func lamp(intensity: Double) -> some View {
        Circle()
            .fill(color.opacity(0.16 + 0.84 * intensity))
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5))
            .shadow(color: color.opacity(0.85 * intensity), radius: 5 * intensity)
    }
}
