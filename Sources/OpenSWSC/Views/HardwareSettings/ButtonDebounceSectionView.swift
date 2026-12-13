// Button debounce controls: global `shiftDebounce` and per-button overrides for all 12 physical buttons.

import OpenSWSCCore
import SWSCKit
import SwiftUI

/// Configures global Shift debounce and optional per-button overrides (`PhysicalButton.allCases`).
/// Shares the single `draft` binding owned by the parent tab so puck and debounce edits never conflict.
struct ButtonDebounceSectionView: View {
    @Binding var draft: HardwareTuning
    let onCommitDraft: () -> Void
    let onEditingChanged: (Bool) -> Void

    private var sortedOverriddenButtons: [PhysicalButton] {
        PhysicalButton.allCases.filter { draft.buttonDebounceOverrides[$0] != nil }
    }

    private var availableButtonsForOverride: [PhysicalButton] {
        PhysicalButton.allCases.filter { draft.buttonDebounceOverrides[$0] == nil }
    }

    var body: some View {
        Group {
            Section {
                TuningSliderRow(
                    title: "Shift Press Debounce",
                    value: draft.shiftDebounce.pressMs,
                    range: ProfileSchema.debounceMillisecondsRange,
                    unit: "ms",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingShiftDebounce(
                            pressMs: value,
                            releaseMs: draft.shiftDebounce.releaseMs,
                            in: draft
                        )
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
                TuningSliderRow(
                    title: "Shift Release Debounce",
                    value: draft.shiftDebounce.releaseMs,
                    range: ProfileSchema.debounceMillisecondsRange,
                    unit: "ms",
                    onDraftChange: { value in
                        draft = HardwareTuningEdits.settingShiftDebounce(
                            pressMs: draft.shiftDebounce.pressMs,
                            releaseMs: value,
                            in: draft
                        )
                    },
                    onCommit: onCommitDraft,
                    onEditingChanged: onEditingChanged
                )
            } header: {
                Text("Global Shift Debounce (Shift 1–3)")
            } footer: {
                Text(
                    "Asymmetric release-hold debounce (0 ms press / 30 ms release by default) engages Shift layers instantly while absorbing contact chatter on aged switches such as Shift 2."
                )
            }

            Section {
                if sortedOverriddenButtons.isEmpty {
                    Text(
                        "No per-button overrides. Shift 1–3 inherit Global Shift Debounce; all other buttons use 0 ms."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(sortedOverriddenButtons, id: \.self) { button in
                        if let config = draft.buttonDebounceOverrides[button] {
                            ButtonDebounceOverrideRow(
                                button: button,
                                config: config,
                                inheritedDefault: button.isShift ? draft.shiftDebounce : .none,
                                onDraftChange: { updated in
                                    draft = HardwareTuningEdits.settingButtonOverride(updated, for: button, in: draft)
                                },
                                onCommit: onCommitDraft,
                                onEditingChanged: onEditingChanged,
                                onRemove: {
                                    draft = HardwareTuningEdits.removingButtonOverride(for: button, in: draft)
                                    onCommitDraft()
                                }
                            )
                        }
                    }
                }

                if !availableButtonsForOverride.isEmpty {
                    Menu("Add Per-Button Override…") {
                        ForEach(availableButtonsForOverride, id: \.self) { button in
                            Button(button.displayName) {
                                let suggested = HardwareTuningEdits.suggestedOverride(for: button, in: draft)
                                draft = HardwareTuningEdits.settingButtonOverride(suggested, for: button, in: draft)
                                onCommitDraft()
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                }
            } header: {
                Text("Per-Button Debounce Overrides")
            } footer: {
                Text("Override press/release debounce independently for any of the 12 physical buttons (0–150 ms).")
            }
        }
    }
}

private struct ButtonDebounceOverrideRow: View {
    let button: PhysicalButton
    let config: DebounceConfig
    let inheritedDefault: DebounceConfig
    let onDraftChange: (DebounceConfig) -> Void
    let onCommit: () -> Void
    let onEditingChanged: (Bool) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(button.displayName)
                    .font(.subheadline.weight(.semibold))
                Text("HID #\(button.hidButtonNumber)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.secondary.opacity(0.14), in: Capsule())
                Spacer()
                Button(role: .destructive, action: onRemove) {
                    Label("Remove", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(
                    "Revert \(button.displayName) to default (\(inheritedDefault.pressMs)/\(inheritedDefault.releaseMs) ms)"
                )
            }

            TuningSliderRow(
                title: "Press",
                value: config.pressMs,
                range: ProfileSchema.debounceMillisecondsRange,
                unit: "ms",
                onDraftChange: { value in
                    onDraftChange(DebounceConfig(pressMs: value, releaseMs: config.releaseMs))
                },
                onCommit: onCommit,
                onEditingChanged: onEditingChanged
            )
            TuningSliderRow(
                title: "Release",
                value: config.releaseMs,
                range: ProfileSchema.debounceMillisecondsRange,
                unit: "ms",
                onDraftChange: { value in
                    onDraftChange(DebounceConfig(pressMs: config.pressMs, releaseMs: value))
                },
                onCommit: onCommit,
                onEditingChanged: onEditingChanged
            )
        }
        .padding(.vertical, 4)
    }
}
