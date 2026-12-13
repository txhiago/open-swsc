// Input Monitoring and Accessibility status for OpenSWSC, with requests, System Settings deep links,
// and optional polling. Every system call is an injectable closure, so tests never prompt the user,
// open System Settings, or touch TCC. No IOKit: Input Monitoring goes through SWSCKit.

import AppKit
import ApplicationServices
import Foundation
import SWSCKit

/// The state of both privacy permissions OpenSWSC needs.
public struct PermissionsSnapshot: Equatable, Hashable, Sendable {
    /// Needed to read the controller while OpenSWSC runs in the background.
    public var inputMonitoring: InputMonitoringAccess
    /// Needed to post keyboard and mouse events.
    public var accessibility: AccessibilityStatus

    public init(inputMonitoring: InputMonitoringAccess, accessibility: AccessibilityStatus) {
        self.inputMonitoring = inputMonitoring
        self.accessibility = accessibility
    }

    /// Nothing checked yet.
    public static let unknown = PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .unknown)

    /// Both permissions are granted.
    public var allGranted: Bool {
        inputMonitoring == .granted && accessibility == .trusted
    }

    /// OpenSWSC guidance for each permission that is not granted (Input Monitoring first).
    public var guidance: [String] {
        [
            PermissionsMonitor.inputMonitoringGuidance(for: inputMonitoring),
            PermissionsMonitor.accessibilityGuidance(for: accessibility),
        ].compactMap { $0 }
    }
}

/// Checks and requests the Input Monitoring and Accessibility permissions for `OpenSWSC.app`.
///
/// `refresh()` never prompts. `requestInputMonitoring()` and `requestAccessibility()` may show a
/// macOS prompt and must only run on an explicit user action. `onChange` fires only when the
/// snapshot changed, from any refresh path (manual, request, or polling).
@MainActor
public final class PermissionsMonitor {
    /// The live system calls, replaced by fakes in tests.
    public struct SystemHooks: Sendable {
        /// Reads Input Monitoring without prompting.
        public var checkInputMonitoring: @MainActor @Sendable () -> InputMonitoringAccess
        /// Requests Input Monitoring (may prompt). Returns whether access is granted.
        public var requestInputMonitoring: @MainActor @Sendable () -> Bool
        /// Reads Accessibility trust without prompting.
        public var checkAccessibility: @MainActor @Sendable () -> Bool
        /// Requests Accessibility trust (may prompt). Returns whether the process is trusted.
        public var requestAccessibility: @MainActor @Sendable () -> Bool
        /// Opens a URL (System Settings deep links). Returns whether it opened.
        public var openURL: @MainActor @Sendable (URL) -> Bool
        /// Waits between polls; throws when the polling task is cancelled.
        public var sleep: @Sendable (Duration) async throws -> Void

        public init(
            checkInputMonitoring: @escaping @MainActor @Sendable () -> InputMonitoringAccess,
            requestInputMonitoring: @escaping @MainActor @Sendable () -> Bool,
            checkAccessibility: @escaping @MainActor @Sendable () -> Bool,
            requestAccessibility: @escaping @MainActor @Sendable () -> Bool,
            openURL: @escaping @MainActor @Sendable (URL) -> Bool,
            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        ) {
            self.checkInputMonitoring = checkInputMonitoring
            self.requestInputMonitoring = requestInputMonitoring
            self.checkAccessibility = checkAccessibility
            self.requestAccessibility = requestAccessibility
            self.openURL = openURL
            self.sleep = sleep
        }

        /// The real TCC checks and requests, and `NSWorkspace` for deep links.
        public static let live = SystemHooks(
            checkInputMonitoring: { InputMonitoringAccess.current() },
            requestInputMonitoring: { InputMonitoringAccess.request() },
            checkAccessibility: { AXIsProcessTrusted() },
            requestAccessibility: {
                let options = [PermissionsMonitor.accessibilityPromptOptionKey: true] as CFDictionary
                return AXIsProcessTrustedWithOptions(options)
            },
            openURL: { NSWorkspace.shared.open($0) }
        )
    }

    /// System Settings > Privacy & Security > Input Monitoring.
    public static let inputMonitoringSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
    /// System Settings > Privacy & Security > Accessibility.
    public static let accessibilitySettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// The value of `kAXTrustedCheckOptionPrompt`. The imported global is a mutable C variable,
    /// which Swift 6 strict concurrency rejects, so its documented string value is used instead.
    nonisolated static let accessibilityPromptOptionKey = "AXTrustedCheckOptionPrompt"

