// Display names for keys, modifiers, actions, macro steps, and layers, used by the profile editor.

import Foundation
import SWSCKit

public enum EditorFormatting {
    // MARK: Keys

    /// Modifiers in macOS display order (`fn ⌃ ⌥ ⇧ ⌘`).
    public static let modifierDisplayOrder: [KeyModifier] = [.function, .control, .option, .shift, .command]

    public static func symbol(of modifier: KeyModifier) -> String {
        switch modifier {
        case .function: return "fn"
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }

    public static func name(of modifier: KeyModifier) -> String {
        switch modifier {
        case .function: return "Function"
        case .control: return "Control"
        case .option: return "Option"
        case .shift: return "Shift"
        case .command: return "Command"
        }
    }

    /// The printed name of a macOS virtual key code on an ANSI layout, else `"Key <code>"`.
    public static func keyName(_ keyCode: UInt16) -> String {
        keyNames[keyCode] ?? "Key \(keyCode)"
    }

    /// A readable shortcut such as `"⌃⇧A"` or `"fn F5"`, generated from `keyCode` + `modifiers`.
    public static func displayHint(keyCode: UInt16, modifiers: [KeyModifier]) -> String {
        let symbols = modifierDisplayOrder.filter(modifiers.contains).map(symbol(of:))
        let hasFunction = modifiers.contains(.function)
        let prefix = symbols.joined()
        let key = keyName(keyCode)
        return hasFunction ? prefix.replacingOccurrences(of: "fn", with: "fn ") + key : prefix + key
    }

    /// A combo with a fresh `displayHint` and modifiers in canonical order.
    public static func combo(keyCode: UInt16, modifiers: [KeyModifier]) -> KeyCombo {
        let ordered = KeyModifier.allCases.filter(modifiers.contains)
        return KeyCombo(
            keyCode: keyCode, modifiers: ordered, displayHint: displayHint(keyCode: keyCode, modifiers: ordered))
    }

    /// The combo's `displayHint`, else a generated one.
    public static func text(for combo: KeyCombo) -> String {
        if let hint = combo.displayHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return hint
        }
        return displayHint(keyCode: combo.keyCode, modifiers: combo.modifiers)
    }

    /// Keys for which macOS sets the Function flag on its own (arrows, F1...F20, navigation keys), so a
    /// recorded `.function` modifier on them does not mean the user held `fn`.
    public static let implicitFunctionKeyCodes: Set<UInt16> = [
        123, 124, 125, 126,  // arrows
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,  // F1...F12
        105, 107, 113, 106, 64, 79, 80, 90,  // F13...F20
        115, 119, 116, 121, 117, 114,  // Home, End, Page Up, Page Down, Forward Delete, Help
    ]

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 10: "§", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 36: "Return", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`", 51: "Delete", 53: "Esc",
        54: "Right Command", 55: "Command", 56: "Shift", 57: "Caps Lock", 58: "Option", 59: "Control",
        60: "Right Shift", 61: "Right Option", 62: "Right Control", 63: "Function",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 71: "Keypad Clear", 75: "Keypad /", 76: "Enter",
        78: "Keypad -", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3",
        86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    // MARK: Actions

    public static func name(of button: MouseButton) -> String {
        switch button {
        case .left: return "Left"
        case .right: return "Right"
        case .middle: return "Middle"
        case .button4: return "Button 4"
        case .button5: return "Button 5"
        }
    }

    public static func clickName(_ count: Int) -> String {
        switch count {
        case ...1: return "Single"
        case 2: return "Double"
        default: return "Triple"
        }
    }

    /// A one-line summary such as `"Tap ⌘S"`, `"Double Left Click"`, or `"Macro: Build Order"`.
    public static func text(for action: Action) -> String {
        switch action {
        case .none: return "Unbound"
        case .disabled: return "Disabled"
        case let .keyTap(combo): return "Tap \(text(for: combo))"
        case let .keyHold(combo): return "Hold \(text(for: combo))"
        case let .mouseButtonHold(button): return "Hold \(name(of: button)) Mouse Button"
        case let .mouseClick(button, count): return "\(clickName(count)) \(name(of: button)) Click"
        case let .scrollStep(deltaX, deltaY): return "Scroll X \(deltaX), Y \(deltaY)"
        case let .macro(macro):
            let name = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Macro" : "Macro: \(name)"
        }
    }

    public static func text(for step: MacroStep) -> String {
        switch step {
        case let .keyTap(combo): return "Tap \(text(for: combo))"
        case let .keyDown(keyCode, modifiers): return "Press \(displayHint(keyCode: keyCode, modifiers: modifiers))"
        case let .keyUp(keyCode, modifiers): return "Release \(displayHint(keyCode: keyCode, modifiers: modifiers))"
        case let .mouseClick(button, count): return "\(clickName(count)) \(name(of: button)) Click"
        case let .delay(milliseconds): return "Wait \(milliseconds) ms"
        }
    }

    // MARK: Layers

    /// `"Base"` or the pressed `Shift` buttons (`"Shift 1 + Shift 3"`).
    public static func describe(_ mask: ShiftMask) -> String {
        guard mask != .base else { return "Base" }
        return [(ShiftMask.shift1, "Shift 1"), (.shift2, "Shift 2"), (.shift3, "Shift 3")]
            .filter { mask.contains($0.0) }
            .map(\.1)
            .joined(separator: " + ")
    }

    /// A compact name for segmented pickers (`"Base"`, `"Shift 1"`, `"1+2"`).
    public static func shortName(_ mask: ShiftMask) -> String {
        guard mask != .base else { return "Base" }
        let bits = [(ShiftMask.shift1, "1"), (.shift2, "2"), (.shift3, "3")].filter { mask.contains($0.0) }.map(\.1)
        return bits.count == 1 ? "Shift \(bits[0])" : bits.joined(separator: "+")
    }

    /// `"Switch 2 · Shift 1"`.
    public static func describe(_ layer: LayerKey) -> String {
        "Switch \(layer.position.rawValue) · \(describe(layer.shiftMask))"
    }
}
