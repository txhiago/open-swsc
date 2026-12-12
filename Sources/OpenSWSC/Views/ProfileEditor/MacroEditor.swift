// The step-by-step macro editor (MVP v1.0): name, playback mode, overlap policy, and an ordered list of
// key, mouse, and delay steps. `REC` recording (Stage 6) produces the same `MacroDefinition`.

import SwiftUI
import SWSCKit

/// Form sections that edit one macro. Every change is passed to `onChange` as a whole new definition.
struct MacroEditorSections: View {
    let macro: MacroDefinition
    let onChange: (MacroDefinition) -> Void

    var body: some View {
        Section("Macro") {
            CommittingTextField(title: "Name", value: macro.name, prompt: "Macro name") { text in
                update { $0.name = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                return true
            }
            Picker("Playback", selection: Binding(get: { macro.playbackMode }, set: { mode in update { $0.playbackMode = mode } })) {
                ForEach(MacroPlaybackMode.allCases, id: \.self) { mode in
                    Text(Self.title(of: mode)).tag(mode)
                }
            }
            Picker("If triggered while running", selection: Binding(
                get: { macro.overlapPolicy },
                set: { policy in update { $0.overlapPolicy = policy } }
            )) {
                ForEach(MacroOverlapPolicy.allCases, id: \.self) { policy in
                    Text(Self.title(of: policy)).tag(policy)
                }
            }
        }

        Section {
            if macro.steps.isEmpty {
                EditorNote(text: "No steps yet. Add keys, clicks, and delays below; they run top to bottom.")
            }
            ForEach(Array(macro.steps.enumerated()), id: \.offset) { index, step in
                MacroStepRow(
                    index: index,
                    count: macro.steps.count,
                    step: step,
                    onChange: { newStep in update { $0.steps[index] = newStep } },
                    move: { offset in move(from: index, by: offset) },
                    duplicate: { update { $0.steps.insert(step, at: index + 1) } },
                    delete: { update { $0.steps.remove(at: index) } }
                )
            }
            .onMove { source, destination in
                update { $0.steps.move(fromOffsets: source, toOffset: destination) }
            }
            MacroStepComposer { step in update { $0.steps.append(step) } }
        } header: {
            Text("Steps (\(macro.steps.count))")
        } footer: {
            Text("Delays accept \(ProfileSchema.macroDelayMillisecondsRange.lowerBound)…\(ProfileSchema.macroDelayMillisecondsRange.upperBound) ms. Press and Release steps should come in pairs.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func update(_ change: (inout MacroDefinition) -> Void) {
        var copy = macro
        change(&copy)
        if copy != macro { onChange(copy) }
    }

    private func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard macro.steps.indices.contains(index), macro.steps.indices.contains(target) else { return }
        update { $0.steps.swapAt(index, target) }
    }

    static func title(of mode: MacroPlaybackMode) -> String {
        switch mode {
        case .playOnce: return "Play once per press"
        case .repeatWhileHeld: return "Repeat while held"
        case .toggleRepeat: return "Toggle repeat (press to start / stop)"
        }
    }

    static func title(of policy: MacroOverlapPolicy) -> String {
        switch policy {
        case .cancelPrevious: return "Restart it"
        case .ignoreWhileRunning: return "Ignore the press"
        }
    }
}

/// The kinds of macro steps.
enum MacroStepKind: String, CaseIterable, Identifiable {
    case keyTap
    case keyDown
    case keyUp
    case mouseClick
    case delay

    var id: String { rawValue }

    init(_ step: MacroStep) {
        switch step {
        case .keyTap: self = .keyTap
        case .keyDown: self = .keyDown
        case .keyUp: self = .keyUp
        case .mouseClick: self = .mouseClick
        case .delay: self = .delay
        }
    }

    var title: String {
        switch self {
        case .keyTap: return "Key Tap"
        case .keyDown: return "Key Press (down)"
        case .keyUp: return "Key Release (up)"
        case .mouseClick: return "Mouse Click"
        case .delay: return "Delay"
        }
    }

    var isKey: Bool { self == .keyTap || self == .keyDown || self == .keyUp }

    /// Builds a step of this kind from a recorded combo (key kinds only).
    func step(with combo: KeyCombo) -> MacroStep {
        switch self {
        case .keyDown: return .keyDown(keyCode: combo.keyCode, modifiers: combo.modifiers)
        case .keyUp: return .keyUp(keyCode: combo.keyCode, modifiers: combo.modifiers)
        default: return .keyTap(combo)
        }
    }
}

/// One step: its number, its fields, and move / duplicate / delete controls.
private struct MacroStepRow: View {
    let index: Int
    let count: Int
    let step: MacroStep
    let onChange: (MacroStep) -> Void
    let move: (Int) -> Void
    let duplicate: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("\(index + 1).")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(MacroStepKind(step).title)
                    .font(.headline)
                Spacer(minLength: 4)
                Button { move(-1) } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                    .help("Move Up")
                    .accessibilityLabel("Move step \(index + 1) up")
                Button { move(1) } label: { Image(systemName: "chevron.down") }
                    .disabled(index == count - 1)
                    .help("Move Down")
                    .accessibilityLabel("Move step \(index + 1) down")
                Menu {
                    Button("Duplicate", action: duplicate)
                    Divider()
                    Button("Delete", role: .destructive, action: delete)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More actions for step \(index + 1)")
            }
            .buttonStyle(.borderless)
            fields
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(index + 1): \(EditorFormatting.text(for: step))")
    }

    @ViewBuilder
    private var fields: some View {
        switch step {
        case let .keyTap(combo):
            ShortcutRecorderView(title: "Key", combo: combo) { onChange(.keyTap($0)) }
        case let .keyDown(keyCode, modifiers):
            ShortcutRecorderView(title: "Key", combo: EditorFormatting.combo(keyCode: keyCode, modifiers: modifiers)) {
                onChange(.keyDown(keyCode: $0.keyCode, modifiers: $0.modifiers))
            }
        case let .keyUp(keyCode, modifiers):
            ShortcutRecorderView(title: "Key", combo: EditorFormatting.combo(keyCode: keyCode, modifiers: modifiers)) {
                onChange(.keyUp(keyCode: $0.keyCode, modifiers: $0.modifiers))
            }
        case let .mouseClick(button, clickCount):
            Picker("Mouse button", selection: Binding(
                get: { button },
                set: { onChange(.mouseClick(button: $0, clickCount: clickCount)) }
            )) {
                ForEach(MouseButton.allCases, id: \.self) { value in
                    Text(EditorFormatting.name(of: value)).tag(value)
                }
            }
            Picker("Clicks", selection: Binding(
                get: { clickCount },
                set: { onChange(.mouseClick(button: button, clickCount: $0)) }
            )) {
                ForEach(Array(ProfileSchema.clickCountRange), id: \.self) { value in
                    Text(EditorFormatting.clickName(value)).tag(value)
                }
            }
            .pickerStyle(.segmented)
        case let .delay(milliseconds):
            CommittingIntegerField(
                title: "Wait",
                value: milliseconds,
                range: ProfileSchema.macroDelayMillisecondsRange,
                step: 10,
                unit: "ms"
            ) { onChange(.delay(milliseconds: $0)) }
        }
    }
}

/// Adds a step: key steps are added once a key is recorded; mouse clicks and delays start from defaults.
private struct MacroStepComposer: View {
    let add: (MacroStep) -> Void

    @State private var kind: MacroStepKind = .keyTap

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Add step", selection: $kind) {
                ForEach(MacroStepKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            if kind.isKey {
                ShortcutRecorderView(title: "Record key to add", combo: nil) { combo in
                    add(kind.step(with: combo))
                }
            } else {
                HStack {
                    Spacer()
                    Button {
                        add(kind == .delay ? .delay(milliseconds: 50) : .mouseClick(button: .left, clickCount: 1))
                    } label: {
                        Label("Add \(kind.title)", systemImage: "plus")
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
