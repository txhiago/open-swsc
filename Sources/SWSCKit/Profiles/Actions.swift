// Keyboard/mouse primitives, button actions, and macros (schema v1).
// Source of truth: `docs/profile-schema.md` (Sections 2.3 to 2.5).

/// A keyboard modifier held together with a key.
public enum KeyModifier: String, CaseIterable, Codable, Hashable, Sendable {
    case command
    case shift
    case option
    case control
    case function
}

/// A key plus modifiers, identified by a macOS virtual key code (`CGKeyCode`).
///
/// JSON: `{ "keyCode": UInt16, "modifiers": [KeyModifier], "displayHint": String? }`.
/// Synthesis always uses `keyCode` + `modifiers`; `displayHint` is only a cached display label.
public struct KeyCombo: Codable, Hashable, Sendable {
    /// Hardware-layout-stable virtual key code (e.g. `0x00` = ANSI `A`, `0x7B` = Left Arrow).
    public var keyCode: UInt16
    public var modifiers: [KeyModifier]
    public var displayHint: String?

    public init(keyCode: UInt16, modifiers: [KeyModifier] = [], displayHint: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayHint = displayHint
    }

    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers, displayHint
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        modifiers = try container.decode([KeyModifier].self, forKey: .modifiers)
        displayHint = try container.decodeIfPresent(String.self, forKey: .displayHint)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(modifiers, forKey: .modifiers)
        try container.encode(displayHint, forKey: .displayHint)
    }
}

/// A mouse button that actions can click or hold.
public enum MouseButton: String, CaseIterable, Codable, Hashable, Sendable {
    case left
    case right
    case middle
    case button4
    case button5
}

/// The action bound to a button or discrete axis direction.
///
/// JSON: discriminated union with a flat `"type"` field (`docs/profile-schema.md` Section 2.4).
public enum Action: Codable, Hashable, Sendable {
    /// Unbound; falls back to the base layer when `Profile.fallbackToBaseLayer` is enabled.
    case none
    /// Explicitly absorbs input without falling back to the base layer.
    case disabled
    /// Holds modifiers + key while the physical control is held.
    case keyHold(KeyCombo)
    /// Sends a complete press + release tap on the press edge.
    case keyTap(KeyCombo)
    /// Holds the mouse button while the physical control is held.
    case mouseButtonHold(MouseButton)
    /// Sends a single, double, or triple click (`clickCount` `1...3`) on the press edge.
    case mouseClick(button: MouseButton, clickCount: Int)
    /// Sends one discrete scroll impulse on the press edge.
    case scrollStep(deltaX: Int, deltaY: Int)
    /// Plays the embedded macro.
    case macro(MacroDefinition)

    /// The JSON `"type"` discriminator of this action.
    public var typeName: String {
        switch self {
        case .none: return "none"
        case .disabled: return "disabled"
        case .keyHold: return "keyHold"
        case .keyTap: return "keyTap"
        case .mouseButtonHold: return "mouseButtonHold"
        case .mouseClick: return "mouseClick"
        case .scrollStep: return "scrollStep"
        case .macro: return "macro"
        }
    }

    /// `true` for `.none`, the only action that falls back to the base layer.
    public var isUnbound: Bool { self == .none }

    private enum CodingKeys: String, CodingKey {
        case type, combo, button, clickCount, deltaX, deltaY, macro
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "none": self = .none
        case "disabled": self = .disabled
        case "keyHold": self = .keyHold(try container.decode(KeyCombo.self, forKey: .combo))
        case "keyTap": self = .keyTap(try container.decode(KeyCombo.self, forKey: .combo))
        case "mouseButtonHold": self = .mouseButtonHold(try container.decode(MouseButton.self, forKey: .button))
        case "mouseClick":
            self = .mouseClick(
                button: try container.decode(MouseButton.self, forKey: .button),
                clickCount: try container.decode(Int.self, forKey: .clickCount)
            )
        case "scrollStep":
            self = .scrollStep(
                deltaX: try container.decode(Int.self, forKey: .deltaX),
                deltaY: try container.decode(Int.self, forKey: .deltaY)
            )
        case "macro": self = .macro(try container.decode(MacroDefinition.self, forKey: .macro))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown action type \"\(type)\"."
            )
        }
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeName, forKey: .type)
        switch self {
        case .none, .disabled:
            break
        case let .keyHold(combo), let .keyTap(combo):
            try container.encode(combo, forKey: .combo)
        case let .mouseButtonHold(button):
            try container.encode(button, forKey: .button)
        case let .mouseClick(button, clickCount):
            try container.encode(button, forKey: .button)
            try container.encode(clickCount, forKey: .clickCount)
        case let .scrollStep(deltaX, deltaY):
            try container.encode(deltaX, forKey: .deltaX)
            try container.encode(deltaY, forKey: .deltaY)
        case let .macro(macro):
            try container.encode(macro, forKey: .macro)
        }
    }

    /// Validates Section 4 invariants (`clickCount` `1...3`, nested macro steps).
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        switch self {
        case let .mouseClick(_, clickCount):
            try Validate.range(clickCount, ProfileSchema.clickCountRange, path.appending("clickCount"))
        case let .macro(macro):
            try macro.validate(at: path.appending("macro"))
        case .none, .disabled, .keyHold, .keyTap, .mouseButtonHold, .scrollStep:
            break
        }
    }
}

