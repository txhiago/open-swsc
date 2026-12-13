// The edited layer: profile switch position (or following the physical switch) and the Shift layer,
// including the optional multi-Shift combinations of ADR-0003.

import OpenSWSCCore
import SWSCKit
import SwiftUI

struct LayerSelectorSections: View {
    @Bindable var model: AppModel
    let profile: Profile

    /// The edited layer. `AppModel` keeps `editingSwitchPosition` equal to the physical position while
    /// following it, so this equals `AppModel.editingLayer` without reading the live snapshot (which would
    /// redraw the whole editor on every puck movement).
    static func layer(of model: AppModel) -> LayerKey {
        LayerKey(position: model.editingSwitchPosition, shiftMask: model.editingShiftMask)
    }

    var body: some View {
        let layer = Self.layer(of: model)
        let showsAdvanced = model.settings.showAdvancedMultiShiftLayers
        let inheritedCount = ProfileEdits.inheritedButtonCount(in: layer, profile: profile)

        Section {
            Picker(
                "Profile switch",
                selection: Binding(
                    get: { model.editingSwitchPosition },
                    set: { position in
                        model.followHardwareSwitch = false
                        model.editingSwitchPosition = position
                    }
                )
            ) {
                ForEach(ProfileSwitchPosition.allCases, id: \.self) { position in
                    Text("\(position.rawValue)").tag(position)
                }
            }
            .pickerStyle(.segmented)
            .help("Choosing a position stops following the physical switch.")

            Toggle("Follow hardware switch", isOn: $model.followHardwareSwitch)

            shiftPicker(showsAdvanced: showsAdvanced)

            Toggle(
                "Advanced multi-shift combinations",
                isOn: Binding(
                    get: { showsAdvanced },
                    set: { setShowsAdvanced($0) }
                )
            )
            .help("Also edit layers for several Shift buttons held together (Shift 1+2, 1+3, 2+3, 1+2+3).")

            LabeledContent("Layer") {
                Text(layer.rawValue)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
            }
            if inheritedCount > 0 {
                EditorNote(
                    text:
                        "\(inheritedCount) button\(inheritedCount == 1 ? "" : "s") in this layer use\(inheritedCount == 1 ? "s" : "") the Base-layer binding.",
                    systemImage: "arrow.turn.down.right",
                    tint: .accentColor
                )
            } else if layer.shiftMask != .base, !profile.fallbackToBaseLayer {
                EditorNote(text: "Base-layer fallback is off: unbound buttons do nothing in this layer.")
            }
        } header: {
            Text("Layer")
        }
    }

    @ViewBuilder
    private func shiftPicker(showsAdvanced: Bool) -> some View {
        let masks = Self.shiftMasks(showsAdvanced: showsAdvanced, current: model.editingShiftMask)
        let picker = Picker("Shift layer", selection: $model.editingShiftMask) {
            ForEach(masks, id: \.self) { mask in
                Text(showsAdvanced ? EditorFormatting.describe(mask) : EditorFormatting.shortName(mask)).tag(mask)
            }
        }
        if showsAdvanced {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    /// The Shift layers offered: the classic four, or all eight with the advanced option. The current mask
    /// is always included, so the picker stays valid when the visualizer selected a hidden combination.
    static func shiftMasks(showsAdvanced: Bool, current: ShiftMask) -> [ShiftMask] {
        var masks = showsAdvanced ? ShiftMask.allMasks : ShiftMask.classicLayers
        if !masks.contains(current) { masks.append(current) }
        return masks
    }

    private func setShowsAdvanced(_ enabled: Bool) {
        var settings = model.settings
        guard settings.showAdvancedMultiShiftLayers != enabled else { return }
        settings.showAdvancedMultiShiftLayers = enabled
        guard model.updateSettings(settings) else { return }
        if !enabled, !ShiftMask.classicLayers.contains(model.editingShiftMask) {
            model.editingShiftMask = .base
        }
    }
}
