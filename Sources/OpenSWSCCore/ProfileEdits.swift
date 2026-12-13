// Pure profile mutations used by the editor. Every function returns a new `Profile` and keeps the JSON
// sparse: an unbound button without a label is removed, and a layer with no buttons and no axis override
// is removed from `Profile.layers`.

import Foundation
import SWSCKit

public enum ProfileEdits {
    // MARK: Button bindings

    /// The binding stored in `layer` itself (no fallback).
    public static func ownBinding(of button: MappableButton, in layer: LayerKey, profile: Profile) -> ButtonBinding? {
        profile.layers[layer]?.buttons[button]
    }

    /// The active Base-layer action `button` inherits in `layer`, or `nil` when it does not inherit an active
    /// action: the layer is Base, fallback is off, the button has its own action (including `.disabled`), or
    /// Base is unbound / `.disabled`.
    public static func inheritedAction(of button: MappableButton, in layer: LayerKey, profile: Profile) -> Action? {
        guard layer.shiftMask != .base, profile.fallbackToBaseLayer else { return nil }
        let own = ownBinding(of: button, in: layer, profile: profile)?.action ?? .none
        guard own == .none else { return nil }
        let base = profile.layers[layer.baseLayer]?.buttons[button]?.action ?? .none
        return (base == .none || base == .disabled) ? nil : base
    }

    /// `true` when `button` is unbound in a shifted layer with fallback on and the Base layer explicitly
    /// sets it to `.disabled`.
    public static func inheritsBaseDisabled(of button: MappableButton, in layer: LayerKey, profile: Profile) -> Bool {
        guard layer.shiftMask != .base, profile.fallbackToBaseLayer else { return false }
        let own = ownBinding(of: button, in: layer, profile: profile)?.action ?? .none
        guard own == .none else { return false }
        return profile.layers[layer.baseLayer]?.buttons[button]?.action == .disabled
    }

    /// How many buttons of `layer` currently use a Base-layer binding.
    public static func inheritedButtonCount(in layer: LayerKey, profile: Profile) -> Int {
        MappableButton.allCases.filter { inheritedAction(of: $0, in: layer, profile: profile) != nil }.count
    }

    /// `label` trimmed, or `nil` when empty or whitespace only.
    public static func normalizedLabel(_ label: String?) -> String? {
        guard let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Stores `binding` for `button` in `layer`. A `nil` binding, or `.none` without a label, removes the
    /// entry (and the layer when it becomes empty). `.disabled` is always stored, so it blocks fallback.
    public static func setting(
        _ binding: ButtonBinding?,
        for button: MappableButton,
        in layer: LayerKey,
        of profile: Profile
    ) -> Profile {
        var copy = profile
        var layerValue = copy.layers[layer] ?? Layer()
        if var binding {
            binding.label = normalizedLabel(binding.label)
            if binding.action == .none, binding.label == nil {
                layerValue.buttons[button] = nil
            } else {
                layerValue.buttons[button] = binding
            }
        } else {
            layerValue.buttons[button] = nil
        }
        copy.layers[layer] = layerValue
        return pruned(copy, layer: layer)
    }

    /// Removes `layer` when it has no buttons and no axis override.
    public static func pruned(_ profile: Profile, layer: LayerKey) -> Profile {
        var copy = profile
        if let value = copy.layers[layer], value.buttons.isEmpty, value.axesOverride == nil {
            copy.layers[layer] = nil
        }
        return copy
    }

    // MARK: Axes

    /// `true` when `layer` has its own axis override.
    public static func hasAxesOverride(in layer: LayerKey, profile: Profile) -> Bool {
        profile.layers[layer]?.axesOverride != nil
    }

    /// Turns the layer's axis override on (seeded with the axes the layer uses now, so nothing changes until
    /// the user edits it) or off (the layer inherits again, and an empty layer is removed).
    public static func settingAxesOverride(_ enabled: Bool, in layer: LayerKey, of profile: Profile) -> Profile {
        var copy = profile
        var layerValue = copy.layers[layer] ?? Layer()
        if enabled {
            guard layerValue.axesOverride == nil else { return profile }
            layerValue.axesOverride = LayerResolver.axes(for: layer, profile: profile)
        } else {
            layerValue.axesOverride = nil
        }
        copy.layers[layer] = layerValue
        return pruned(copy, layer: layer)
    }

    /// The axis configuration the editor shows for `layer`: its override, else the profile default.
    public static func editedAxes(in layer: LayerKey, profile: Profile) -> AxisConfig {
        profile.layers[layer]?.axesOverride ?? profile.defaultAxes
    }

    /// Writes `config` to the layer's override when it has one, else to `Profile.defaultAxes`.
    public static func settingEditedAxes(_ config: AxisConfig, in layer: LayerKey, of profile: Profile) -> Profile {
        var copy = profile
        if copy.layers[layer]?.axesOverride != nil {
            copy.layers[layer]?.axesOverride = config
        } else {
            copy.defaultAxes = config
        }
        return copy
    }

    /// `true` when `layer` has no override but uses its Base layer's override (fallback), so editing the
    /// profile default does not change it.
    public static func inheritsBaseAxesOverride(in layer: LayerKey, profile: Profile) -> Bool {
        !hasAxesOverride(in: layer, profile: profile)
            && layer.shiftMask != .base
            && profile.fallbackToBaseLayer
            && profile.layers[layer.baseLayer]?.axesOverride != nil
    }

    // MARK: App associations

    /// Adds bundle IDs (normalized: trimmed, lowercased, deduplicated).
    public static func addingBundleIDs(_ bundleIDs: [String], to profile: Profile) -> Profile {
        var copy = profile
        copy.associatedBundleIDs += bundleIDs
        return copy.normalized()
    }

    public static func removingBundleID(_ bundleID: String, from profile: Profile) -> Profile {
        var copy = profile
        copy.associatedBundleIDs.removeAll { $0 == bundleID }
        return copy.normalized()
    }

    /// A bundle ID typed by the user, normalized, or `nil` when it is empty or contains whitespace.
    public static func normalizedBundleID(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return trimmed
    }

    // MARK: Files

    /// A safe export file name derived from a profile name (`"RTS: Generic"` -> `"RTS- Generic.json"`).
    public static func exportFileName(for name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.controlCharacters).union(.newlines)
        let cleaned = name.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return (cleaned.isEmpty ? "Profile" : String(cleaned.prefix(120))) + ".json"
    }
}
