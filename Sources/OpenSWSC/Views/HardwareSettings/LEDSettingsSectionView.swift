// LED policy, hardware blink cadence (`~13.6 ms/unit`), inline preview, hardware "Test Blink", and teardown settings.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

/// Configures `LEDSettings`, previews the hardware blink cadence, and embeds isolated live LED/blink status views.
struct LEDSettingsSectionView<BlinkTestControl: View, LiveStatusContent: View>: View {
    let ledSettings: LEDSettings
    let onCommitLEDSettings: (LEDSettings) -> Void
    @ViewBuilder let blinkTestControl: (@escaping () -> Void) -> BlinkTestControl
    @ViewBuilder let liveStatusContent: () -> LiveStatusContent

    @State private var draft: LEDSettings
    @State private var isDragging = false

    init(
        ledSettings: LEDSettings,
        onCommitLEDSettings: @escaping (LEDSettings) -> Void,
        @ViewBuilder blinkTestControl: @escaping (@escaping () -> Void) -> BlinkTestControl,
        @ViewBuilder liveStatusContent: @escaping () -> LiveStatusContent
    ) {
        self.ledSettings = ledSettings
        self.onCommitLEDSettings = onCommitLEDSettings
        self.blinkTestControl = blinkTestControl
        self.liveStatusContent = liveStatusContent
        _draft = State(initialValue: ledSettings)
    }

    var body: some View {
        Group {
            Section {
                Picker(
                    "Button LED Policy",
                    selection: Binding(
                        get: { draft.policy },
                        set: { policy in
                            draft.policy = policy
                            commitDraft()
                        }
                    )
                ) {
                    ForEach(LEDPolicy.allCases, id: \.self) { policy in
                        Text(HardwareSettingsFormatting.policyTitle(policy)).tag(policy)
                    }
                }
                .pickerStyle(.segmented)

                Text(HardwareSettingsFormatting.policyDescription(draft.policy))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(
                    "Blink button LED while its macro is running",
                    isOn: Binding(
                        get: { draft.blinkOnActiveMacro },
                        set: { enabled in
                            draft.blinkOnActiveMacro = enabled
                            commitDraft()
                        }
                    ))

                Toggle(
                    "Turn all LEDs off on quit or system sleep",
                    isOn: Binding(
                        get: { draft.turnOffLEDsOnQuitOrSleep },
                        set: { enabled in
                            draft.turnOffLEDsOnQuitOrSleep = enabled
                            commitDraft()
                        }
                    ))
            } header: {
                Text("LED Behavior")
            } footer: {
                Text(
                    "Buttons 1–6 have amber hardware LEDs and REC has a red LED. Only firmware-safe states (Off, Solid, Fast Blink) are ever sent."
                )
            }

            Section {
                TuningSliderRow(
                    title: "Blink On Time",
                    value: draft.blinkOnMilliseconds,
                    range: ProfileSchema.blinkMillisecondsRange,
                    unit: "ms",
                    subtitle: HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: draft.blinkOnMilliseconds),
                    onDraftChange: { value in
                        draft.blinkOnMilliseconds = HardwareSettingsFormatting.clampedBlinkMilliseconds(value)
                    },
                    onCommit: commitDraft,
                    onEditingChanged: handleDragging
                )

                TuningSliderRow(
                    title: "Blink Off Time",
                    value: draft.blinkOffMilliseconds,
                    range: ProfileSchema.blinkMillisecondsRange,
                    unit: "ms",
                    subtitle: HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: draft.blinkOffMilliseconds),
                    onDraftChange: { value in
                        draft.blinkOffMilliseconds = HardwareSettingsFormatting.clampedBlinkMilliseconds(value)
                    },
                    onCommit: commitDraft,
                    onEditingChanged: handleDragging
                )

                HStack(spacing: 8) {
                    Text(
                        HardwareSettingsFormatting.blinkCycleSummary(
                            onMilliseconds: draft.blinkOnMilliseconds,
                            offMilliseconds: draft.blinkOffMilliseconds
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                    Spacer()

                    Button("Fast") { applyBlinkPreset(onMs: 150, offMs: 150) }
                        .controlSize(.small)
                    Button("Balanced") { applyBlinkPreset(onMs: 400, offMs: 400) }
                        .controlSize(.small)
                    Button("Slow") { applyBlinkPreset(onMs: 900, offMs: 900) }
                        .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        BlinkCadencePreviewSwatch(
                            onMilliseconds: draft.blinkOnMilliseconds,
                            offMilliseconds: draft.blinkOffMilliseconds
                        )
                        Spacer()
                        blinkTestControl(commitDraft)
                    }
                }
                .padding(.top, 2)
            } header: {
                Text("Hardware Blink Cadence (Feature Report 2)")
            } footer: {
                Text(
                    "Each hardware timing unit lasts ~13.6 ms (quantized to units 1–255; unit 0 is never sent). Adjusting sliders updates the controller live when connected."
                )
            }

            Section("Live Controller LED State") {
                liveStatusContent()
            }
        }
        .onChange(of: ledSettings) { _, newValue in
            guard !isDragging else { return }
            draft = newValue
        }
        .onDisappear {
            if isDragging {
                isDragging = false
                commitDraft()
            }
        }
    }

    private func applyBlinkPreset(onMs: Int, offMs: Int) {
        draft.blinkOnMilliseconds = HardwareSettingsFormatting.clampedBlinkMilliseconds(onMs)
        draft.blinkOffMilliseconds = HardwareSettingsFormatting.clampedBlinkMilliseconds(offMs)
        commitDraft()
    }

    private func handleDragging(_ editing: Bool) {
        isDragging = editing
        if !editing {
            commitDraft()
        }
    }

    private func commitDraft() {
        guard draft != ledSettings else { return }
        onCommitLEDSettings(draft)
    }
}

