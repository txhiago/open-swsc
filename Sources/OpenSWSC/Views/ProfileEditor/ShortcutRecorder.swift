// The shortcut recorder: captures one key press (key code + modifiers) from this app's own key events.
//
// Only a *local* `NSEvent` monitor is used, and only while recording: it sees key presses sent to
// OpenSWSC's windows (no Input Monitoring or Accessibility needed), consumes the captured press so it
// does not reach the window, and is removed on capture, Cancel, window resign, app deactivation, or when
// the recorder disappears. Escape is recorded like any other key (RTS games use it), so recording is
// cancelled with the Cancel button instead.

import AppKit
import SwiftUI
import SWSCKit

/// Owns the local key-down monitor of one recorder.
@MainActor
@Observable
final class KeyCaptureSession {
    private(set) var isRecording = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private(set) weak var window: NSWindow?

    /// Starts recording; `onCapture` receives the first key press, after which recording stops.
    func start(onCapture: @escaping @MainActor (UInt16, [KeyModifier]) -> Void) {
        stop()
        window = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isRecording else { return false }
                self.stop()
                onCapture(keyCode, Self.modifiers(from: flags, keyCode: keyCode))
                return true
            }
            return consumed ? nil : event
        }
        isRecording = monitor != nil
    }

    /// Stops recording and removes the monitor. Safe to call at any time.
    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        window = nil
        isRecording = false
    }

    isolated deinit {
        stop()
    }

    /// The `KeyModifier`s held for a key press. macOS sets the Function flag by itself on arrows, F-keys,
    /// and navigation keys, so it is kept only for other keys (it can be toggled by hand afterwards).
    nonisolated static func modifiers(from flags: NSEvent.ModifierFlags, keyCode: UInt16) -> [KeyModifier] {
        let flags = flags.intersection(.deviceIndependentFlagsMask)
        var modifiers: [KeyModifier] = []
        if flags.contains(.command) { modifiers.append(.command) }
        if flags.contains(.shift) { modifiers.append(.shift) }
        if flags.contains(.option) { modifiers.append(.option) }
        if flags.contains(.control) { modifiers.append(.control) }
        if flags.contains(.function), !EditorFormatting.implicitFunctionKeyCodes.contains(keyCode) {
            modifiers.append(.function)
        }
        return modifiers
    }
}

/// Records a `KeyCombo` and lets the user toggle its modifiers.
///
/// `combo == nil` shows an empty recorder (for example after choosing "Keyboard Shortcut" for an unbound
/// button); nothing is saved until a key is recorded.
struct ShortcutRecorderView: View {
    var title = "Shortcut"
    let combo: KeyCombo?
    let onChange: (KeyCombo) -> Void

    @State private var session = KeyCaptureSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(title) {
                HStack(spacing: 6) {
                    if session.isRecording {
                        Text("Press a key…")
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        Button("Cancel") { session.stop() }
                    } else {
                        Text(combo.map(EditorFormatting.text(for:)) ?? "None")
                            .font(.body.monospaced())
                            .foregroundStyle(combo == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Button(combo == nil ? "Record" : "Change") {
                            session.start { keyCode, modifiers in
                                onChange(EditorFormatting.combo(keyCode: keyCode, modifiers: modifiers))
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityValue(session.isRecording ? "Recording, press a key" : combo.map(EditorFormatting.text(for:)) ?? "None")

            if let combo {
                ModifierChips(modifiers: combo.modifiers) { modifiers in
                    onChange(EditorFormatting.combo(keyCode: combo.keyCode, modifiers: modifiers))
                }
            }
        }
        .onDisappear { session.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            session.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            if session.isRecording, let window = notification.object as? NSWindow, window === session.window {
                session.stop()
            }
        }
    }
}

/// Toggle chips for the five modifiers of a recorded shortcut.
struct ModifierChips: View {
    let modifiers: [KeyModifier]
    let onChange: ([KeyModifier]) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(EditorFormatting.modifierDisplayOrder, id: \.self) { modifier in
                let isOn = modifiers.contains(modifier)
                Toggle(isOn: Binding(
                    get: { isOn },
                    set: { on in
                        var updated = modifiers.filter { $0 != modifier }
                        if on { updated.append(modifier) }
                        onChange(updated)
                    }
                )) {
                    Text(EditorFormatting.symbol(of: modifier))
                        .frame(minWidth: 18)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help(EditorFormatting.name(of: modifier))
                .accessibilityLabel(EditorFormatting.name(of: modifier))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
