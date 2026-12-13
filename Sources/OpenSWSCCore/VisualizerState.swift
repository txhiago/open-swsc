// The value state behind the controller visualizer: live input from `RuntimeSnapshot` plus the bindings,
// axis modes, tuning, and LED preview of the edited profile and layer. Pure values, so the schematic and
// its previews render without `AppModel`, the runtime, the profile store, or the USB device.

import Foundation
import SWSCKit
import SWSCRuntime

/// Everything the schematic draws, computed once per render from `AppModel` (or synthetic preview data).
public struct VisualizerState: Equatable {
    /// Where the LED states shown on the schematic come from.
    public enum LEDSource: Equatable {
        /// The controller's LEDs (`appliedLEDs`, else `desiredLEDs`).
        case live
        /// `LEDPolicyEvaluator` applied to the edited profile and layer (no controller attached).
        case preview
    }

    /// The live runtime state.
    public let snapshot: RuntimeSnapshot
    /// The edited profile's name, or `nil` when no profile exists.
    public let profileName: String?
    /// `true` when the edited profile is the one the runtime is using.
    public let isEditingActiveProfile: Bool
    /// The layer whose bindings the schematic shows.
    public let editingLayer: LayerKey
    /// `true` while the edited switch position follows the physical switch.
    public let followsHardwareSwitch: Bool
    /// The control focused in the visualizer and the editor.
    public let selectedControl: EditableControl
    /// The binding of every mappable button in `editingLayer`.
    public let bindings: [MappableButton: BindingSummary]
    /// The axis configuration in effect for `editingLayer` (honors `fallbackToBaseLayer`).
    public let axes: AxisConfig
    /// The tuning in effect for the edited profile.
    public let tuning: HardwareTuning
    /// The mode of all 7 LED slots (index = slot; `0...5` amber buttons, `6` red `REC`).
    public let ledModes: [LEDMode]
    public let ledSource: LEDSource
    /// The `fastBlink` cadence.
    public let blinkCadence: BlinkCadence

    public init(
        snapshot: RuntimeSnapshot,
        profile: Profile?,
        settings: AppSettings,
        editingLayer: LayerKey,
        followsHardwareSwitch: Bool,
        selectedControl: EditableControl
    ) {
        self.snapshot = snapshot
        self.profileName = profile?.name
        self.isEditingActiveProfile = profile?.id == snapshot.activeProfile?.id
        self.editingLayer = editingLayer
        self.followsHardwareSwitch = followsHardwareSwitch
        self.selectedControl = selectedControl
        self.bindings = Dictionary(
            uniqueKeysWithValues: MappableButton.allCases.map { button in
                if button == .rec, settings.recButtonMode == .macroRecorder {
                    return (button, BindingSummary(text: "Macro Recorder", source: .own))
                }
                return (button, BindingSummary.resolve(button, in: editingLayer, profile: profile))
            })
        self.axes = profile.map { LayerResolver.axes(for: editingLayer, profile: $0) } ?? .disabled
        self.tuning = profile?.effectiveTuning(global: settings.globalTuning) ?? settings.globalTuning

        if snapshot.isConnected {
            let report = snapshot.appliedLEDs ?? snapshot.desiredLEDs
            self.ledModes = report.slotValues.map { LEDMode(wireValue: $0) ?? .off }
            self.ledSource = .live
            self.blinkCadence = BlinkCadence(snapshot.appliedBlinkTiming ?? snapshot.desiredBlinkTiming)
        } else {
            self.ledModes = LEDPolicyEvaluator(settings: settings.ledSettings).modes(
                profile: profile,
                layer: editingLayer,
                isPaused: snapshot.isPaused
            )
            self.ledSource = .preview
            self.blinkCadence = BlinkCadence(settings.ledSettings.blinkTimingReport)
        }
    }

    // MARK: Derived

    public var isConnected: Bool { snapshot.isConnected }

