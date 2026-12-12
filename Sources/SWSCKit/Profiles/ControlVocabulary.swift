// Shared, pure control vocabulary for profiles, signal conditioning, and the mapping engine.
// Source of truth: `docs/profile-schema.md` (Section 2.1) and ADR-0003.
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

/// One of the 12 physical buttons of the Strategic Commander, keyed by its 1-based HID Button number.
///
/// JSON: string enum (`"button1"`...`"button6"`, `"zoomIn"`, `"zoomOut"`, `"shift1"`...`"shift3"`, `"rec"`).
/// Case order matches HID Buttons `1...12` (verified on hardware, `docs/mssc-hardware-reference.md` Section 4.1).
public enum PhysicalButton: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Sendable {
    case button1
    case button2
    case button3
    case button4
    case button5
    case button6
    case zoomIn
    case zoomOut
    case shift1
    case shift2
    case shift3
    case rec

    /// The 1-based HID Button number (`1...12`) reported in the Input Report button mask.
    public var hidButtonNumber: Int {
        switch self {
        case .button1: return 1
        case .button2: return 2
        case .button3: return 3
        case .button4: return 4
        case .button5: return 5
        case .button6: return 6
        case .zoomIn: return 7
        case .zoomOut: return 8
        case .shift1: return 9
        case .shift2: return 10
        case .shift3: return 11
        case .rec: return 12
        }
    }

    /// Creates the button for a 1-based HID Button number, or `nil` outside `1...12`.
    public init?(hidButtonNumber: Int) {
        guard let button = Self.allCases.first(where: { $0.hidButtonNumber == hidButtonNumber }) else {
            return nil
        }
        self = button
    }

    /// The bit of this button inside `InputReport.buttonMask` (`1 << (hidButtonNumber - 1)`).
    public var buttonMaskBit: UInt16 {
        UInt16(1) << UInt16(hidButtonNumber - 1)
    }

    /// Human-readable name of the physical control (e.g. `"Zoom +"`, `"Shift 2"`, `"REC"`).
    public var displayName: String {
        HardwareConstants.buttonNames[hidButtonNumber - 1]
    }

    /// The `ShiftMask` bit of a thumb `Shift` button, or `nil` for every other button.
    public var shiftMaskBit: ShiftMask? {
        switch self {
        case .shift1: return .shift1
        case .shift2: return .shift2
        case .shift3: return .shift3
        default: return nil
        }
    }

    /// `true` for the three thumb `Shift` modifier buttons.
    public var isShift: Bool { shiftMaskBit != nil }

    /// The programmable counterpart of this button, or `nil` for `Shift` modifiers.
    public var mappableButton: MappableButton? { MappableButton(self) }
}

/// One of the 9 programmable, non-modifier buttons that profiles can bind.
///
/// JSON: string enum, a subset of `PhysicalButton` (`"button1"`...`"button6"`, `"zoomIn"`, `"zoomOut"`, `"rec"`).
public enum MappableButton: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Sendable {
    case button1
    case button2
    case button3
    case button4
    case button5
    case button6
    case zoomIn
    case zoomOut
    case rec

    /// The physical button behind this programmable button.
    public var physicalButton: PhysicalButton {
        switch self {
        case .button1: return .button1
        case .button2: return .button2
        case .button3: return .button3
        case .button4: return .button4
        case .button5: return .button5
        case .button6: return .button6
        case .zoomIn: return .zoomIn
        case .zoomOut: return .zoomOut
        case .rec: return .rec
        }
    }

    /// Creates the programmable button for `physicalButton`, or `nil` for `Shift` modifiers.
    public init?(_ physicalButton: PhysicalButton) {
        switch physicalButton {
        case .button1: self = .button1
        case .button2: self = .button2
        case .button3: self = .button3
        case .button4: self = .button4
        case .button5: self = .button5
        case .button6: self = .button6
        case .zoomIn: self = .zoomIn
        case .zoomOut: self = .zoomOut
        case .rec: self = .rec
        case .shift1, .shift2, .shift3: return nil
        }
    }

    /// The 1-based HID Button number of the physical button.
    public var hidButtonNumber: Int { physicalButton.hidButtonNumber }
}

