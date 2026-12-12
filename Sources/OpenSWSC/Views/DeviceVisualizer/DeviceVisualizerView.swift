// Placeholder root of the live controller visualizer (Issue #13 replaces its contents).
// Already selects controls through `AppModel.selectControl(_:)`, so the editor next to it follows.

import SwiftUI
import SWSCKit
import SWSCRuntime

struct DeviceVisualizerView: View {
    let model: AppModel

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 8)]

    var body: some View {
        let snapshot = model.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VisualizerPlaceholderHeader(
                    title: "Controller",
                    note: "The interactive controller visualizer arrives with Issue #13."
                )

                LabeledContent("Status", value: AppModel.describe(snapshot.connectionState))
                LabeledContent("Profile switch", value: "Position \(snapshot.profileSwitchPosition.rawValue)")
                LabeledContent("Shift layer", value: AppModel.describe(snapshot.shiftMask))
                LabeledContent(
                    "Puck",
                    value: "X \(snapshot.rawPuck.x)  Y \(snapshot.rawPuck.y)  Rz \(snapshot.rawPuck.rz)"
                )
                if !snapshot.engagedDirections.isEmpty {
                    LabeledContent(
                        "Directions",
                        value: PuckDirection.allCases.filter(snapshot.engagedDirections.contains)
                            .map(\.rawValue).joined(separator: ", ")
                    )
                }

                Text("Controls")
                    .font(.headline)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(EditableControl.allCases, id: \.self) { control in
                        ControlTile(
                            title: control.displayName,
                            isPressed: Self.isActive(control, in: snapshot),
                            isSelected: model.selectedControl == control
                        ) {
                            model.selectControl(control)
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    static func isActive(_ control: EditableControl, in snapshot: RuntimeSnapshot) -> Bool {
        switch control {
        case let .button(button):
            return snapshot.pressedButtons.contains(button.physicalButton)
        case .puckXY:
            return snapshot.rawPuck.x != 0 || snapshot.rawPuck.y != 0
        case .puckRz:
            return snapshot.rawPuck.rz != 0
        }
    }
}

/// One selectable control; lit while pressed or deflected.
private struct ControlTile: View {
    let title: String
    let isPressed: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Text(title)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isPressed ? Color.orange.opacity(0.45) : Color.secondary.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// This placeholder's title and "coming with Issue #13" note. Private, so Wave 6 views stay independent.
private struct VisualizerPlaceholderHeader: View {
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
