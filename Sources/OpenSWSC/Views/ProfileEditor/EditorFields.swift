// Text and number fields that edit a local buffer and commit once: on Return, when focus leaves, or when
// the field disappears (for example because another control or profile was selected). Saving on every
// keystroke would write the profile file per character and could save half-typed invalid values.

import SwiftUI

/// A text field that commits on submit / focus loss / disappear. `commit` returns `false` to reject the
/// text, which then reverts to `value`.
struct CommittingTextField: View {
    let title: String
    let value: String
    var prompt: String?
    let commit: (String) -> Bool

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: prompt.map { Text($0) })
            .focused($isFocused)
            .onAppear { text = value }
            .onSubmit(apply)
            .onChange(of: isFocused) { _, focused in
                if !focused { apply() }
            }
            .onChange(of: value) { _, newValue in
                if !isFocused { text = newValue }
            }
            .onDisappear(perform: apply)
    }

    private func apply() {
        guard text != value else { return }
        if !commit(text) { text = value }
    }
}

/// An integer field clamped to `range`, with a stepper.
struct CommittingIntegerField: View {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit: String?
    let commit: (Int) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: $text)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 44, maxWidth: 72)
                    .focused($isFocused)
                    .onSubmit(apply)
                if let unit {
                    Text(unit)
                        .foregroundStyle(.secondary)
                }
                Stepper(title, value: Binding(get: { value }, set: { commit(clamp($0)) }), in: range, step: step)
                    .labelsHidden()
            }
        }
        .onAppear { text = String(value) }
        .onChange(of: isFocused) { _, focused in
            if !focused { apply() }
        }
        .onChange(of: value) { _, newValue in
            if !isFocused { text = String(newValue) }
        }
        .onDisappear(perform: apply)
    }

    private func clamp(_ number: Int) -> Int {
        min(max(number, range.lowerBound), range.upperBound)
    }

    private func apply() {
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)) else {
            text = String(value)
            return
        }
        let clamped = clamp(number)
        text = String(clamped)
        if clamped != value { commit(clamped) }
    }
}

/// A speed multiplier: a slider for the common range and a field for any finite value `> 0`.
/// The slider commits when the drag ends, so dragging does not save on every tick.
struct SpeedEditor: View {
    let value: Double
    let commit: (Double) -> Void

    static let sliderRange: ClosedRange<Double> = 0.1...5

    @State private var dragValue: Double?
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent("Speed") {
            HStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { dragValue ?? min(max(value, Self.sliderRange.lowerBound), Self.sliderRange.upperBound) },
                        set: { dragValue = $0 }
                    ),
                    in: Self.sliderRange
                ) { editing in
                    if !editing, let dragValue {
                        self.dragValue = nil
                        commit((dragValue * 20).rounded() / 20)
                    }
                }
                .frame(minWidth: 80)
                TextField("Speed", text: $text)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .focused($isFocused)
                    .onSubmit(apply)
                Text("×")
                    .foregroundStyle(.secondary)
            }
        }
        .help("Multiplier for the scroll or pointer rate. Any value above 0; the slider covers 0.1 to 5.")
        .onAppear { text = Self.format(value) }
        .onChange(of: isFocused) { _, focused in
            if !focused { apply() }
        }
        .onChange(of: value) { _, newValue in
            if !isFocused { text = Self.format(newValue) }
        }
        .onDisappear(perform: apply)
    }

    private func apply() {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(normalized), number.isFinite, number > 0 else {
            text = Self.format(value)
            return
        }
        if number != value { commit(number) }
    }

    static func format(_ value: Double) -> String {
        String(format: "%g", value)
    }
}

/// A secondary note row with an icon.
struct EditorNote: View {
    let text: String
    var systemImage = "info.circle"
    var tint: Color = .secondary

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
        .font(.callout)
    }
}
