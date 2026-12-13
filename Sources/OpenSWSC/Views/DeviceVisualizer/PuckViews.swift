// The floating puck: an `X`/`Y` reticle and an `Rz` twist gauge, each with raw and conditioned values,
// the tuning thresholds of the edited layer's axis mode, and the live engaged directions.
// Raw axes span `-512...511`: left/forward/counter-clockwise are negative (`docs/mssc-hardware-reference.md` §4.1).

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

private let rawLimit = 512.0

// MARK: - X/Y reticle

struct PuckReticleView: View {
    let state: VisualizerState
    let select: () -> Void

    private var isSelected: Bool { state.isSelected(.puckXY) }

    var body: some View {
        let raw = state.snapshot.rawPuck
        let conditioned = state.snapshot.conditionedPuck
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Puck X/Y")
                        .font(.headline)
                    Spacer(minLength: 4)
                    VisualizerBadge(text: ActionSummary.modeName(of: state.axes.xy))
                }
                ReticleCanvas(
                    raw: raw,
                    conditioned: conditioned,
                    binding: state.axes.xy,
                    tuning: state.tuning,
                    engaged: state.snapshot.engagedDirections
                )
                .aspectRatio(1, contentMode: .fit)
                HStack {
                    Text("X \(raw.x)  Y \(raw.y)")
                    Spacer(minLength: 4)
                    Text("→ \(formatted(conditioned.x)), \(formatted(conditioned.y))")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())
            }
            .padding(10)
            .frame(minWidth: 170, idealWidth: 230, maxWidth: 300)
            .controlFace(isPressed: false, isSelected: isSelected, cornerRadius: 14)
            .overlay(alignment: .topLeading) { activityDot(isActive: state.isPuckXYDeflected) }
        }
        .buttonStyle(.plain)
        .help(directionHelp)
        .controlAccessibility(
            label: "Puck X/Y",
            value: "Mode \(ActionSummary.modeName(of: state.axes.xy)). X \(raw.x), Y \(raw.y)."
                + engagedDescription,
            isSelected: isSelected
        )
    }

    private var engagedDescription: String {
        let engaged = [PuckDirection.left, .right, .forward, .back].filter(state.snapshot.engagedDirections.contains)
        return engaged.isEmpty ? "" : " Engaged: " + engaged.map(\.rawValue).joined(separator: ", ") + "."
    }

    private var directionHelp: String {
        guard case let .discreteDirections(left, right, forward, back) = state.axes.xy else {
            return "Puck X/Y: \(ActionSummary.modeName(of: state.axes.xy))"
        }
        let entries = [("Left", left), ("Right", right), ("Forward", forward), ("Back", back)]
        return
            entries
            .map { "\($0.0): \($0.1.map(ActionSummary.text(for:)) ?? "Unbound")" }
            .joined(separator: "\n")
    }
}

/// Draws the reticle. Per-axis thresholds are drawn as squares, because the engine compares each axis on
/// its own (`AxisConditioner`).
private struct ReticleCanvas: View {
    let raw: RawPuckValues
    let conditioned: ConditionedPuckValues
    let binding: PuckXYBinding
    let tuning: HardwareTuning
    let engaged: Set<PuckDirection>

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let plate = CGRect(
                x: (size.width - side) / 2,
                y: (size.height - side) / 2,
                width: side,
                height: side
            ).insetBy(dx: 2, dy: 2)
            let center = CGPoint(x: plate.midX, y: plate.midY)
            let scale = plate.width / 2 / rawLimit

            func square(_ threshold: Int) -> CGRect {
                let half = CGFloat(threshold) * scale
                return CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
            }

            // Plate and crosshair.
            let plateShape = Path(roundedRect: plate, cornerRadius: plate.width * 0.12)
            context.fill(plateShape, with: .color(.primary.opacity(0.04)))
            context.stroke(plateShape, with: .color(.primary.opacity(0.16)), lineWidth: 1)
            var cross = Path()
            cross.move(to: CGPoint(x: plate.minX, y: center.y))
            cross.addLine(to: CGPoint(x: plate.maxX, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: plate.minY))
            cross.addLine(to: CGPoint(x: center.x, y: plate.maxY))
            context.stroke(cross, with: .color(.primary.opacity(0.12)), lineWidth: 0.5)

