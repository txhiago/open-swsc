// Profile envelope types (schema v1).
// Source of truth: `docs/profile-schema.md` (Section 2.2).

import Foundation

/// The binding of one programmable button in one layer.
///
/// JSON: `{ "label": String?, "action": Action }`.
public struct ButtonBinding: Codable, Hashable, Sendable {
    /// Optional short label shown on the controller visualizer.
    public var label: String?
    public var action: Action

    public init(label: String? = nil, action: Action) {
        self.label = label
        self.action = action
    }

    private enum CodingKeys: String, CodingKey {
        case label, action
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = try container.decodeIfPresent(String.self, forKey: .label)
        action = try container.decode(Action.self, forKey: .action)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(label, forKey: .label)
        try container.encode(action, forKey: .action)
    }

    /// Validates the bound action.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try action.validate(at: path.appending("action"))
    }
}

/// One layer (switch position + `ShiftMask`) of a profile.
///
/// JSON: `{ "buttons": { "<MappableButton>": ButtonBinding }, "axesOverride": AxisConfig? }`.
public struct Layer: Codable, Hashable, Sendable {
    /// Sparse map of button bindings; missing buttons are unbound.
    public var buttons: [MappableButton: ButtonBinding]
    /// Optional per-layer axis override; `nil` inherits `Profile.defaultAxes`.
    public var axesOverride: AxisConfig?

    public init(buttons: [MappableButton: ButtonBinding] = [:], axesOverride: AxisConfig? = nil) {
        self.buttons = buttons
        self.axesOverride = axesOverride
    }

    private enum CodingKeys: String, CodingKey {
        case buttons, axesOverride
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawButtons = try container.decode([String: ButtonBinding].self, forKey: .buttons)
        var buttons: [MappableButton: ButtonBinding] = [:]
        for (name, binding) in rawButtons {
            guard let button = MappableButton(rawValue: name) else {
                throw ProfileStoreError.unknownButton(name)
            }
            buttons[button] = binding
        }
        self.buttons = buttons
        axesOverride = try container.decodeIfPresent(AxisConfig.self, forKey: .axesOverride)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(buttons, forKey: .buttons)
        try container.encode(axesOverride, forKey: .axesOverride)
    }

    /// Validates every binding and the axis override.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        for button in MappableButton.allCases {
            if let binding = buttons[button] {
                try binding.validate(at: path.appending("buttons").appending(button.rawValue))
            }
        }
        try axesOverride?.validate(at: path.appending("axesOverride"))
    }
}

/// A complete controller profile, stored as `profiles/<uuid>.json`.
public struct Profile: Codable, Hashable, Sendable, Identifiable {
    /// Must equal `ProfileSchema.currentVersion`.
    public var schemaVersion: Int
    public var id: UUID
    /// Display name; trimmed and non-empty once normalized.
    public var name: String
    /// macOS bundle identifiers that auto-activate this profile; lowercased and deduplicated once normalized.
    public var associatedBundleIDs: [String]
    /// When `true`, an unbound control (`.none` or missing) on a shifted layer falls back to `p<N>-s0`.
    public var fallbackToBaseLayer: Bool
    /// Per-profile tuning; `nil` inherits `AppSettings.globalTuning`.
    public var tuningOverride: HardwareTuning?
    /// Profile-wide default axis configuration.
    public var defaultAxes: AxisConfig
    /// Sparse map of configured layers.
    public var layers: [LayerKey: Layer]

    /// Creates a profile. `name` and `associatedBundleIDs` are normalized (see `normalized()`).
    public init(
        schemaVersion: Int = ProfileSchema.currentVersion,
        id: UUID = UUID(),
        name: String,
        associatedBundleIDs: [String] = [],
        fallbackToBaseLayer: Bool = true,
        tuningOverride: HardwareTuning? = nil,
        defaultAxes: AxisConfig = .disabled,
        layers: [LayerKey: Layer] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = Self.normalizedName(name)
        self.associatedBundleIDs = Self.normalizedBundleIDs(associatedBundleIDs)
        self.fallbackToBaseLayer = fallbackToBaseLayer
        self.tuningOverride = tuningOverride
        self.defaultAxes = defaultAxes
        self.layers = layers
    }

    /// The tuning in effect for this profile.
    public func effectiveTuning(global: HardwareTuning) -> HardwareTuning {
        tuningOverride ?? global
    }

