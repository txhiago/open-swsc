// `EditorFormatting`: key, modifier, action, macro step, and layer names shown by the profile editor.

import Foundation
import OpenSWSCCore
import SWSCKit
import Testing

@Suite("EditorFormatting: keys and modifiers")
struct EditorFormattingKeyTests {
    @Test("Modifiers have a display order, symbols, and names")
    func modifiers() {
        let order = EditorFormatting.modifierDisplayOrder
        #expect(order == [.function, .control, .option, .shift, .command])
        #expect(Set(order) == Set(KeyModifier.allCases))
        #expect(order.map(EditorFormatting.symbol(of:)) == ["fn", "⌃", "⌥", "⇧", "⌘"])
        #expect(order.map { EditorFormatting.name(of: $0) } == ["Function", "Control", "Option", "Shift", "Command"])
    }

    @Test("ANSI letters, digits, and punctuation")
    func ansiKeys() {
        let cases: [(UInt16, String)] = [
            (0, "A"), (1, "S"), (6, "Z"), (10, "§"), (11, "B"), (12, "Q"), (16, "Y"), (18, "1"), (22, "6"),
            (23, "5"), (29, "0"), (24, "="), (27, "-"), (30, "]"), (33, "["), (39, "'"), (41, ";"), (42, "\\"),
            (43, ","), (44, "/"), (47, "."), (50, "`"),
        ]
        for (code, expected) in cases {
            #expect(EditorFormatting.keyName(code) == expected)
        }
    }

    @Test("Editing keys and modifier key codes 54...63")
    func editingAndModifierKeys() {
        let cases: [(UInt16, String)] = [
            (36, "Return"), (48, "Tab"), (49, "Space"), (51, "Delete"), (53, "Esc"),
            (54, "Right Command"), (55, "Command"), (56, "Shift"), (57, "Caps Lock"), (58, "Option"),
            (59, "Control"), (60, "Right Shift"), (61, "Right Option"), (62, "Right Control"), (63, "Function"),
        ]
        for (code, expected) in cases {
            #expect(EditorFormatting.keyName(code) == expected)
        }
    }

    @Test("Keypad keys")
    func keypadKeys() {
        let cases: [(UInt16, String)] = [
            (65, "Keypad ."), (67, "Keypad *"), (69, "Keypad +"), (71, "Keypad Clear"), (75, "Keypad /"),
            (76, "Enter"), (78, "Keypad -"), (81, "Keypad ="), (82, "Keypad 0"), (83, "Keypad 1"),
            (84, "Keypad 2"), (85, "Keypad 3"), (86, "Keypad 4"), (87, "Keypad 5"), (88, "Keypad 6"),
            (89, "Keypad 7"), (91, "Keypad 8"), (92, "Keypad 9"),
        ]
        for (code, expected) in cases {
            #expect(EditorFormatting.keyName(code) == expected)
        }
    }

    @Test("F1...F20, navigation keys, arrows, and the fallback")
    func functionNavigationAndFallback() {
        let fKeys: [UInt16] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        ]
        #expect(fKeys.map(EditorFormatting.keyName) == (1...20).map { "F\($0)" })

        let cases: [(UInt16, String)] = [
            (114, "Help"), (115, "Home"), (116, "Page Up"), (117, "Forward Delete"), (119, "End"),
            (121, "Page Down"), (123, "←"), (124, "→"), (125, "↓"), (126, "↑"),
            (52, "Key 52"), (66, "Key 66"), (127, "Key 127"), (65_535, "Key 65535"),
        ]
        for (code, expected) in cases {
            #expect(EditorFormatting.keyName(code) == expected)
        }
    }

    @Test("Display hints use fn ⌃⌥⇧⌘ order and put a space after fn")
    func displayHints() {
        #expect(EditorFormatting.displayHint(keyCode: 0, modifiers: []) == "A")
        #expect(EditorFormatting.displayHint(keyCode: 0, modifiers: [.shift, .control]) == "⌃⇧A")
        #expect(EditorFormatting.displayHint(keyCode: 96, modifiers: [.function]) == "fn F5")
        #expect(
            EditorFormatting.displayHint(keyCode: 1, modifiers: [.command, .shift, .option, .control, .function])
                == "fn ⌃⌥⇧⌘S"
        )
    }

    @Test("combo orders modifiers canonically and fills a fresh display hint")
    func combo() {
        let combo = EditorFormatting.combo(keyCode: 0, modifiers: [.function, .control, .shift, .command, .shift])
        #expect(combo.keyCode == 0)
        #expect(combo.modifiers == [.command, .shift, .control, .function])
        #expect(combo.displayHint == "fn ⌃⇧⌘A")
        #expect(EditorFormatting.combo(keyCode: 49, modifiers: []) == KeyCombo(keyCode: 49, displayHint: "Space"))
    }

    @Test("text(for:) prefers a non-blank display hint")
    func comboText() {
        #expect(
            EditorFormatting.text(for: KeyCombo(keyCode: 8, modifiers: [.command], displayHint: " Copy ")) == "Copy")
        #expect(EditorFormatting.text(for: KeyCombo(keyCode: 8, modifiers: [.command], displayHint: "  ")) == "⌘C")
        #expect(EditorFormatting.text(for: KeyCombo(keyCode: 8, modifiers: [.option])) == "⌥C")
    }

    @Test("Implicit Function keys are the arrows, F1...F20, and navigation keys")
    func implicitFunctionKeys() {
        let codes = EditorFormatting.implicitFunctionKeyCodes
        #expect(codes.count == 30)
        #expect(codes.isSuperset(of: [123, 124, 125, 126]))
        #expect(codes.isSuperset(of: [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]))
        #expect(codes.isSuperset(of: [105, 107, 113, 106, 64, 79, 80, 90]))
        #expect(codes.isSuperset(of: [115, 119, 116, 121, 117, 114]))
        #expect(!codes.contains(0))
        #expect(!codes.contains(36))
        #expect(!codes.contains(63))
    }
}