            // Engaged directions: the strip beyond the engage threshold on the engaged side.
            let engage = CGFloat(tuning.xyDiscreteEngage) * scale
            let strips: [(PuckDirection, CGRect)] = [
                (.left, CGRect(x: plate.minX, y: plate.minY, width: plate.width / 2 - engage, height: plate.height)),
                (
                    .right,
                    CGRect(x: center.x + engage, y: plate.minY, width: plate.width / 2 - engage, height: plate.height)
                ),
                (.forward, CGRect(x: plate.minX, y: plate.minY, width: plate.width, height: plate.height / 2 - engage)),
                (
                    .back,
                    CGRect(x: plate.minX, y: center.y + engage, width: plate.width, height: plate.height / 2 - engage)
                ),
            ]
            for (direction, rect) in strips where engaged.contains(direction) {
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 6),
                    with: .color(VisualizerPalette.live.opacity(0.2))
                )
            }

            // Thresholds for the edited layer's mode.
            switch binding {
            case .discreteDirections:
                context.stroke(
                    Path(square(tuning.xyDiscreteRelease)),
                    with: .color(.primary.opacity(0.35)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
                context.stroke(Path(square(tuning.xyDiscreteEngage)), with: .color(.primary.opacity(0.5)), lineWidth: 1)
            case .continuousScroll, .continuousMouse:
                let deadzone = Path(square(tuning.xyContinuousDeadzone))
                context.fill(deadzone, with: .color(.primary.opacity(0.08)))
                context.stroke(deadzone, with: .color(.primary.opacity(0.4)), lineWidth: 1)
            case .disabled:
                break
            }

            // Conditioned output (`-1...1` mapped onto the full plate): a hollow ring.
            let output = CGPoint(
                x: center.x + CGFloat(conditioned.x) * plate.width / 2,
                y: center.y + CGFloat(conditioned.y) * plate.height / 2
            )
            if conditioned.x != 0 || conditioned.y != 0 {
                let ring = CGRect(x: output.x - 7, y: output.y - 7, width: 14, height: 14)
                context.stroke(Path(ellipseIn: ring), with: .color(.primary.opacity(0.7)), lineWidth: 1.5)
            }

            // Raw position: a teal dot with a tether to the center.
            let position = CGPoint(
                x: center.x + CGFloat(clamped(raw.x)) * scale,
                y: center.y + CGFloat(clamped(raw.y)) * scale
            )
            var tether = Path()
            tether.move(to: center)
            tether.addLine(to: position)
            context.stroke(tether, with: .color(VisualizerPalette.live.opacity(0.6)), lineWidth: 1.5)
            let dot = CGRect(x: position.x - 5.5, y: position.y - 5.5, width: 11, height: 11)
            context.fill(Path(ellipseIn: dot), with: .color(VisualizerPalette.live))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Rz twist gauge

struct TwistGaugeView: View {
    let state: VisualizerState
    let select: () -> Void

    private var isSelected: Bool { state.isSelected(.puckRz) }

    var body: some View {
        let raw = state.snapshot.rawPuck.rz
        let conditioned = state.snapshot.conditionedPuck.rz
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Twist (Rz)")
                        .font(.headline)
                    Spacer(minLength: 4)
                    VisualizerBadge(text: ActionSummary.modeName(of: state.axes.rz))
                }
                TwistCanvas(
                    raw: raw,
                    conditioned: conditioned,
                    binding: state.axes.rz,
                    tuning: state.tuning,
                    engaged: state.snapshot.engagedDirections
                )
                .aspectRatio(1.3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    HStack {
                        directionLabel("↺ CCW", isEngaged: state.snapshot.engagedDirections.contains(.counterClockwise))
                        Spacer()
                        directionLabel("CW ↻", isEngaged: state.snapshot.engagedDirections.contains(.clockwise))
                    }
                }
                HStack {
                    Text("Rz \(raw)")
                    Spacer(minLength: 4)
                    Text("→ \(formatted(conditioned))")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())
            }
            .padding(10)
            .frame(minWidth: 170, idealWidth: 230, maxWidth: 300)
            .controlFace(isPressed: false, isSelected: isSelected, cornerRadius: 14)
            .overlay(alignment: .topLeading) { activityDot(isActive: state.isPuckRzDeflected) }
        }
        .buttonStyle(.plain)
        .help(directionHelp)
        .controlAccessibility(
            label: "Puck Twist (Rz)",
            value: "Mode \(ActionSummary.modeName(of: state.axes.rz)). Rz \(raw)." + engagedDescription,
            isSelected: isSelected
        )
    }

    private func directionLabel(_ text: String, isEngaged: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(isEngaged ? .bold : .regular))
            .foregroundStyle(isEngaged ? AnyShapeStyle(VisualizerPalette.live) : AnyShapeStyle(.secondary))
    }

    private var engagedDescription: String {
        let engaged = [PuckDirection.counterClockwise, .clockwise].filter(state.snapshot.engagedDirections.contains)
        return engaged.isEmpty ? "" : " Engaged: " + engaged.map(\.rawValue).joined(separator: ", ") + "."
    }

    private var directionHelp: String {
        guard case let .discreteDirections(counterClockwise, clockwise) = state.axes.rz else {
            return "Twist (Rz): \(ActionSummary.modeName(of: state.axes.rz))"
        }
        return "Counter-clockwise: \(counterClockwise.map(ActionSummary.text(for:)) ?? "Unbound")\n"
            + "Clockwise: \(clockwise.map(ActionSummary.text(for:)) ?? "Unbound")"
    }
}

