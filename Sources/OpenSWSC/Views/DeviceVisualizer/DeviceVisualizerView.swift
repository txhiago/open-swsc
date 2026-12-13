// The live Strategic Commander visualizer (Issue #13): a SwiftUI schematic of every control, driven by
// the runtime snapshot and the profile being edited. Clicking a control selects it in the editor.

import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import SwiftUI

struct DeviceVisualizerView: View {
    let model: AppModel

    var body: some View {
        ControllerSchematicView(
            state: VisualizerState(
                snapshot: model.snapshot,
                profile: model.selectedProfile,
                settings: model.settings,
                editingLayer: model.editingLayer,
                followsHardwareSwitch: model.followHardwareSwitch,
                selectedControl: model.selectedControl
            ),
            actions: VisualizerActions(
                selectControl: { model.selectControl($0) },
                toggleShift: { bit in Self.toggle(bit, in: model) },
                selectSwitchPosition: { position in
                    model.followHardwareSwitch = false
                    model.editingSwitchPosition = position
                },
                followHardwareSwitch: { model.followHardwareSwitch = true }
            )
        )
    }

    /// With advanced multi-shift layers on, toggles one bit (`Shift 1 + Shift 3` is reachable). Otherwise
    /// only the classic layers exist, so a click selects that `Shift` layer, or returns to Base when it is
    /// already selected.
    private static func toggle(_ bit: ShiftMask, in model: AppModel) {
        if model.settings.showAdvancedMultiShiftLayers {
            model.editingShiftMask.formSymmetricDifference(bit)
        } else {
            model.editingShiftMask = model.editingShiftMask == bit ? .base : bit
        }
    }
}
