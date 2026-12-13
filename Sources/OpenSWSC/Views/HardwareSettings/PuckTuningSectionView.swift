// Axis tuning (`X`, `Y`, `Rz`), live puck calibration bars, response curve preview, and Shift-transition suppression.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

/// Puck threshold, deadzone, live calibration, response curve preview, and Shift-transition suppression sections.
///
/// The parent owns the single `draft` binding (shared with `ButtonDebounceSectionView`), and the caller supplies
/// `livePuck` as an isolated child view so 125 Hz puck movement never redraws the slider controls.
struct PuckTuningSectionView<CalibrationContent: View, CurveContent: View>: View {
    @Binding var draft: HardwareTuning
    let isUsingProfileOverride: Bool
    let selectedProfileName: String?
    let onCommitDraft: () -> Void
    let onEditingChanged: (Bool) -> Void
    let onToggleProfileOverride: ((Bool) -> Void)?
    let onResetDefaults: () -> Void
    let onEditPuckBindings: () -> Void
    @ViewBuilder let calibrationContent: (HardwareTuning) -> CalibrationContent
    @ViewBuilder let curveContent: (HardwareTuning, ResponseCurve, PuckPreviewAxis) -> CurveContent

    @State private var previewCurve: ResponseCurve = .quadratic
    @State private var previewAxis: PuckPreviewAxis = .xy
    @State private var lastNonZeroSuppressionMs: Int

    init(
        draft: Binding<HardwareTuning>,
        isUsingProfileOverride: Bool,
        selectedProfileName: String?,
        onCommitDraft: @escaping () -> Void,
        onEditingChanged: @escaping (Bool) -> Void,
        onToggleProfileOverride: ((Bool) -> Void)?,
        onResetDefaults: @escaping () -> Void,
        onEditPuckBindings: @escaping () -> Void,
        @ViewBuilder calibrationContent: @escaping (HardwareTuning) -> CalibrationContent,
        @ViewBuilder curveContent: @escaping (HardwareTuning, ResponseCurve, PuckPreviewAxis) -> CurveContent
    ) {
        _draft = draft
        self.isUsingProfileOverride = isUsingProfileOverride
        self.selectedProfileName = selectedProfileName
        self.onCommitDraft = onCommitDraft
        self.onEditingChanged = onEditingChanged
        self.onToggleProfileOverride = onToggleProfileOverride
        self.onResetDefaults = onResetDefaults
        self.onEditPuckBindings = onEditPuckBindings
        self.calibrationContent = calibrationContent
        self.curveContent = curveContent
        let currentSuppression = draft.wrappedValue.shiftTransitionPuckSuppressionMs
        _lastNonZeroSuppressionMs = State(initialValue: currentSuppression > 0 ? currentSuppression : 120)
    }

