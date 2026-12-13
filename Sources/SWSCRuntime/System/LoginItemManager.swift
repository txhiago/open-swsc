// Native macOS Launch at Login management via `SMAppService.mainApp` (Stage 6.2, Issue #17).
// All `ServiceManagement` usage is confined to `SWSCRuntime/System/` (`docs/architecture.md` Section 1.2).
// System calls are injected through `SystemHooks` so automated tests never register or unregister login items.

import Foundation
import ServiceManagement

/// Current registration state of OpenSWSC as a macOS login item.
public enum LoginItemStatus: String, Equatable, Hashable, Sendable {
    /// Registered and approved to launch at login (`SMAppService.Status.enabled`).
    case enabled
    /// Not registered to launch at login (`SMAppService.Status.notRegistered`).
    case notRegistered
    /// Registered, waiting for approval in System Settings > General > Login Items (`SMAppService.Status.requiresApproval`).
    case requiresApproval
    /// The app bundle or service could not be located by ServiceManagement (`SMAppService.Status.notFound`).
    case notFound
    /// Running outside a `.app` bundle (for example via `swift run OpenSWSC`), where `SMAppService.mainApp` is unavailable.
    case unavailableOutsideAppBundle

    /// `true` when registration is active or pending user approval in System Settings.
    public var isRegisteredOrPending: Bool {
        self == .enabled || self == .requiresApproval
    }

    /// `true` when Launch at Login can be configured for this launch environment.
    public var isAvailable: Bool {
        self != .unavailableOutsideAppBundle
    }
}

/// Errors reported by `LoginItemManager` when updating Launch at Login fails.
public enum LoginItemError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Launch at Login was requested while running outside a `.app` bundle.
    case unavailableOutsideAppBundle
    /// `SMAppService.mainApp.register()` threw an error and the status did not enter `.requiresApproval`.
    case registrationFailed(String)
    /// `SMAppService.mainApp.unregister()` threw an error while the login item remained registered.
    case unregistrationFailed(String)

    public var description: String {
        switch self {
        case .unavailableOutsideAppBundle:
            return "Launch at Login requires running the bundled OpenSWSC.app (not a bare SwiftPM executable)."
        case let .registrationFailed(detail):
            return "Could not enable Launch at Login: \(detail)"
        case let .unregistrationFailed(detail):
            return "Could not disable Launch at Login: \(detail)"
        }
    }
}

/// Abstraction over macOS Launch at Login management for `AppModel` and offline tests.
@MainActor
public protocol LoginItemManaging: AnyObject {
    /// The latest observed registration status.
    var status: LoginItemStatus { get }
    /// The last failed register/unregister attempt, cleared on the next successful operation or clean refresh.
    var lastError: LoginItemError? { get }
    /// Called whenever `status` changes.
    var onChange: (@MainActor (LoginItemStatus) -> Void)? { get set }

    /// Reads the current status without mutating system registration.
    @discardableResult
    func refresh() -> LoginItemStatus

    /// Registers (`true`) or unregisters (`false`) OpenSWSC as a login item.
    /// Returns `true` if the requested state is now active (including `.requiresApproval` when enabling).
    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool

    /// Opens System Settings > General > Login Items.
    @discardableResult
    func openLoginItemsSettings() -> Bool
}

/// Wraps `SMAppService.mainApp` behind injectable hooks so unit tests never mutate system login items.
@MainActor
public final class LoginItemManager: LoginItemManaging {
    /// System calls replaced by fakes in automated tests.
    public struct SystemHooks: Sendable {
        /// Whether the running process is launched from a `.app` bundle with a bundle identifier.
        public var isBundledApp: @MainActor @Sendable () -> Bool
        /// Reads the current `SMAppService.mainApp.status`.
        public var readStatus: @MainActor @Sendable () -> LoginItemStatus
        /// Calls `SMAppService.mainApp.register()`.
        public var register: @MainActor @Sendable () throws -> Void
        /// Calls `SMAppService.mainApp.unregister()`.
        public var unregister: @MainActor @Sendable () throws -> Void
        /// Opens System Settings > General > Login Items.
        public var openLoginItemsSettings: @MainActor @Sendable () -> Bool

        public init(
            isBundledApp: @escaping @MainActor @Sendable () -> Bool,
            readStatus: @escaping @MainActor @Sendable () -> LoginItemStatus,
            register: @escaping @MainActor @Sendable () throws -> Void,
            unregister: @escaping @MainActor @Sendable () throws -> Void,
            openLoginItemsSettings: @escaping @MainActor @Sendable () -> Bool
        ) {
            self.isBundledApp = isBundledApp
            self.readStatus = readStatus
            self.register = register
            self.unregister = unregister
            self.openLoginItemsSettings = openLoginItemsSettings
        }