/// Draws a 270° gauge: straight up is rest, left is counter-clockwise (`Rz < 0`), right is clockwise.
private struct TwistCanvas: View {
    let raw: Int
    let conditioned: Double
    let binding: TwistBinding
    let tuning: HardwareTuning
    let engaged: Set<PuckDirection>

    /// Half of the gauge sweep, in degrees.
    private nonisolated static let halfSweep = 135.0

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width / 2, size.height / 1.72) - 8
            let center = CGPoint(x: size.width / 2, y: radius + 8)

            func angle(raw value: Double) -> Double {
                -90 + max(-1, min(1, value / rawLimit)) * Self.halfSweep
            }
            func point(_ degrees: Double, _ length: CGFloat) -> CGPoint {
                let radians = degrees * .pi / 180
                return CGPoint(
                    x: center.x + CGFloat(cos(radians)) * length, y: center.y + CGFloat(sin(radians)) * length)
            }
            func arc(from start: Double, to end: Double, radius length: CGFloat) -> Path {
                var path = Path()
                let steps = max(2, Int(abs(end - start) / 3))
                for step in 0...steps {
                    let degrees = start + (end - start) * Double(step) / Double(steps)
                    if step == 0 {
                        path.move(to: point(degrees, length))
                    } else {
                        path.addLine(to: point(degrees, length))
                    }
                }
                return path
            }
            func band(_ low: Double, _ high: Double, color: Color, width: CGFloat) {
                context.stroke(
                    arc(from: angle(raw: low), to: angle(raw: high), radius: radius),
                    with: .color(color),
                    style: StrokeStyle(lineWidth: width, lineCap: .round)
                )
            }
            func tick(_ value: Int, dashed: Bool) {
                var path = Path()
                path.move(to: point(angle(raw: Double(value)), radius - 11))
                path.addLine(to: point(angle(raw: Double(value)), radius + 11))
                context.stroke(
                    path,
                    with: .color(.primary.opacity(dashed ? 0.35 : 0.55)),
                    style: StrokeStyle(lineWidth: 1.2, dash: dashed ? [2, 2] : [])
                )
            }

            // Track.
            band(-rawLimit, rawLimit, color: .primary.opacity(0.1), width: 10)

            // Engaged direction: the arc beyond the engage threshold.
            let engage = Double(tuning.rzDiscreteEngage)
            if engaged.contains(.counterClockwise) {
                band(-rawLimit, -engage, color: VisualizerPalette.live.opacity(0.45), width: 10)
            }
            if engaged.contains(.clockwise) {
                band(engage, rawLimit, color: VisualizerPalette.live.opacity(0.45), width: 10)
            }

            // Thresholds for the edited layer's mode.
            switch binding {
            case .discreteDirections:
                for value in [-tuning.rzDiscreteEngage, tuning.rzDiscreteEngage] { tick(value, dashed: false) }
                for value in [-tuning.rzDiscreteRelease, tuning.rzDiscreteRelease] { tick(value, dashed: true) }
            case .continuousScroll:
                let deadzone = Double(tuning.rzContinuousDeadzone)
                band(-deadzone, deadzone, color: .primary.opacity(0.22), width: 10)
            case .disabled:
                break
            }

            // Conditioned output on an inner ring.
            if conditioned != 0 {
                let output = point(angle(raw: conditioned * rawLimit), radius - 20)
                context.stroke(
                    Path(ellipseIn: CGRect(x: output.x - 6, y: output.y - 6, width: 12, height: 12)),
                    with: .color(.primary.opacity(0.7)),
                    lineWidth: 1.5
                )
            }

            // Raw needle.
            var needle = Path()
            needle.move(to: center)
            needle.addLine(to: point(angle(raw: Double(raw)), radius))
            context.stroke(
                needle, with: .color(VisualizerPalette.live), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)),
                with: .color(VisualizerPalette.live)
            )
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Helpers

private func clamped(_ value: Int) -> Int {
    min(max(value, -512), 511)
}

private func formatted(_ value: Double) -> String {
    String(format: "%+.2f", value)
}

/// A small teal dot in a card's corner while that input moves.
@MainActor
private func activityDot(isActive: Bool) -> some View {
    Circle()
        .fill(VisualizerPalette.live)
        .frame(width: 7, height: 7)
        .padding(6)
        .opacity(isActive ? 1 : 0)
        .accessibilityHidden(true)
}