/// The position printed on the housing of the 3-position profile selector switch.
///
/// JSON: integer (`1`, `2`, `3`). Always derived from `InputReport.physicalProfilePosition`
/// (`4 - raw`); raw wire values never leave the `Protocol/` layer.
public enum ProfileSwitchPosition: Int, CaseIterable, Codable, Comparable, Hashable, Sendable {
    case position1 = 1
    case position2 = 2
    case position3 = 3

    /// Creates the position from the printed housing position (`1...3`), or `nil` otherwise.
    public init?(physicalPosition: UInt8) {
        self.init(rawValue: Int(physicalPosition))
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The set of thumb `Shift` buttons held down, as a 3-bit mask (ADR-0003).
///
/// JSON: integer `0...7`. Bit `0` = `Shift 1`, bit `1` = `Shift 2`, bit `2` = `Shift 3`.
/// The classic 4 layers are `0`, `1`, `2`, `4`; `3`, `5`, `6`, `7` are multi-shift combinations.
public struct ShiftMask: OptionSet, Codable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let shift1 = ShiftMask(rawValue: 1 << 0)
    public static let shift2 = ShiftMask(rawValue: 1 << 1)
    public static let shift3 = ShiftMask(rawValue: 1 << 2)

    /// No `Shift` button held (base layer).
    public static let base: ShiftMask = []
    /// Valid raw values.
    public static let validRawValues: ClosedRange<UInt8> = 0...7
    /// Every representable mask, `0...7`, in ascending raw order.
    public static let allMasks: [ShiftMask] = validRawValues.map { ShiftMask(rawValue: $0) }
    /// The 4 classic layers shown by default in the UI: base, `Shift 1`, `Shift 2`, `Shift 3`.
    public static let classicLayers: [ShiftMask] = [.base, .shift1, .shift2, .shift3]

    /// Creates a mask from a raw value, or `nil` outside `0...7`.
    public init?(validatingRawValue rawValue: UInt8) {
        guard Self.validRawValues.contains(rawValue) else { return nil }
        self.init(rawValue: rawValue)
    }

    /// `true` for the base layer and the three single-`Shift` layers.
    public var isClassic: Bool { rawValue == 0 || rawValue.nonzeroBitCount == 1 }

    public var description: String { String(rawValue) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(Int.self)
        guard let raw = UInt8(exactly: value), let mask = ShiftMask(validatingRawValue: raw) else {
            throw ProfileStoreError.invalidValue(
                field: ValidationPath(decoder.codingPath).description,
                value: String(value),
                expected: "0...7"
            )
        }
        self = mask
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Int(rawValue))
    }
}