    /// `true` when a controller is attached and the editor shows another profile or layer than the live one.
    public var editingDiffersFromLive: Bool {
        isConnected && (!isEditingActiveProfile || editingLayer != snapshot.activeLayer)
    }

    public func binding(of button: MappableButton) -> BindingSummary {
        bindings[button] ?? BindingSummary(text: "Unbound", source: .unbound)
    }

    /// The LED mode of a button with an LED (`Button 1...6`, `REC`), else `nil`.
    public func ledMode(of button: MappableButton) -> LEDMode? {
        let slot: Int? = button == .rec ? HardwareConstants.recLEDSlot : LEDPolicyEvaluator.slot(for: button)
        guard let slot, ledModes.indices.contains(slot) else { return nil }
        return ledModes[slot]
    }

    public func isPressed(_ button: PhysicalButton) -> Bool {
        snapshot.pressedButtons.contains(button)
    }

    public func isSelected(_ control: EditableControl) -> Bool {
        selectedControl == control
    }

    public var isPuckXYDeflected: Bool { snapshot.rawPuck.x != 0 || snapshot.rawPuck.y != 0 }
    public var isPuckRzDeflected: Bool { snapshot.rawPuck.rz != 0 }
}

// MARK: - LED blink cadence

/// The hardware `fastBlink` cadence (Feature Report ID `2`, ~13.6 ms per unit).
public struct BlinkCadence: Equatable {
    public let onSeconds: Double
    public let offSeconds: Double

    public init(onSeconds: Double, offSeconds: Double) {
        self.onSeconds = max(onSeconds, 0.02)
        self.offSeconds = max(offSeconds, 0.02)
    }

    public init(_ report: BlinkTimingReport) {
        self.init(
            onSeconds: report.approximateOnMilliseconds / 1000,
            offSeconds: report.approximateOffMilliseconds / 1000
        )
    }

    /// The lamp brightness (`0...1`) at `date`, with short soft edges. Every LED shares the same clock, so
    /// blinking LEDs stay in phase like on the device.
    public func intensity(at date: Date) -> Double {
        let cycle = onSeconds + offSeconds
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        guard phase < onSeconds else { return 0 }
        let ramp = min(0.05, onSeconds / 2)
        return min(1, min(phase, onSeconds - phase) / ramp)
    }

    public var accessibilityDescription: String {
        "\(Int((onSeconds * 1000).rounded())) ms on, \(Int((offSeconds * 1000).rounded())) ms off"
    }
}

// MARK: - Button binding summaries

/// Where a button's binding in the edited layer comes from.
public enum BindingSource: Equatable {
    /// Bound in the edited layer itself.
    case own
    /// Unbound in this shifted layer and inherited from the same switch position's base layer.
    case baseFallback
    /// Explicitly disabled (in this layer, or inherited from the base layer).
    case disabled
    /// No action.
    case unbound
}

/// A short, display-ready description of one button's binding in one layer.
public struct BindingSummary: Equatable {
    public let text: String
    public let source: BindingSource

    public init(text: String, source: BindingSource) {
        self.text = text
        self.source = source
    }

    public var accessibilityDescription: String {
        switch source {
        case .own: return "Bound to \(text)"
        case .baseFallback: return "Uses the base layer: \(text)"
        case .disabled: return text
        case .unbound: return "Unbound"
        }
    }

    /// The binding of `button` in `layer`, resolved like the mapping engine (`LayerResolver`).
    public static func resolve(_ button: MappableButton, in layer: LayerKey, profile: Profile?) -> BindingSummary {
        guard let profile else { return BindingSummary(text: "No profile", source: .unbound) }
        let own = profile.layers[layer]?.buttons[button]
        switch own?.action ?? .none {
        case .disabled:
            return BindingSummary(text: label(of: own) ?? "Disabled", source: .disabled)
        case .none:
            break
        case let action:
            return BindingSummary(text: label(of: own) ?? ActionSummary.text(for: action), source: .own)
        }

        // Unbound here: the engine falls back to the base layer of a shifted layer.
        switch LayerResolver.action(for: button, in: layer, profile: profile) {
        case .none:
            return BindingSummary(text: "Unbound", source: .unbound)
        case .disabled:
            return BindingSummary(text: "Disabled in base layer", source: .disabled)
        case let inherited:
            let base = profile.layers[layer.baseLayer]?.buttons[button]
            return BindingSummary(text: label(of: base) ?? ActionSummary.text(for: inherited), source: .baseFallback)
        }
    }

