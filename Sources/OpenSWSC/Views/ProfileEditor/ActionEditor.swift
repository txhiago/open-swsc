// Editors for one `Action`: a type picker plus the fields of the chosen type. Used for button bindings
// and, in compact form, for each discrete puck direction.
//
// `action` is a fresh-reading `Binding<Action>` so late commits (such as `.onDisappear` on a number field
// or an armed shortcut recorder) guard against the latest action type and never revert an explicit switch
// or `Clear Binding`.

import OpenSWSCCore
import SWSCKit
import SwiftUI

/// The eight `Action` cases as picker choices.
enum ActionKind: String, CaseIterable, Identifiable {
    case none
    case disabled
    case keyTap
    case keyHold
    case mouseClick
    case mouseButtonHold
    case scrollStep
    case macro

    var id: String { rawValue }

    init(_ action: Action) {
        switch action {
        case .none: self = .none
        case .disabled: self = .disabled
        case .keyTap: self = .keyTap
        case .keyHold: self = .keyHold
        case .mouseClick: self = .mouseClick
        case .mouseButtonHold: self = .mouseButtonHold
        case .scrollStep: self = .scrollStep
        case .macro: self = .macro
        }
    }

    var title: String {
        switch self {
        case .none: return "Unbound"
        case .disabled: return "Disabled (blocks Base fallback)"
        case .keyTap: return "Keyboard Shortcut (tap)"
        case .keyHold: return "Key Hold"
        case .mouseClick: return "Mouse Click"
        case .mouseButtonHold: return "Mouse Button Hold"
        case .scrollStep: return "Scroll Step"
        case .macro: return "Macro"
        }
    }

    var isKey: Bool { self == .keyTap || self == .keyHold }
}

/// Picks and edits one action.
///
/// Choosing a keyboard type for an action without a key shows an empty recorder and saves nothing until a
/// key is recorded. Switching between Tap and Hold keeps the recorded shortcut. Give the view an `.id` per
/// edited target so the pending choice resets when the target changes.
struct ActionEditorView: View {
    let action: Binding<Action>
    /// Offers `.disabled` (button bindings only; it is meaningless for puck directions).
    var allowsDisabled = true
    /// Shows macro steps in a sheet instead of inline (puck directions).
    var editsMacroInSheet = false
    /// Default name for a new macro.
    var newMacroName = "Macro"

    @State private var pendingKeyKind: ActionKind?
    @State private var isMacroSheetPresented = false

    private var currentAction: Action { action.wrappedValue }
    private var shownKind: ActionKind { pendingKeyKind ?? ActionKind(currentAction) }

