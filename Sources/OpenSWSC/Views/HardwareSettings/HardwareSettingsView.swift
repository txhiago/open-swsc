// Placeholder root of the hardware tuning and LED settings (Issue #15 replaces its contents).
// Shows the live connection, LED, and tuning state read-only.

import SwiftUI
import SWSCKit
import SWSCRuntime

struct HardwareSettingsView: View {
    let model: AppModel

    var body: some View {
        let snapshot = model.snapshot
        let settings = model.settings
        let tuning = settings.globalTuning
        Form {
            Section {
                HardwarePlaceholderHeader(
                    title: "Hardware",
                    note: "Tuning, debounce, and LED settings become editable with Issue #15."
                )
            }

            Section("Connection") {
                LabeledContent("Status", value: AppModel.describe(snapshot.connectionState))
                LabeledContent("Open mode", value: snapshot.openMode.rawValue)
                if let error = snapshot.lastTransportError {
                    Text(error.guidance)
                        .foregroundStyle(.secondary)
                }
                if let warning = snapshot.lastWarning {
                    LabeledContent("Last warning", value: String(describing: warning))
                }
                Button("Retry Connection") { model.retryDeviceConnect() }
            }

            Section("LEDs") {
                LabeledContent("Policy", value: settings.ledSettings.policy.rawValue)
                LabeledContent(
                    "Blink",
                    value: "\(settings.ledSettings.blinkOnMilliseconds) ms on, "
                        + "\(settings.ledSettings.blinkOffMilliseconds) ms off"
                )
                LabeledContent("Off on quit or sleep", value: settings.ledSettings.turnOffLEDsOnQuitOrSleep ? "Yes" : "No")
                LabeledContent("Desired", value: snapshot.desiredLEDs.slotValuesDescription)
                LabeledContent("On the controller", value: snapshot.appliedLEDs?.slotValuesDescription ?? "Not written yet")
            }

            Section("Puck tuning (global)") {
                LabeledContent("X/Y engage / release", value: "\(tuning.xyDiscreteEngage) / \(tuning.xyDiscreteRelease)")
                LabeledContent("Rz engage / release", value: "\(tuning.rzDiscreteEngage) / \(tuning.rzDiscreteRelease)")
                LabeledContent(
                    "Continuous deadzone X/Y, Rz",
                    value: "\(tuning.xyContinuousDeadzone), \(tuning.rzContinuousDeadzone)"
                )
                LabeledContent("Shift puck suppression", value: "\(tuning.shiftTransitionPuckSuppressionMs) ms")
            }

            Section("Storage") {
                LabeledContent("Profiles and settings", value: model.storeLocation.path)
                ForEach(model.storeWarnings, id: \.self) { warning in
                    Text(warning)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// This placeholder's title and "coming with Issue #15" note. Private, so Wave 6 views stay independent.
private struct HardwarePlaceholderHeader: View {
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
