// Frontmost-app and system sleep/wake tracking through NSWorkspace notifications.
// The notification center, initial app, and app extraction are injectable so tests post
// synthetic notifications to an isolated NotificationCenter. No IOKit.

import AppKit
import Foundation

/// The parts of a running application the runtime needs (a plain value, unlike `NSRunningApplication`).
public struct ActiveApplicationInfo: Equatable, Hashable, Sendable {
    /// The app's bundle ID, matched against `Profile.associatedBundleIDs`. Some processes have none.
    public var bundleIdentifier: String?
    /// The display name shown in the UI.
    public var localizedName: String?
    public var processIdentifier: Int32?

    public init(bundleIdentifier: String?, localizedName: String? = nil, processIdentifier: Int32? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.processIdentifier = processIdentifier
    }

    /// Copies the values of `application`. A negative (invalid) process identifier becomes `nil`.
    @MainActor
    public init(_ application: NSRunningApplication) {
        let pid = application.processIdentifier
        self.init(
            bundleIdentifier: application.bundleIdentifier,
            localizedName: application.localizedName,
            processIdentifier: pid >= 0 ? pid : nil
        )
    }
}

/// Tracks the frontmost application and system sleep/wake.
///
/// - `NSWorkspace.didActivateApplicationNotification` updates `frontmostApp` and calls
///   `onFrontmostAppChange` (only when the app actually changed).
/// - `NSWorkspace.willSleepNotification` calls `onWillSleep`, so the coordinator can release held
///   outputs and turn the LEDs off before sleep.
/// - `NSWorkspace.didWakeNotification` calls `onDidWake`, so the coordinator can resync LEDs and
///   blink timing.
///
/// `start()` and `stop()` are idempotent; `stop()` and `deinit` remove every observer.
@MainActor
public final class FrontmostAppMonitor {
    /// Reads the activated application from a `didActivateApplicationNotification`.
    public typealias ApplicationExtractor = @MainActor (Notification) -> ActiveApplicationInfo?
    /// Reads the frontmost application when monitoring starts.
    public typealias FrontmostApplicationProvider = @MainActor () -> ActiveApplicationInfo?

    /// The current frontmost application, or `nil` before `start()` or when unknown.
    public private(set) var frontmostApp: ActiveApplicationInfo?
    /// Called with the new frontmost app after it changed.
    public var onFrontmostAppChange: (@MainActor (ActiveApplicationInfo?) -> Void)?
    /// Called when the system is about to sleep.
    public var onWillSleep: (@MainActor () -> Void)?
    /// Called after the system woke up.
    public var onDidWake: (@MainActor () -> Void)?

    /// Whether notifications are observed.
    public var isRunning: Bool { observers.isActive }

    private let notificationCenter: NotificationCenter
    private let initialFrontmostApp: FrontmostApplicationProvider
    private let applicationExtractor: ApplicationExtractor
    /// Sendable so `deinit` (nonisolated) can remove the observers.
    private let observers: ObserverBag
    /// Identifies the current observation run; bumped by every `start()` and `stop()`, so a main
    /// queue hop queued by an earlier run never calls back.
    private var generation = 0

    /// - Parameters:
    ///   - notificationCenter: The center to observe (`NSWorkspace.shared.notificationCenter` in production).
    ///   - initialFrontmostApp: Reads the frontmost app at `start()`.
    ///   - applicationExtractor: Reads the activated app from a notification.
    public init(
        notificationCenter: NotificationCenter,
        initialFrontmostApp: @escaping FrontmostApplicationProvider,
        applicationExtractor: @escaping ApplicationExtractor = FrontmostAppMonitor.extractApplication(from:)
    ) {
        self.notificationCenter = notificationCenter
        self.initialFrontmostApp = initialFrontmostApp
        self.applicationExtractor = applicationExtractor
        self.observers = ObserverBag(notificationCenter: notificationCenter)
    }

    /// A monitor of the shared workspace.
    public convenience init() {
        self.init(
            notificationCenter: NSWorkspace.shared.notificationCenter,
            initialFrontmostApp: {
                NSWorkspace.shared.frontmostApplication.map(ActiveApplicationInfo.init)
            }
        )
    }

    deinit {
        observers.removeAll()
    }

    /// Reads `NSWorkspace.applicationUserInfoKey` from an activation notification.
    public static func extractApplication(from notification: Notification) -> ActiveApplicationInfo? {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else {
            return nil
        }
        return ActiveApplicationInfo(application)
    }

    /// Starts observing and reads the current frontmost app (without calling `onFrontmostAppChange`).
    /// Does nothing when already running.
    public func start() {
        guard !isRunning else { return }
        generation &+= 1
        frontmostApp = initialFrontmostApp()
        observe(NSWorkspace.didActivateApplicationNotification) { monitor, notification in
            monitor.handleActivation(notification)
        }
        observe(NSWorkspace.willSleepNotification) { monitor, _ in
            monitor.onWillSleep?()
        }
        observe(NSWorkspace.didWakeNotification) { monitor, _ in
            monitor.onDidWake?()
        }
    }

    /// Stops observing. `frontmostApp` keeps its last value. Does nothing when not running.
    public func stop() {
        generation &+= 1
        observers.removeAll()
    }

    private func handleActivation(_ notification: Notification) {
        let application = applicationExtractor(notification)
        guard application != frontmostApp else { return }
        frontmostApp = application
        onFrontmostAppChange?(application)
    }

    private func isCurrent(_ observedGeneration: Int) -> Bool {
        isRunning && generation == observedGeneration
    }

    private func observe(
        _ name: Notification.Name,
        _ handler: @escaping @MainActor (FrontmostAppMonitor, Notification) -> Void
    ) {
        // `queue: nil` delivers synchronously on the posting thread. NSWorkspace posts on the main
        // thread; anything else is forwarded to the main queue. The generation check drops a hop
        // that was queued before `stop()` (or before a `stop()`/`start()` cycle).
        let generation = generation
        let token = notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
            let delivery = NotificationDelivery(notification: notification)
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, self.isCurrent(generation) else { return }
                    handler(self, delivery.notification)
                }
            } else {
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(generation) else { return }
                    handler(self, delivery.notification)
                }
            }
        }
        observers.add(token)
    }
}

/// Carries a notification to the main actor. Handlers only read it there.
private struct NotificationDelivery: @unchecked Sendable {
    let notification: Notification
}

/// Observer tokens, removable from any thread (also from `deinit`).
private final class ObserverBag: @unchecked Sendable {
    private let notificationCenter: NotificationCenter
    private let lock = NSLock()
    private var tokens: [any NSObjectProtocol] = []

    init(notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
    }

    var isActive: Bool {
        lock.withLock { !tokens.isEmpty }
    }

    func add(_ token: any NSObjectProtocol) {
        lock.withLock { tokens.append(token) }
    }

    func removeAll() {
        let removed = lock.withLock {
            let current = tokens
            tokens.removeAll()
            return current
        }
        for token in removed {
            notificationCenter.removeObserver(token)
        }
    }
}