    var body: some View {
        Picker("Action", selection: Binding(get: { shownKind }, set: { choose($0) })) {
            ForEach(ActionKind.allCases.filter { allowsDisabled || $0 != .disabled }) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .onChange(of: currentAction) { _, _ in pendingKeyKind = nil }

        fields
    }

    @ViewBuilder
    private var fields: some View {
        switch shownKind {
        case .none:
            EmptyView()
        case .disabled:
            EditorNote(text: "The button does nothing in this layer, even when the Base layer has a binding.")
        case .keyTap, .keyHold:
            let targetKind = shownKind
            ShortcutRecorderView(combo: currentCombo) { combo in
                pendingKeyKind = nil
                action.wrappedValue = targetKind == .keyHold ? .keyHold(combo) : .keyTap(combo)
            }
            .id(targetKind)
            if targetKind == .keyHold {
                EditorNote(text: "Held while the control is held, released when it is released.")
            }
        case .mouseClick:
            if case let .mouseClick(button, count) = currentAction {
                mouseButtonPicker(button) { newButton in
                    guard case let .mouseClick(_, currentCount) = action.wrappedValue else { return }
                    action.wrappedValue = .mouseClick(button: newButton, clickCount: currentCount)
                }
                Picker(
                    "Clicks",
                    selection: Binding(
                        get: { count },
                        set: { newCount in
                            guard case let .mouseClick(currentButton, _) = action.wrappedValue else { return }
                            action.wrappedValue = .mouseClick(button: currentButton, clickCount: newCount)
                        }
                    )
                ) {
                    ForEach(Array(ProfileSchema.clickCountRange), id: \.self) { value in
                        Text(EditorFormatting.clickName(value)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
        case .mouseButtonHold:
            if case let .mouseButtonHold(button) = currentAction {
                mouseButtonPicker(button) { newButton in
                    guard case .mouseButtonHold = action.wrappedValue else { return }
                    action.wrappedValue = .mouseButtonHold(newButton)
                }
            }
        case .scrollStep:
            if case let .scrollStep(deltaX, deltaY) = currentAction {
                CommittingIntegerField(title: "Vertical (Y)", value: deltaY, range: -100...100) { newY in
                    guard case let .scrollStep(currentX, _) = action.wrappedValue else { return }
                    action.wrappedValue = .scrollStep(deltaX: currentX, deltaY: newY)
                }
                CommittingIntegerField(title: "Horizontal (X)", value: deltaX, range: -100...100) { newX in
                    guard case let .scrollStep(_, currentY) = action.wrappedValue else { return }
                    action.wrappedValue = .scrollStep(deltaX: newX, deltaY: currentY)
                }
                EditorNote(text: "One scroll impulse per press. Positive Y scrolls up, positive X scrolls right.")
            }
        case .macro:
            if case let .macro(macro) = currentAction {
                if editsMacroInSheet {
                    LabeledContent(EditorFormatting.text(for: currentAction)) {
                        Button("Edit Macro…") { isMacroSheetPresented = true }
                    }
                    .sheet(isPresented: $isMacroSheetPresented) {
                        MacroEditorSheet(macro: macroBinding(fallback: macro))
                    }
                } else {
                    EditorNote(text: "Edit the macro's steps below.", systemImage: "list.number")
                }
            }
        }
    }

    private func macroBinding(fallback: MacroDefinition) -> Binding<MacroDefinition> {
        Binding(
            get: {
                if case let .macro(current) = action.wrappedValue { return current }
                return fallback
            },
            set: { updated in
                guard case .macro = action.wrappedValue else { return }
                action.wrappedValue = .macro(updated)
            }
        )
    }

    private var currentCombo: KeyCombo? {
        switch currentAction {
        case let .keyTap(combo), let .keyHold(combo): return combo
        default: return nil
        }
    }

    private func mouseButtonPicker(_ button: MouseButton, set: @escaping (MouseButton) -> Void) -> some View {
        Picker("Mouse button", selection: Binding(get: { button }, set: { set($0) })) {
            ForEach(MouseButton.allCases, id: \.self) { value in
                Text(EditorFormatting.name(of: value)).tag(value)
            }
        }
    }

    private func choose(_ kind: ActionKind) {
        guard kind != shownKind else { return }
        pendingKeyKind = nil
        switch kind {
        case .none:
            action.wrappedValue = .none
        case .disabled:
            action.wrappedValue = .disabled
        case .keyTap, .keyHold:
            if let combo = currentCombo {
                action.wrappedValue = kind == .keyHold ? .keyHold(combo) : .keyTap(combo)
            } else {
                pendingKeyKind = kind
            }
        case .mouseClick:
            action.wrappedValue = .mouseClick(button: currentMouseButton ?? .left, clickCount: 1)
        case .mouseButtonHold:
            action.wrappedValue = .mouseButtonHold(currentMouseButton ?? .left)
        case .scrollStep:
            action.wrappedValue = .scrollStep(deltaX: 0, deltaY: 1)
        case .macro:
            action.wrappedValue = .macro(MacroDefinition(name: newMacroName))
        }
    }

    private var currentMouseButton: MouseButton? {
        switch currentAction {
        case let .mouseClick(button, _), let .mouseButtonHold(button): return button
        default: return nil
        }
    }
}

/// A sheet with the macro editor, for compact places such as puck directions.
struct MacroEditorSheet: View {
    let macro: Binding<MacroDefinition>

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                MacroEditorSections(macro: macro)
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 380, idealWidth: 460, minHeight: 420, idealHeight: 560)
    }
}