    /// OpenSWSC guidance for Input Monitoring (unlike `InputMonitoringAccess.guidance`, which is
    /// written for `swsc-probe` in a terminal), or `nil` when granted.
    public nonisolated static func inputMonitoringGuidance(for access: InputMonitoringAccess) -> String? {
        switch access {
        case .granted:
            return nil
        case .denied:
            return "OpenSWSC cannot read the controller in the background. Allow OpenSWSC in System Settings > "
                + "Privacy & Security > Input Monitoring, then quit and reopen OpenSWSC."
        case .unknown:
            return "OpenSWSC needs Input Monitoring to read the controller while other apps are in front. "
                + "Choose Grant Access, then allow OpenSWSC in System Settings > Privacy & Security > Input Monitoring."
        }
    }

    /// OpenSWSC guidance for Accessibility, or `nil` when trusted or not checked yet.
    public nonisolated static func accessibilityGuidance(for status: AccessibilityStatus) -> String? {
        status.guidance
    }

    /// The last checked state (`.unknown` until the first refresh).
    public private(set) var snapshot: PermissionsSnapshot = .unknown
    /// Called with the new snapshot whenever it changes.
    public var onChange: (@MainActor (PermissionsSnapshot) -> Void)?
    /// Whether periodic refresh is running.
    public var isPolling: Bool { pollingTask != nil }

    private let hooks: SystemHooks
    /// Sendable, so `deinit` can cancel it.
    private var pollingTask: Task<Void, Never>?
    /// Identifies the current polling run; bumped by every `stopPolling()` (and so every restart).
    private var pollingGeneration = 0

    public init(hooks: SystemHooks) {
        self.hooks = hooks
    }

    /// A monitor of the real permissions.
    public convenience init() {
        self.init(hooks: .live)
    }

    deinit {
        pollingTask?.cancel()
    }

    // MARK: Status

    /// Re-checks both permissions without prompting.
    @discardableResult
    public func refresh() -> PermissionsSnapshot {
        update(
            PermissionsSnapshot(
                inputMonitoring: hooks.checkInputMonitoring(),
                accessibility: hooks.checkAccessibility() ? .trusted : .notTrusted
            ))
    }

    /// Requests Input Monitoring (may show the macOS prompt), then refreshes.
    /// Call only from an explicit user action.
    @discardableResult
    public func requestInputMonitoring() -> PermissionsSnapshot {
        _ = hooks.requestInputMonitoring()
        return refresh()
    }

    /// Requests Accessibility (may show the macOS prompt), then refreshes.
    /// Call only from an explicit user action.
    @discardableResult
    public func requestAccessibility() -> PermissionsSnapshot {
        _ = hooks.requestAccessibility()
        return refresh()
    }

    // MARK: System Settings

    /// Opens System Settings > Privacy & Security > Input Monitoring.
    @discardableResult
    public func openInputMonitoringSettings() -> Bool {
        hooks.openURL(Self.inputMonitoringSettingsURL)
    }

    /// Opens System Settings > Privacy & Security > Accessibility.
    @discardableResult
    public func openAccessibilitySettings() -> Bool {
        hooks.openURL(Self.accessibilitySettingsURL)
    }

    // MARK: Polling

    /// Refreshes now and then every `interval` until `stopPolling()`, so the UI updates once the
    /// user grants access in System Settings. Restarts polling when already running.
    /// `interval` is clamped to at least 100 ms.
    ///
    /// The task is in place before the first refresh, so an `onChange` observer may call
    /// `stopPolling()` or `startPolling()` from that refresh and cleanly cancel or replace it.
    public func startPolling(interval: Duration = .seconds(2)) {
        stopPolling()
        let interval = max(interval, .milliseconds(100))
        let sleep = hooks.sleep
        let generation = pollingGeneration
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleep(interval)
                } catch {
                    self?.pollingDidEnd(generation: generation)
                    return
                }
                guard !Task.isCancelled, let self, self.pollingGeneration == generation else { return }
                self.refresh()
            }
        }
        refresh()
    }

    /// Stops periodic refresh. Does nothing when not polling.
    public func stopPolling() {
        // A new generation makes any task still finishing a no-op, even before it sees cancellation.
        pollingGeneration &+= 1
        pollingTask?.cancel()
        pollingTask = nil
    }

    /// Clears `pollingTask` when the sleeper throws for any reason, so `isPolling` never stays
    /// `true` after the task exits. Ignored for a task that was already stopped or replaced.
    private func pollingDidEnd(generation: Int) {
        guard generation == pollingGeneration else { return }
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func update(_ newSnapshot: PermissionsSnapshot) -> PermissionsSnapshot {
        guard newSnapshot != snapshot else { return snapshot }
        snapshot = newSnapshot
        onChange?(newSnapshot)
        return newSnapshot
    }
}
