// The step-by-step macro editor (MVP v1.0): name, playback mode, overlap policy, and an ordered list of
// key, mouse, and delay steps. `REC` recording (Stage 6) produces the same `MacroDefinition`.
//
// `macro` is a fresh-reading `Binding<MacroDefinition>` and each step row is keyed by a stable `UUID`
// rather than its array offset, so reordering or deleting a step never reuses another row's focus/recorder
// state and a disappearing deleted row never resurrects itself on `.onDisappear`.

import OpenSWSCCore
import SWSCKit
import SwiftUI

/// Form sections that edit one macro through a fresh-reading binding.
struct MacroEditorSections: View {
    let macro: Binding<MacroDefinition>

    @State private var stepIDs: [UUID]

    init(macro: Binding<MacroDefinition>) {
        self.macro = macro
        _stepIDs = State(initialValue: macro.wrappedValue.steps.map { _ in UUID() })
    }

    private var currentMacro: MacroDefinition { macro.wrappedValue }

    /// Pairs each step with its stable identity.
    private var indexedRows: [(id: UUID, index: Int, step: MacroStep)] {
        let steps = currentMacro.steps
        let count = min(stepIDs.count, steps.count)
        return (0..<count).map { index in (stepIDs[index], index, steps[index]) }
    }

    var body: some View {
        let value = currentMacro
        Section("Macro") {
            CommittingTextField(title: "Name", value: value.name, prompt: "Macro name") { text in
                update { $0.name = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                return true
            }
            Picker(
                "Playback",
                selection: Binding(get: { value.playbackMode }, set: { mode in update { $0.playbackMode = mode } })
            ) {
                ForEach(MacroPlaybackMode.allCases, id: \.self) { mode in
                    Text(Self.title(of: mode)).tag(mode)
                }
            }
            Picker(
                "If triggered while running",
                selection: Binding(
                    get: { value.overlapPolicy },
                    set: { policy in update { $0.overlapPolicy = policy } }
                )
            ) {
                ForEach(MacroOverlapPolicy.allCases, id: \.self) { policy in
                    Text(Self.title(of: policy)).tag(policy)
                }
            }
        }

        Section {
            if value.steps.isEmpty {
                EditorNote(text: "No steps yet. Add keys, clicks, and delays below; they run top to bottom.")
            }
            ForEach(indexedRows, id: \.id) { row in
                MacroStepRow(
                    index: row.index,
                    count: value.steps.count,
                    step: row.step,
                    onChange: { newStep in updateStep(id: row.id, to: newStep) },
                    move: { offset in moveStep(id: row.id, by: offset) },
                    duplicate: { duplicateStep(id: row.id) },
                    delete: { deleteStep(id: row.id) }
                )
            }
            .onMove { source, destination in
                stepIDs.move(fromOffsets: source, toOffset: destination)
                update { $0.steps.move(fromOffsets: source, toOffset: destination) }
            }
            MacroStepComposer { step in
                appendStep(step)
            }
        } header: {
            Text("Steps (\(value.steps.count))")
        } footer: {
            Text(
                "Delays accept \(ProfileSchema.macroDelayMillisecondsRange.lowerBound)…\(ProfileSchema.macroDelayMillisecondsRange.upperBound) ms. Press and Release steps should come in pairs."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .onChange(of: value.steps.count) { _, newCount in
            syncStepIDs(to: newCount)
        }
    }

    private func update(_ change: (inout MacroDefinition) -> Void) {
        let latest = macro.wrappedValue
        var copy = latest
        change(&copy)
        if copy != latest { macro.wrappedValue = copy }
    }

    private func appendStep(_ step: MacroStep) {
        syncStepIDs(to: macro.wrappedValue.steps.count)
        stepIDs.append(UUID())
        update { $0.steps.append(step) }
    }

    private func updateStep(id: UUID, to newStep: MacroStep) {
        guard let index = stepIDs.firstIndex(of: id),
            macro.wrappedValue.steps.indices.contains(index)
        else { return }
        update { $0.steps[index] = newStep }
    }

    private func moveStep(id: UUID, by offset: Int) {
        guard let index = stepIDs.firstIndex(of: id) else { return }
        let target = index + offset
        guard stepIDs.indices.contains(target),
            macro.wrappedValue.steps.indices.contains(index),
            macro.wrappedValue.steps.indices.contains(target)
        else { return }
        stepIDs.swapAt(index, target)
        update { $0.steps.swapAt(index, target) }
    }

    private func duplicateStep(id: UUID) {
        guard let index = stepIDs.firstIndex(of: id),
            macro.wrappedValue.steps.indices.contains(index)
        else { return }
        let copyStep = macro.wrappedValue.steps[index]
        stepIDs.insert(UUID(), at: index + 1)
        update { $0.steps.insert(copyStep, at: index + 1) }
    }

    private func deleteStep(id: UUID) {
        guard let index = stepIDs.firstIndex(of: id),
            macro.wrappedValue.steps.indices.contains(index)
        else { return }
        // Remove the stable ID first so any `.onDisappear` commit from the departing row is dropped.
        stepIDs.remove(at: index)
        update { $0.steps.remove(at: index) }
    }

    private func syncStepIDs(to count: Int) {
        if stepIDs.count < count {
            stepIDs.append(contentsOf: (0..<(count - stepIDs.count)).map { _ in UUID() })
        } else if stepIDs.count > count {
            stepIDs.removeLast(stepIDs.count - count)
        }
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
                Button {
                    move(-1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(index == 0)
                .help("Move Up")
                .accessibilityLabel("Move step \(index + 1) up")
                Button {
                    move(1)
                } label: {
                    Image(systemName: "chevron.down")
                }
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
            Picker(
                "Mouse button",
                selection: Binding(
                    get: { button },
                    set: { onChange(.mouseClick(button: $0, clickCount: clickCount)) }
                )
            ) {
                ForEach(MouseButton.allCases, id: \.self) { value in
                    Text(EditorFormatting.name(of: value)).tag(value)
                }
            }
            Picker(
                "Clicks",
                selection: Binding(
                    get: { clickCount },
                    set: { onChange(.mouseClick(button: button, clickCount: $0)) }
                )
            ) {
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
                let targetKind = kind
                ShortcutRecorderView(title: "Record key to add", combo: nil) { combo in
                    add(targetKind.step(with: combo))
                }
                .id(targetKind)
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