/// How a macro plays while its triggering control is held.
public enum MacroPlaybackMode: String, CaseIterable, Codable, Hashable, Sendable {
    case playOnce
    case repeatWhileHeld
    case toggleRepeat
}

/// What happens when a macro is triggered while it is still running.
public enum MacroOverlapPolicy: String, CaseIterable, Codable, Hashable, Sendable {
    case cancelPrevious
    case ignoreWhileRunning
}

/// One step of a macro.
///
/// JSON: discriminated union with a flat `"type"` field (`docs/profile-schema.md` Section 2.5).
public enum MacroStep: Codable, Hashable, Sendable {
    case keyDown(keyCode: UInt16, modifiers: [KeyModifier])
    case keyUp(keyCode: UInt16, modifiers: [KeyModifier])
    case keyTap(KeyCombo)
    /// `clickCount` must be in `1...3`.
    case mouseClick(button: MouseButton, clickCount: Int)
    /// `milliseconds` must be in `0...60_000`.
    case delay(milliseconds: Int)

    /// The JSON `"type"` discriminator of this step.
    public var typeName: String {
        switch self {
        case .keyDown: return "keyDown"
        case .keyUp: return "keyUp"
        case .keyTap: return "keyTap"
        case .mouseClick: return "mouseClick"
        case .delay: return "delay"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, keyCode, modifiers, combo, button, clickCount, milliseconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "keyDown":
            self = .keyDown(
                keyCode: try container.decode(UInt16.self, forKey: .keyCode),
                modifiers: try container.decode([KeyModifier].self, forKey: .modifiers)
            )
        case "keyUp":
            self = .keyUp(
                keyCode: try container.decode(UInt16.self, forKey: .keyCode),
                modifiers: try container.decode([KeyModifier].self, forKey: .modifiers)
            )
        case "keyTap": self = .keyTap(try container.decode(KeyCombo.self, forKey: .combo))
        case "mouseClick":
            self = .mouseClick(
                button: try container.decode(MouseButton.self, forKey: .button),
                clickCount: try container.decode(Int.self, forKey: .clickCount)
            )
        case "delay": self = .delay(milliseconds: try container.decode(Int.self, forKey: .milliseconds))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown macro step type \"\(type)\"."
            )
        }
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeName, forKey: .type)
        switch self {
        case let .keyDown(keyCode, modifiers), let .keyUp(keyCode, modifiers):
            try container.encode(keyCode, forKey: .keyCode)
            try container.encode(modifiers, forKey: .modifiers)
        case let .keyTap(combo):
            try container.encode(combo, forKey: .combo)
        case let .mouseClick(button, clickCount):
            try container.encode(button, forKey: .button)
            try container.encode(clickCount, forKey: .clickCount)
        case let .delay(milliseconds):
            try container.encode(milliseconds, forKey: .milliseconds)
        }
    }

    /// Validates Section 4 invariants (`delay` `0...60_000`, `clickCount` `1...3`).
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        switch self {
        case let .mouseClick(_, clickCount):
            try Validate.range(clickCount, ProfileSchema.clickCountRange, path.appending("clickCount"))
        case let .delay(milliseconds):
            try Validate.range(milliseconds, ProfileSchema.macroDelayMillisecondsRange, path.appending("milliseconds"))
        case .keyDown, .keyUp, .keyTap:
            break
        }
    }
}

/// A named macro, shared by UI-authored (Stage 5) and `REC`-recorded (Stage 6) macros (ADR-0001).
///
/// JSON: `{ "name", "playbackMode", "overlapPolicy", "steps" }`.
public struct MacroDefinition: Codable, Hashable, Sendable {
    public var name: String
    public var playbackMode: MacroPlaybackMode
    public var overlapPolicy: MacroOverlapPolicy
    public var steps: [MacroStep]

    public init(
        name: String,
        playbackMode: MacroPlaybackMode = .playOnce,
        overlapPolicy: MacroOverlapPolicy = .cancelPrevious,
        steps: [MacroStep] = []
    ) {
        self.name = name
        self.playbackMode = playbackMode
        self.overlapPolicy = overlapPolicy
        self.steps = steps
    }

    /// Validates every step.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        for (index, step) in steps.enumerated() {
            try step.validate(at: path.appending("steps").appending(index: index))
        }
    }
}