    /// The axis configuration in effect for `key` (`axesOverride`, else `defaultAxes`).
    public func effectiveAxes(for key: LayerKey) -> AxisConfig {
        layers[key]?.axesOverride ?? defaultAxes
    }

    // MARK: Normalization

    /// A copy with a trimmed `name` and lowercased, trimmed, deduplicated `associatedBundleIDs`
    /// (first occurrence order kept, empty entries dropped).
    public func normalized() -> Profile {
        var copy = self
        copy.name = Self.normalizedName(name)
        copy.associatedBundleIDs = Self.normalizedBundleIDs(associatedBundleIDs)
        return copy
    }

    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizedBundleIDs(_ bundleIDs: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for bundleID in bundleIDs {
            let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalized.isEmpty, seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    // MARK: Validation

    /// Validates every Section 4 invariant. Call on a `normalized()` profile; an untrimmed name
    /// or non-normalized bundle IDs are reported as errors.
    public func validate() throws(ProfileStoreError) {
        let path = ValidationPath()
        try ProfileSchema.checkVersion(schemaVersion)
        guard !Self.normalizedName(name).isEmpty else { throw .emptyProfileName }
        guard name == Self.normalizedName(name) else {
            throw .invalidValue(field: "name", value: name, expected: "a trimmed name")
        }
        guard associatedBundleIDs == Self.normalizedBundleIDs(associatedBundleIDs) else {
            throw .invalidValue(
                field: "associatedBundleIDs",
                value: associatedBundleIDs.description,
                expected: "lowercased, trimmed, deduplicated bundle IDs"
            )
        }
        try tuningOverride?.validate(at: path.appending("tuningOverride"))
        try defaultAxes.validate(at: path.appending("defaultAxes"))
        for key in layers.keys.sorted() {
            try layers[key]?.validate(at: path.appending("layers").appending(key.rawValue))
        }
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, associatedBundleIDs, fallbackToBaseLayer, tuningOverride, defaultAxes, layers
    }

    /// Decodes and normalizes a profile. Rejects unsupported schema versions before decoding
    /// anything else, then enforces every Section 4 invariant.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        try ProfileSchema.checkVersion(schemaVersion)
        id = try container.decode(UUID.self, forKey: .id)
        name = Self.normalizedName(try container.decode(String.self, forKey: .name))
        associatedBundleIDs = Self.normalizedBundleIDs(
            try container.decode([String].self, forKey: .associatedBundleIDs))
        fallbackToBaseLayer = try container.decode(Bool.self, forKey: .fallbackToBaseLayer)
        tuningOverride = try container.decodeIfPresent(HardwareTuning.self, forKey: .tuningOverride)
        defaultAxes = try container.decode(AxisConfig.self, forKey: .defaultAxes)
        let rawLayers = try container.decode([String: Layer].self, forKey: .layers)
        var layers: [LayerKey: Layer] = [:]
        for (rawKey, layer) in rawLayers {
            guard let key = LayerKey(rawValue: rawKey) else {
                throw ProfileStoreError.invalidLayerKey(rawKey)
            }
            layers[key] = layer
        }
        self.layers = layers
        try validate()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(associatedBundleIDs, forKey: .associatedBundleIDs)
        try container.encode(fallbackToBaseLayer, forKey: .fallbackToBaseLayer)
        try container.encode(tuningOverride, forKey: .tuningOverride)
        try container.encode(defaultAxes, forKey: .defaultAxes)
        try container.encode(layers, forKey: .layers)
    }
}

/// In-memory aggregate of all profiles and the global settings, managed by `ProfileStore`.
public struct ProfileCollection: Hashable, Sendable {
    /// Profiles sorted by name (case-insensitive), then ID.
    public var profiles: [Profile]
    public var settings: AppSettings

    public init(profiles: [Profile] = [], settings: AppSettings = .default) {
        self.profiles = profiles
        self.settings = settings
    }

    /// The profile with `id`, if any.
    public func profile(withID id: UUID) -> Profile? {
        profiles.first { $0.id == id }
    }

    /// The profile referenced by `settings.defaultProfileID`, if it exists.
    public var defaultProfile: Profile? {
        settings.defaultProfileID.flatMap(profile(withID:))
    }
}