// MARK: - Live Blink Test Button & Status Leaves

struct BlinkTestButtonRow: View {
    let isRunning: Bool
    let isConnected: Bool
    let isPaused: Bool
    let isSuspendedForSleep: Bool
    let isBlinkTestActive: Bool
    var isMacroRecordingActive: Bool = false
    let onStartBlinkTest: () -> Void
    let onStopBlinkTest: () -> Void

    private var canRunBlinkTest: Bool {
        isRunning && isConnected && !isPaused && !isSuspendedForSleep && !isMacroRecordingActive
    }

    private var disabledHelp: String {
        if !isConnected { return "Connect the Strategic Commander to test blink cadence on hardware." }
        if isMacroRecordingActive { return "Finish or cancel macro recording before testing blink cadence." }
        if isPaused { return "Resume mapping to send LED test commands to the controller." }
        if isSuspendedForSleep { return "LED writes are paused while the Mac is sleeping." }
        return "Runtime is currently stopped."
    }

    var body: some View {
        if isBlinkTestActive {
            HStack(spacing: 8) {
                Label("Blinking on controller", systemImage: "lightbulb.max.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button("Stop Blink Test", action: onStopBlinkTest)
            }
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                Button("Test Blink (3 s)", action: onStartBlinkTest)
                    .disabled(!canRunBlinkTest)
                    .help(canRunBlinkTest ? "Blink all hardware LEDs for 3 seconds using this cadence." : disabledHelp)
                if !canRunBlinkTest {
                    Text(disabledHelp)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

struct LiveLEDStatusRows: View {
    let desiredLEDs: LEDStateReport
    let appliedLEDs: LEDStateReport?
    let desiredBlinkTiming: BlinkTimingReport
    let appliedBlinkTiming: BlinkTimingReport?

    var body: some View {
        Group {
            LabeledContent("Desired LEDs") {
                Text(HardwareSettingsFormatting.describeLEDs(desiredLEDs))
                    .font(.caption.monospacedDigit())
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("On Controller") {
                if let appliedLEDs {
                    Text(HardwareSettingsFormatting.describeLEDs(appliedLEDs))
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                } else {
                    Text("Not written yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            LabeledContent("Desired Blink Timing") {
                Text(desiredBlinkTiming.timingDescription)
                    .font(.caption.monospacedDigit())
            }
            LabeledContent("Applied Blink Timing") {
                if let appliedBlinkTiming {
                    Text(appliedBlinkTiming.timingDescription)
                        .font(.caption.monospacedDigit())
                } else {
                    Text("Not written yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Inline Blink Preview Swatch

private struct BlinkCadencePreviewSwatch: View {
    let onMilliseconds: Int
    let offMilliseconds: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var onSeconds: Double {
        Double(HardwareSettingsFormatting.quantizedBlinkPhase(milliseconds: onMilliseconds).units)
            * HardwareConstants.blinkTimingUnitMilliseconds / 1000.0
    }

    private var offSeconds: Double {
        Double(HardwareSettingsFormatting.quantizedBlinkPhase(milliseconds: offMilliseconds).units)
            * HardwareConstants.blinkTimingUnitMilliseconds / 1000.0
    }

    var body: some View {
        HStack(spacing: 8) {
            if reduceMotion {
                lampPair(isLit: true, isReducedMotion: true)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let period = max(onSeconds + offSeconds, 0.02)
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                    let normalized = phase < 0 ? phase + period : phase
                    lampPair(isLit: normalized < onSeconds, isReducedMotion: false)
                }
            }
            Text(reduceMotion ? "Preview (Reduce Motion)" : "Live cadence preview")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Blink cadence preview: on \(HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: onMilliseconds)), "
                + "off \(HardwareSettingsFormatting.blinkPhaseLabel(milliseconds: offMilliseconds))"
        )
    }

    private func lampPair(isLit: Bool, isReducedMotion: Bool) -> some View {
        HStack(spacing: 6) {
            previewDot(color: .orange, isLit: isLit, isReducedMotion: isReducedMotion)
            previewDot(color: .red, isLit: isLit, isReducedMotion: isReducedMotion)
        }
    }

    private func previewDot(color: Color, isLit: Bool, isReducedMotion: Bool) -> some View {
        let opacity: Double = isReducedMotion ? 0.55 : (isLit ? 1.0 : 0.18)
        return Circle()
            .fill(color.opacity(opacity))
            .frame(width: 11, height: 11)
            .overlay {
                if isReducedMotion {
                    Circle().strokeBorder(color.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [2, 1.5]))
                } else {
                    Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 0.75)
                }
            }
            .shadow(color: (!isReducedMotion && isLit) ? color.opacity(0.6) : .clear, radius: 4)
    }
}