        /// Live `SMAppService.mainApp` hooks.
        public static let live = SystemHooks(
            isBundledApp: {
                Bundle.main.bundleURL.pathExtension.lowercased() == "app"
                    && Bundle.main.bundleIdentifier != nil
            },
            readStatus: {
                LoginItemManager.mapServiceStatus(SMAppService.mainApp.status)
            },
            register: {
                try SMAppService.mainApp.register()
            },
            unregister: {
                try SMAppService.mainApp.unregister()
            },
            openLoginItemsSettings: {
                SMAppService.openSystemSettingsLoginItems()
                return true
            }
        )
    }

    /// Maps `SMAppService.Status` to `LoginItemStatus`.
    public nonisolated static func mapServiceStatus(_ status: SMAppService.Status) -> LoginItemStatus {
        switch status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .notRegistered
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .notFound
        @unknown default:
            return .notFound
        }
    }

    /// Short human-readable title for `status`.
    public nonisolated static func statusTitle(for status: LoginItemStatus) -> String {
        switch status {
        case .enabled:
            return "Enabled"
        case .notRegistered:
            return "Off"
        case .requiresApproval:
            return "Requires Approval in System Settings"
        case .notFound:
            return "App Bundle Not Registered"
        case .unavailableOutsideAppBundle:
            return "Unavailable (Not Running from OpenSWSC.app)"
        }
    }

    /// Actionable guidance describing `status`.
    public nonisolated static func statusDescription(for status: LoginItemStatus) -> String {
        switch status {
        case .enabled:
            return "OpenSWSC launches automatically in the Menu Bar when you sign in to macOS."
        case .notRegistered:
            return "Enable to start OpenSWSC automatically in the Menu Bar when you sign in."
        case .requiresApproval:
            return
                "macOS requires your approval before OpenSWSC can launch at login. Open System Settings > General > Login Items and allow OpenSWSC."
        case .notFound:
            return
                "macOS could not locate this OpenSWSC.app bundle for Launch at Login. Move OpenSWSC.app into Applications and try again."
        case .unavailableOutsideAppBundle:
            return
                "Launch at Login is only available when running the packaged OpenSWSC.app bundle (build it with scripts/bundle-app.sh)."
        }
    }

    public private(set) var status: LoginItemStatus
    public private(set) var lastError: LoginItemError?
    public var onChange: (@MainActor (LoginItemStatus) -> Void)?

    private let hooks: SystemHooks

    public init(hooks: SystemHooks) {
        self.hooks = hooks
        if hooks.isBundledApp() {
            status = hooks.readStatus()
        } else {
            status = .unavailableOutsideAppBundle
        }
    }

    /// A manager backed by `SMAppService.mainApp`.
    public convenience init() {
        self.init(hooks: .live)
    }

    @discardableResult
    public func refresh() -> LoginItemStatus {
        let nextStatus: LoginItemStatus =
            hooks.isBundledApp()
            ? hooks.readStatus()
            : .unavailableOutsideAppBundle
        if nextStatus != status {
            lastError = nil
        }
        updateStatus(nextStatus)
        return status
    }

    @discardableResult
    public func setEnabled(_ enabled: Bool) -> Bool {
        guard hooks.isBundledApp() else {
            updateStatus(.unavailableOutsideAppBundle)
            lastError = .unavailableOutsideAppBundle
            return false
        }

        if enabled {
            do {
                try hooks.register()
                updateStatus(hooks.readStatus())
                if status.isRegisteredOrPending {
                    lastError = nil
                    return true
                }
                lastError = .registrationFailed("Service status remained \"\(Self.statusTitle(for: status))\".")
                return false
            } catch {
                let current = hooks.readStatus()
                updateStatus(current)
                // macOS can throw EPERM while transitioning the item into `.requiresApproval`.
                if current.isRegisteredOrPending {
                    lastError = nil
                    return true
                }
                lastError = .registrationFailed(error.localizedDescription)
                return false
            }
        } else {
            do {
                try hooks.unregister()
                updateStatus(hooks.readStatus())
                if !status.isRegisteredOrPending {
                    lastError = nil
                    return true
                }
                lastError = .unregistrationFailed("Service status remained \"\(Self.statusTitle(for: status))\".")
                return false
            } catch {
                let current = hooks.readStatus()
                updateStatus(current)
                // Unregistering an already-absent login item can throw `notFound`; treat as cleanly off.
                if current == .notRegistered {
                    lastError = nil
                    return true
                }
                lastError = .unregistrationFailed(error.localizedDescription)
                return false
            }
        }
    }

    @discardableResult
    public func openLoginItemsSettings() -> Bool {
        hooks.openLoginItemsSettings()
    }

    private func updateStatus(_ newStatus: LoginItemStatus) {
        guard newStatus != status else { return }
        status = newStatus
        onChange?(newStatus)
    }
}