@Suite("EditorFormatting: actions, macro steps, and layers")
struct EditorFormattingActionTests {
    @Test("Mouse buttons and click counts")
    func mouseNames() {
        #expect(
            [MouseButton.left, .right, .middle, .button4, .button5].map { EditorFormatting.name(of: $0) }
                == ["Left", "Right", "Middle", "Button 4", "Button 5"]
        )
        #expect([0, 1, 2, 3, 9].map(EditorFormatting.clickName) == ["Single", "Single", "Double", "Triple", "Triple"])
    }

    @Test("Every action kind has a one-line summary")
    func actionTexts() {
        let cases: [(Action, String)] = [
            (.none, "Unbound"),
            (.disabled, "Disabled"),
            (.keyTap(KeyCombo(keyCode: 1, modifiers: [.command])), "Tap ⌘S"),
            (.keyHold(KeyCombo(keyCode: 56, displayHint: "Shift")), "Hold Shift"),
            (.mouseButtonHold(.middle), "Hold Middle Mouse Button"),
            (.mouseClick(button: .left, clickCount: 1), "Single Left Click"),
            (.mouseClick(button: .left, clickCount: 2), "Double Left Click"),
            (.mouseClick(button: .button5, clickCount: 3), "Triple Button 5 Click"),
            (.scrollStep(deltaX: 2, deltaY: -3), "Scroll X 2, Y -3"),
            (.macro(MacroDefinition(name: " Build Order ")), "Macro: Build Order"),
            (.macro(MacroDefinition(name: "")), "Macro"),
        ]
        for (action, expected) in cases {
            #expect(EditorFormatting.text(for: action) == expected)
        }
    }

    @Test("Every macro step kind has a one-line summary")
    func stepTexts() {
        let cases: [(MacroStep, String)] = [
            (.keyTap(KeyCombo(keyCode: 0, modifiers: [.control])), "Tap ⌃A"),
            (.keyDown(keyCode: 56, modifiers: []), "Press Shift"),
            (.keyUp(keyCode: 0, modifiers: [.function, .shift]), "Release fn ⇧A"),
            (.mouseClick(button: .right, clickCount: 2), "Double Right Click"),
            (.delay(milliseconds: 250), "Wait 250 ms"),
        ]
        for (step, expected) in cases {
            #expect(EditorFormatting.text(for: step) == expected)
        }
    }

    @Test("Shift masks have long and short names; layers name the switch position")
    func layerNames() {
        let masks: [(ShiftMask, String, String)] = [
            (.base, "Base", "Base"),
            (.shift1, "Shift 1", "Shift 1"),
            (.shift3, "Shift 3", "Shift 3"),
            ([.shift1, .shift2], "Shift 1 + Shift 2", "1+2"),
            ([.shift2, .shift3], "Shift 2 + Shift 3", "2+3"),
            ([.shift1, .shift2, .shift3], "Shift 1 + Shift 2 + Shift 3", "1+2+3"),
        ]
        for (mask, long, short) in masks {
            #expect(EditorFormatting.describe(mask) == long)
            #expect(EditorFormatting.shortName(mask) == short)
        }
        #expect(
            EditorFormatting.describe(LayerKey(position: .position3, shiftMask: [.shift1, .shift3]))
                == "Switch 3 · Shift 1 + Shift 3")
        #expect(EditorFormatting.describe(CoreFixtures.p2Base) == "Switch 2 · Base")
    }
}
