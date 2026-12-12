// The OpenSWSC Menu Bar app: a `MenuBarExtra` plus one Configuration Window.
// Packaged as `OpenSWSC.app` by `scripts/bundle-app.sh` (ADR-0002, `LSUIElement = true`).

import AppKit
import SwiftUI
import SWSCKit
import SWSCRuntime

@main
struct OpenSWSCApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The Menu Bar extra comes first, so launching the app does not open the Configuration Window.
        MenuBarExtra {
            MenuBarView(model: appDelegate.model)
        } label: {
            MenuBarIcon(snapshot: appDelegate.model.snapshot)
        }
        .menuBarExtraStyle(.menu)

        Window("OpenSWSC", id: MainWindowView.windowID) {
            MainWindowView(model: appDelegate.model)
        }
        .defaultSize(width: 1040, height: 700)
    }
}

/// Owns the `AppModel` and the app lifecycle: starts the runtime at launch, re-checks permissions when the
/// app becomes active, shuts the runtime down on quit (LEDs off, outputs released), and keeps the Dock
/// icon only while the Configuration Window is open (`docs/architecture.md` Section 6.2).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var windowCloseObserver: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `LSUIElement` already makes the bundled app an accessory; this also covers `swift run OpenSWSC`.
        if !ActivationPolicy.hasVisibleRegularWindow(excluding: nil) {
            NSApp.setActivationPolicy(.accessory)
        }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { notification in
            let closingWindowID = (notification.object as? NSWindow).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                ActivationPolicy.windowWillClose(closingWindowID)
            }
        }
        model.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
        }
        model.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Switches between `.accessory` (Menu Bar only) and `.regular` (Dock icon, Cmd-Tab, main menu).
@MainActor
enum ActivationPolicy {
    /// Shows the app in the Dock and brings it to the front (the Configuration Window is opening).
    static func enterRegular() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
    }

    /// Returns to Menu Bar only once the closing window was the last regular window.
    static func windowWillClose(_ closingWindowID: ObjectIdentifier?) {
        guard let closingWindowID,
              let closing = NSApp.windows.first(where: { ObjectIdentifier($0) == closingWindowID }),
              isRegularWindow(closing)
        else { return }
        // Checked on the next run loop turn, after AppKit has finished closing the window.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard !hasVisibleRegularWindow(excluding: closingWindowID) else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    /// `true` while a titled window that can become main (not the Menu Bar extra or a panel) is visible.
    static func hasVisibleRegularWindow(excluding excludedID: ObjectIdentifier?) -> Bool {
        NSApp.windows.contains { window in
            ObjectIdentifier(window) != excludedID && window.isVisible && isRegularWindow(window)
        }
    }

    private static func isRegularWindow(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled) && window.canBecomeMain && !(window is NSPanel)
    }
}

/// The Menu Bar icon: connected, waiting/disconnected, paused, or a permission/connection problem.
struct MenuBarIcon: View {
    let snapshot: RuntimeSnapshot

    var body: some View {
        Image(systemName: Self.symbolName(for: snapshot))
            .accessibilityLabel(Self.accessibilityLabel(for: snapshot))
    }

    static func symbolName(for snapshot: RuntimeSnapshot) -> String {
        let permissionsChecked = snapshot.permissions != .unknown
        if (permissionsChecked && !snapshot.permissions.allGranted) || snapshot.isAccessibilityBlocked {
            return "exclamationmark.triangle.fill"
        }
        if case .error = snapshot.connectionState {
            return "exclamationmark.triangle.fill"
        }
        if snapshot.isPaused {
            return "pause.circle"
        }
        return snapshot.isConnected ? "gamecontroller.fill" : "gamecontroller"
    }

    static func accessibilityLabel(for snapshot: RuntimeSnapshot) -> String {
        switch symbolName(for: snapshot) {
        case "exclamationmark.triangle.fill": return "OpenSWSC needs attention"
        case "pause.circle": return "OpenSWSC paused"
        case "gamecontroller.fill": return "OpenSWSC connected"
        default: return "OpenSWSC waiting for the controller"
        }
    }
}