    var body: some View {
        Group {
            if let profileName = selectedProfileName, let onToggleProfileOverride {
                Section("Tuning Scope") {
                    Toggle(
                        "Customize hardware tuning for \"\(profileName)\"",
                        isOn: Binding(
                            get: { isUsingProfileOverride },
                            set: { onToggleProfileOverride($0) }
                        ))
                    Text(
                        isUsingProfileOverride
                            ? "Changes below apply only to \"\(profileName)\"."
                            : "Changes below edit global defaults inherited by profiles without a custom override."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                calibrationContent(draft)
            } header: {
                Text("Live Puck Calibration")
            } footer: {
                Text(
                    "Solid ticks mark discrete engage thresholds, dashed ticks mark release thresholds, and the shaded band shows the continuous deadzone. Use this to clear thumb-to-puck coupling on X and incidental Rz twist."
                )
            }

            Section("Discrete Thresholds (Hysteresis)") {
                TuningSliderRow(
                    title: "X/Y Engage",
                    value: draft.xyDiscreteEngage,
                    range: ProfileSchema.discreteEngageRange,
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingXYDiscreteEngage(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
                TuningSliderRow(
                    title: "X/Y Release",
                    value: draft.xyDiscreteRelease,
                    range: ProfileSchema.discreteReleaseRange(engage: draft.xyDiscreteEngage),
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingXYDiscreteRelease(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
                TuningSliderRow(
                    title: "Rz Twist Engage",
                    value: draft.rzDiscreteEngage,
                    range: ProfileSchema.discreteEngageRange,
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingRZDiscreteEngage(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
                TuningSliderRow(
                    title: "Rz Twist Release",
                    value: draft.rzDiscreteRelease,
                    range: ProfileSchema.discreteReleaseRange(engage: draft.rzDiscreteEngage),
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingRZDiscreteRelease(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
            }

            Section("Continuous Deadzones") {
                TuningSliderRow(
                    title: "X/Y Deadzone",
                    value: draft.xyContinuousDeadzone,
                    range: ProfileSchema.continuousDeadzoneRange,
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingXYContinuousDeadzone(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
                TuningSliderRow(
                    title: "Rz Twist Deadzone",
                    value: draft.rzContinuousDeadzone,
                    range: ProfileSchema.continuousDeadzoneRange,
                    unit: "raw",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingRZContinuousDeadzone(value, in: draft)
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
            }

            Section("Response Curve Preview") {
                Picker("Preview Axis", selection: $previewAxis) {
                    ForEach(PuckPreviewAxis.allCases) { axis in
                        Text(axis.rawValue).tag(axis)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Curve Shape", selection: $previewCurve) {
                    ForEach(ResponseCurve.allCases, id: \.self) { curve in
                        Text(HardwareSettingsFormatting.responseCurveTitle(curve)).tag(curve)
                    }
                }
                .pickerStyle(.segmented)

                curveContent(draft, previewCurve, previewAxis)

                Text(HardwareSettingsFormatting.responseCurveDescription(previewCurve))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("Continuous speed, axis inversion, and response curve are configured per profile and layer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit Puck Bindings…", action: onEditPuckBindings)
                        .controlSize(.small)
                }
            }

            Section {
                Toggle(
                    "Suppress puck movement briefly after Shift changes",
                    isOn: Binding(
                        get: { draft.shiftTransitionPuckSuppressionMs > 0 },
                        set: { enabled in
                            if enabled {
                                let target = max(10, lastNonZeroSuppressionMs)
                                draft = HardwareTuningEdits.settingShiftSuppressionMs(target, in: draft)
                            } else {
                                if draft.shiftTransitionPuckSuppressionMs > 0 {
                                    lastNonZeroSuppressionMs = draft.shiftTransitionPuckSuppressionMs
                                }
                                draft = HardwareTuningEdits.settingShiftSuppressionMs(0, in: draft)
                            }
                            onCommitDraft()
                        }
                    ))

                if draft.shiftTransitionPuckSuppressionMs > 0 {
                    TuningSliderRow(
                        title: "Suppression Window",
                        value: draft.shiftTransitionPuckSuppressionMs,
                        range: 10...ProfileSchema.shiftTransitionSuppressionRange.upperBound,
                        unit: "ms",
                        onDraftChange: { value in
                            lastNonZeroSuppressionMs = value
                            draft = HardwareTuningEdits.settingShiftSuppressionMs(value, in: draft)
                        },
                        onCommit: onCommitDraft,
                        onEditingChanged: onEditingChanged
                    )
                }
            } header: {
                Text("Shift-Transition Puck Suppression")
            } footer: {
                Text(
                    "Optional grace window (0–300 ms) that absorbs involuntary thumb nudges on the puck when pressing or releasing Shift 1–3. Deflections already held keep working."
                )
            }

            Section {
                HStack {
                    Button("Reset to Recommended Defaults", action: onResetDefaults)
                        .disabled(draft == .default)
                    Spacer()
                    Text("Defaults: X/Y 260/180 (DZ 120), Rz 300/200 (DZ 220)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: draft.shiftTransitionPuckSuppressionMs) { _, newValue in
            if newValue > 0 {
                lastNonZeroSuppressionMs = newValue
            }
        }
    }
}

/// Which axis deadzone and live raw sample the Response Curve Preview displays.
enum PuckPreviewAxis: String, CaseIterable, Identifiable {
    case xy = "X / Y"
    case rz = "Rz Twist"
    var id: String { rawValue }
}

// MARK: - Live Calibration Bars

struct LiveAxisCalibrationBars: View {
    let rawPuck: RawPuckValues
    let tuning: HardwareTuning
    let isConnected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !isConnected {
                HStack(spacing: 6) {
                    Image(systemName: "cable.connector.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Controller disconnected — showing configured thresholds only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            AxisCalibrationBarRow(
                label: "X (Left / Right)",
                raw: isConnected ? rawPuck.x : 0,
                engage: tuning.xyDiscreteEngage,
                release: tuning.xyDiscreteRelease,
                deadzone: tuning.xyContinuousDeadzone,
                isConnected: isConnected
            )
            AxisCalibrationBarRow(
                label: "Y (Forward / Back)",
                raw: isConnected ? rawPuck.y : 0,
                engage: tuning.xyDiscreteEngage,
                release: tuning.xyDiscreteRelease,
                deadzone: tuning.xyContinuousDeadzone,
                isConnected: isConnected
            )
            AxisCalibrationBarRow(
                label: "Rz (Twist CCW / CW)",
                raw: isConnected ? rawPuck.rz : 0,
                engage: tuning.rzDiscreteEngage,
                release: tuning.rzDiscreteRelease,
                deadzone: tuning.rzContinuousDeadzone,
                isConnected: isConnected
            )
        }
        .padding(.vertical, 4)
    }
}

private struct AxisCalibrationBarRow: View {
    let label: String
    let raw: Int
    let engage: Int
    let release: Int
    let deadzone: Int
    let isConnected: Bool

    private var clampedRaw: Int {
        min(max(raw, AxisConditioner.rawRange.lowerBound), AxisConditioner.rawRange.upperBound)
    }

    private var statusColor: Color {
        guard isConnected else { return .secondary }
        let mag = abs(clampedRaw)
        if mag >= engage { return .teal }
        if mag > deadzone { return .accentColor }
        return .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("Eng ±\(engage) · Rel ±\(release) · DZ ±\(deadzone)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(isConnected ? String(format: "%+4d", clampedRaw) : "  --")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 44, alignment: .trailing)
            }

            Canvas { context, size in
                guard size.width > 4, size.height > 4 else { return }
                let midX = size.width / 2
                let barRect = CGRect(x: 0, y: 2, width: size.width, height: size.height - 4)
                let corner = RoundedRectangle(cornerRadius: 4)

                func xPos(for value: Int) -> CGFloat {
                    let norm = CGFloat(value) / 512.0
                    return min(max(midX + norm * (size.width / 2), 0), size.width)
                }

                context.fill(corner.path(in: barRect), with: .color(.secondary.opacity(0.14)))

                let dzLeft = xPos(for: -deadzone)
                let dzRight = xPos(for: deadzone)
                let dzRect = CGRect(x: dzLeft, y: barRect.minY, width: max(0, dzRight - dzLeft), height: barRect.height)
                context.fill(Path(dzRect), with: .color(.orange.opacity(0.16)))

                if isConnected, clampedRaw != 0 {
                    let rawX = xPos(for: clampedRaw)
                    let fillRect = CGRect(
                        x: min(midX, rawX),
                        y: barRect.minY + 2,
                        width: max(2, abs(rawX - midX)),
                        height: max(2, barRect.height - 4)
                    )
                    context.fill(Path(roundedRect: fillRect, cornerRadius: 2), with: .color(statusColor.opacity(0.75)))
                }

                var centerPath = Path()
                centerPath.move(to: CGPoint(x: midX, y: barRect.minY))
                centerPath.addLine(to: CGPoint(x: midX, y: barRect.maxY))
                context.stroke(centerPath, with: .color(.secondary.opacity(0.45)), lineWidth: 1)

                for sign in [-1, 1] {
                    let x = xPos(for: sign * release)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: barRect.minY))
                    path.addLine(to: CGPoint(x: x, y: barRect.maxY))
                    context.stroke(
                        path,
                        with: .color(.accentColor.opacity(0.65)),
                        style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])
                    )
                }

                for sign in [-1, 1] {
                    let x = xPos(for: sign * engage)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: barRect.minY))
                    path.addLine(to: CGPoint(x: x, y: barRect.maxY))
                    context.stroke(path, with: .color(.teal), lineWidth: 1.8)
                }

                context.stroke(corner.path(in: barRect), with: .color(.secondary.opacity(0.25)), lineWidth: 1)
            }
            .frame(height: 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), raw value \(isConnected ? "\(clampedRaw)" : "disconnected")")
        }
    }
}

// MARK: - Response Curve Chart

struct ResponseCurveChart: View {
    let deadzone: Int
    let selectedCurve: ResponseCurve
    let liveRaw: Int
    let isConnected: Bool

    var body: some View {
        Canvas { context, size in
            guard size.width > 20, size.height > 20 else { return }
            let inset: CGFloat = 10
            let plot = CGRect(
                x: inset,
                y: inset,
                width: size.width - inset * 2,
                height: size.height - inset * 2
            )

            func point(rawMagnitude: Double, output: Double) -> CGPoint {
                let x = plot.minX + CGFloat(rawMagnitude / 511.0) * plot.width
                let y = plot.maxY - CGFloat(output) * plot.height
                return CGPoint(x: x, y: y)
            }

            context.fill(Path(roundedRect: plot, cornerRadius: 4), with: .color(.secondary.opacity(0.08)))
            let dzWidth = CGFloat(Double(deadzone) / 511.0) * plot.width
            let dzRect = CGRect(x: plot.minX, y: plot.minY, width: min(plot.width, dzWidth), height: plot.height)
            context.fill(Path(dzRect), with: .color(.orange.opacity(0.14)))
            context.stroke(
                Path(roundedRect: plot, cornerRadius: 4), with: .color(.secondary.opacity(0.25)), lineWidth: 1)

            let steps = 64
            for curve in ResponseCurve.allCases {
                let isSelected = curve == selectedCurve
                var path = Path()
                for step in 0...steps {
                    let raw = Int((Double(step) / Double(steps) * 511.0).rounded())
                    let out = AxisConditioner.continuousValue(raw: raw, deadzone: deadzone, curve: curve)
                    let pt = point(rawMagnitude: Double(raw), output: out)
                    if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                context.stroke(
                    path,
                    with: .color(isSelected ? .accentColor : .secondary.opacity(0.35)),
                    style: StrokeStyle(lineWidth: isSelected ? 2.4 : 1.1, dash: isSelected ? [] : [4, 3])
                )
            }

            if isConnected {
                let mag = min(abs(liveRaw), 511)
                let out = abs(AxisConditioner.continuousValue(raw: mag, deadzone: deadzone, curve: selectedCurve))
                let pt = point(rawMagnitude: Double(mag), output: out)
                let dot = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
                context.fill(Path(ellipseIn: dot), with: .color(.teal))
                context.stroke(Path(ellipseIn: dot), with: .color(.white), lineWidth: 1.2)
            }
        }
        .frame(height: 112)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Response curve preview for \(HardwareSettingsFormatting.responseCurveTitle(selectedCurve)) with deadzone \(deadzone)"
        )
    }
}

// MARK: - Shared Slider Row

/// Integer slider + stepper pair that updates smoothly while dragging and commits once on release or step.
struct TuningSliderRow: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let unit: String
    let subtitle: String?
    let onDraftChange: (Int) -> Void
    let onCommit: () -> Void
    let onEditingChanged: (Bool) -> Void

    init(
        title: String,
        value: Int,
        range: ClosedRange<Int>,
        unit: String,
        subtitle: String? = nil,
        onDraftChange: @escaping (Int) -> Void,
        onCommit: @escaping () -> Void,
        onEditingChanged: @escaping (Bool) -> Void
    ) {
        self.title = title
        self.value = value
        self.range = range
        self.unit = unit
        self.subtitle = subtitle
        self.onDraftChange = onDraftChange
        self.onCommit = onCommit
        self.onEditingChanged = onEditingChanged
    }

    private var clampedValue: Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                Spacer()
                Text(subtitle ?? "\(clampedValue) \(unit)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Stepper(
                    "",
                    value: Binding(
                        get: { clampedValue },
                        set: { newValue in
                            onDraftChange(newValue)
                            onCommit()
                        }
                    ),
                    in: range
                )
                .labelsHidden()
                .controlSize(.small)
            }

            if range.lowerBound < range.upperBound {
                Slider(
                    value: Binding(
                        get: { Double(clampedValue) },
                        set: { onDraftChange(Int($0.rounded())) }
                    ),
                    in: Double(range.lowerBound)...Double(range.upperBound),
                    step: 1,
                    onEditingChanged: onEditingChanged
                )
                .accessibilityLabel(title)
                .accessibilityValue(subtitle ?? "\(clampedValue) \(unit)")
            }
        }
    }
}