/// Deterministic layer key combining a `ProfileSwitchPosition` and a `ShiftMask`.
///
/// JSON: string `"p<1..3>-s<0..7>"` (e.g. `"p1-s0"`, `"p2-s1"`, `"p1-s3"`).
public struct LayerKey: Hashable, Comparable, Sendable, Codable, CodingKeyRepresentable,
    CustomStringConvertible
{
    public var position: ProfileSwitchPosition
    public var shiftMask: ShiftMask

    public init(position: ProfileSwitchPosition, shiftMask: ShiftMask = .base) {
        self.position = position
        self.shiftMask = shiftMask
    }

    /// Parses `"p<1..3>-s<0..7>"` strictly (no whitespace, signs, or leading zeros); `nil` otherwise.
    public init?(rawValue: String) {
        let characters = Array(rawValue.utf8)
        guard characters.count == 5,
              characters[0] == UInt8(ascii: "p"),
              characters[2] == UInt8(ascii: "-"),
              characters[3] == UInt8(ascii: "s"),
              (UInt8(ascii: "1")...UInt8(ascii: "3")).contains(characters[1]),
              (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(characters[4]),
              let position = ProfileSwitchPosition(rawValue: Int(characters[1] - UInt8(ascii: "0")))
        else {
            return nil
        }
        self.init(position: position, shiftMask: ShiftMask(rawValue: characters[4] - UInt8(ascii: "0")))
    }

    /// The canonical string form, e.g. `"p1-s0"`.
    public var rawValue: String { "p\(position.rawValue)-s\(shiftMask.rawValue)" }

    /// The base layer (`ShiftMask` `0`) of the same switch position.
    public var baseLayer: LayerKey { LayerKey(position: position, shiftMask: .base) }

    /// All 24 layer keys in ascending order (`p1-s0` ... `p3-s7`).
    public static let allKeys: [LayerKey] = ProfileSwitchPosition.allCases.flatMap { position in
        ShiftMask.allMasks.map { LayerKey(position: position, shiftMask: $0) }
    }

    public var description: String { rawValue }

    public static func < (lhs: LayerKey, rhs: LayerKey) -> Bool {
        (lhs.position.rawValue, lhs.shiftMask.rawValue) < (rhs.position.rawValue, rhs.shiftMask.rawValue)
    }

    // MARK: CodingKeyRepresentable

    public var codingKey: any CodingKey { SchemaCodingKey(stringValue: rawValue) }

    public init?<T: CodingKey>(codingKey: T) {
        self.init(rawValue: codingKey.stringValue)
    }

    // MARK: Codable

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let key = LayerKey(rawValue: text) else {
            throw ProfileStoreError.invalidLayerKey(text)
        }
        self = key
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Asymmetric debounce timing for one button, in milliseconds (ADR-0003).
///
/// JSON: `{ "pressMs": Int, "releaseMs": Int }`, each in `0...150`.
public struct DebounceConfig: Codable, Hashable, Sendable {
    public var pressMs: Int
    public var releaseMs: Int

    public init(pressMs: Int, releaseMs: Int) {
        self.pressMs = pressMs
        self.releaseMs = releaseMs
    }

    /// No debouncing (default for every non-`Shift` button).
    public static let none = DebounceConfig(pressMs: 0, releaseMs: 0)
    /// Default for `Shift 1...3`: instant engagement, `30 ms` release debounce (absorbs `Shift 2` bounce).
    public static let shiftDefault = DebounceConfig(pressMs: 0, releaseMs: 30)
}

/// Response curve applied to continuous axis deflection outside the deadzone.
public enum ResponseCurve: String, CaseIterable, Codable, Hashable, Sendable {
    case linear
    case quadratic
    case cubic
}

/// A product-level LED state. Only the three firmware-accepted wire values are representable;
/// the firmware-rejected value `3` (USB STALL, `kUSBHostReturnPipeStalled`) cannot be produced.
///
/// JSON: string enum (`"off"`, `"solid"`, `"fastBlink"`).
public enum LEDMode: String, CaseIterable, Codable, Hashable, Sendable {
    case off
    case solid
    case fastBlink

    /// The raw 2-bit LED slot value (`0`, `1`, `2`) for `LEDStateReport`.
    public var wireValue: UInt8 {
        switch self {
        case .off: return 0
        case .solid: return 1
        case .fastBlink: return 2
        }
    }

    /// Creates the mode for a firmware-accepted slot value (`0...2`); `nil` for `3` or anything else.
    public init?(wireValue: UInt8) {
        switch wireValue {
        case 0: self = .off
        case 1: self = .solid
        case 2: self = .fastBlink
        default: return nil
        }
    }
}

// MARK: - InputReport helpers

extension InputReport {
    /// `true` when `button` is pressed. Prefer this over raw `button - 1` bit indexing.
    public func isPressed(_ button: PhysicalButton) -> Bool {
        buttonMask & button.buttonMaskBit != 0
    }

    /// All pressed physical buttons, in HID Button order.
    public var pressedPhysicalButtons: [PhysicalButton] {
        PhysicalButton.allCases.filter(isPressed)
    }

    /// The printed profile switch position, or `nil` for the HID Null State or an unexpected raw value.
    public var physicalProfileSwitchPosition: ProfileSwitchPosition? {
        physicalProfilePosition.flatMap(ProfileSwitchPosition.init(physicalPosition:))
    }

    /// The `Shift` buttons pressed in this report (raw, before any debouncing).
    public var shiftMask: ShiftMask {
        var mask: ShiftMask = []
        for button in [PhysicalButton.shift1, .shift2, .shift3] where isPressed(button) {
            if let bit = button.shiftMaskBit {
                mask.insert(bit)
            }
        }
        return mask
    }
}

// MARK: - Coding helpers

/// A plain string coding key used for flat JSON object keys.
struct SchemaCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}