    private static func label(of binding: ButtonBinding?) -> String? {
        guard let label = binding?.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            return nil
        }
        return label
    }
}

// MARK: - Action and axis descriptions

/// Compact, human-readable descriptions of actions and axis modes for the schematic.
public enum ActionSummary {
    public static func text(for action: Action) -> String {
        switch action {
        case .none:
            return "Unbound"
        case .disabled:
            return "Disabled"
        case let .keyTap(combo):
            return text(for: combo)
        case let .keyHold(combo):
            return "Hold \(text(for: combo))"
        case let .mouseButtonHold(button):
            return "Hold \(name(of: button)) Mouse"
        case let .mouseClick(button, clickCount):
            switch clickCount {
            case ...1: return "\(name(of: button)) Click"
            case 2: return "Double \(name(of: button)) Click"
            default: return "\(name(of: button)) Click ×\(clickCount)"
            }
        case let .scrollStep(deltaX, deltaY):
            return "Scroll \(deltaX), \(deltaY)"
        case let .macro(macro):
            let name = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Macro" : "Macro: \(name)"
        }
    }

    /// `displayHint` when present, else modifier symbols (`⌃⌥⇧⌘`) and the key name.
    public static func text(for combo: KeyCombo) -> String {
        if let hint = combo.displayHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return hint
        }
        let order: [KeyModifier] = [.function, .control, .option, .shift, .command]
        let symbols = order.filter(combo.modifiers.contains).map(symbol(of:)).joined()
        return symbols + keyName(combo.keyCode)
    }

    public static func symbol(of modifier: KeyModifier) -> String {
        switch modifier {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        case .function: return "fn "
        }
    }

    public static func name(of button: MouseButton) -> String {
        switch button {
        case .left: return "Left"
        case .right: return "Right"
        case .middle: return "Middle"
        case .button4: return "Button 4"
        case .button5: return "Button 5"
        }
    }

    /// The printed name of a macOS virtual key code (ANSI layout), else `"Key <code>"`.
    public static func keyName(_ keyCode: UInt16) -> String {
        keyNames[keyCode] ?? "Key \(keyCode)"
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    public static func modeName(of binding: PuckXYBinding) -> String {
        switch binding {
        case .disabled: return "Off"
        case .discreteDirections: return "Directions"
        case .continuousScroll: return "Scroll"
        case .continuousMouse: return "Pointer"
        }
    }

    public static func modeName(of binding: TwistBinding) -> String {
        switch binding {
        case .disabled: return "Off"
        case .discreteDirections: return "Directions"
        case .continuousScroll: return "Scroll"
        }
    }

    public static func describe(_ mode: LEDMode) -> String {
        switch mode {
        case .off: return "off"
        case .solid: return "on"
        case .fastBlink: return "blinking"
        }
    }

    /// `"Base"`, `"Shift 1"`, or `"Shift 1 + Shift 3"`.
    public static func describe(_ mask: ShiftMask) -> String {
        let names = [(ShiftMask.shift1, "Shift 1"), (.shift2, "Shift 2"), (.shift3, "Shift 3")]
            .filter { mask.contains($0.0) }
            .map(\.1)
        return names.isEmpty ? "Base" : names.joined(separator: " + ")
    }

    /// `"Switch 2 · Shift 1"`.
    public static func describe(_ layer: LayerKey) -> String {
        "Switch \(layer.position.rawValue) · \(describe(layer.shiftMask))"
    }
}
