// Stage 4.3 FrontmostAppMonitor and PermissionsMonitor, offline.
// Notifications go to an isolated NotificationCenter, and every permission check, request, and
// System Settings link is a fake: no TCC prompt, no System Settings window, no IOKit.

import AppKit
import Foundation
import SWSCKit
import Testing

@testable import SWSCRuntime

// MARK: - FrontmostAppMonitor

/// A notification center that counts removed observers.
private final class CountingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var removed = 0

    var removedCount: Int { lock.withLock { removed } }

    override func removeObserver(_ observer: Any) {
        lock.withLock { removed += 1 }
        super.removeObserver(observer)
    }
}

private enum AppFixtures {
    static let finder = ActiveApplicationInfo(
        bundleIdentifier: "com.apple.finder", localizedName: "Finder", processIdentifier: 100)
    static let game = ActiveApplicationInfo(
        bundleIdentifier: "com.example.game", localizedName: "Game", processIdentifier: 200)
    static let noBundle = ActiveApplicationInfo(bundleIdentifier: nil, localizedName: "tool", processIdentifier: 300)

    static let appKey = "app"

    /// Reads the fake app from `userInfo["app"]`.
    @MainActor
    static func extract(_ notification: Notification) -> ActiveApplicationInfo? {
        notification.userInfo?[appKey] as? ActiveApplicationInfo
    }

    static func activate(_ app: ActiveApplicationInfo?, in center: NotificationCenter) {
        center.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            userInfo: app.map { [appKey: $0] }
        )
    }
}

@MainActor
private final class MonitorRecorder {
    var changes: [ActiveApplicationInfo?] = []
    var sleeps = 0
    var wakes = 0

    func attach(to monitor: FrontmostAppMonitor) {
        monitor.onFrontmostAppChange = { [unowned self] in changes.append($0) }
        monitor.onWillSleep = { [unowned self] in sleeps += 1 }
        monitor.onDidWake = { [unowned self] in wakes += 1 }
    }
}

@Suite("FrontmostAppMonitor")
@MainActor
struct FrontmostAppMonitorTests {
    private func makeMonitor(
        center: NotificationCenter,
        initial: ActiveApplicationInfo? = AppFixtures.finder
    ) -> FrontmostAppMonitor {
        FrontmostAppMonitor(
            notificationCenter: center,
            initialFrontmostApp: { initial },
            applicationExtractor: AppFixtures.extract
        )
    }

    @Test("start() reads the initial app without a change callback; activations update and report it")
    func activation() {
        let center = NotificationCenter()
        let monitor = makeMonitor(center: center)
        let recorder = MonitorRecorder()
        recorder.attach(to: monitor)
        #expect(monitor.frontmostApp == nil)
        #expect(!monitor.isRunning)

        monitor.start()
        #expect(monitor.isRunning)
        #expect(monitor.frontmostApp == AppFixtures.finder)
        #expect(recorder.changes.isEmpty)

        AppFixtures.activate(AppFixtures.game, in: center)
        #expect(monitor.frontmostApp == AppFixtures.game)
        // Re-activating the same app is not a change.
        AppFixtures.activate(AppFixtures.game, in: center)
        AppFixtures.activate(AppFixtures.noBundle, in: center)
        AppFixtures.activate(nil, in: center)
        #expect(recorder.changes == [AppFixtures.game, AppFixtures.noBundle, nil])
        #expect(monitor.frontmostApp == nil)
    }

    @Test("Sleep and wake notifications call their callbacks without changing the frontmost app")
    func sleepAndWake() {
        let center = NotificationCenter()
        let monitor = makeMonitor(center: center)
        let recorder = MonitorRecorder()
        recorder.attach(to: monitor)
        monitor.start()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(recorder.sleeps == 1)
        #expect(recorder.wakes == 0)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(recorder.wakes == 2)
        #expect(recorder.changes.isEmpty)
        #expect(monitor.frontmostApp == AppFixtures.finder)
    }

    @Test("Notifications before start() or after stop() are ignored")
    func notRunning() {
        let center = NotificationCenter()
        let monitor = makeMonitor(center: center)
        let recorder = MonitorRecorder()
        recorder.attach(to: monitor)
        AppFixtures.activate(AppFixtures.game, in: center)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(monitor.frontmostApp == nil)

        monitor.start()
        monitor.stop()
        #expect(!monitor.isRunning)
        AppFixtures.activate(AppFixtures.game, in: center)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(recorder.changes.isEmpty)
        #expect(recorder.sleeps == 0)
        #expect(recorder.wakes == 0)
        #expect(monitor.frontmostApp == AppFixtures.finder)
    }

    @Test("Duplicate start() and stop() calls register and remove each observer once")
    func idempotentStartStop() {
        let center = CountingNotificationCenter()
        let monitor = makeMonitor(center: center)
        let recorder = MonitorRecorder()
        recorder.attach(to: monitor)
        monitor.start()
        monitor.start()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        #expect(recorder.sleeps == 1)

        monitor.stop()
        monitor.stop()
        #expect(center.removedCount == 3)

        // A restart observes again and re-reads the frontmost app.
        monitor.start()
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        #expect(recorder.wakes == 1)
        monitor.stop()
        #expect(center.removedCount == 6)
    }

    @Test("Releasing a running monitor removes its observers")
    func deinitRemovesObservers() {
        let center = CountingNotificationCenter()
        weak var weakMonitor: FrontmostAppMonitor?
        do {
            let monitor = makeMonitor(center: center)
            monitor.onWillSleep = { Issue.record("Callback of a released monitor ran") }
            monitor.start()
            weakMonitor = monitor
        }
        #expect(weakMonitor == nil)
        #expect(center.removedCount == 3)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
    }

    @Test("Off-main notifications hop to the main actor, and a hop queued before stop() is dropped")
    func offMainHopRespectsStop() async throws {
        let center = NotificationCenter()
        let monitor = makeMonitor(center: center)
        let recorder = MonitorRecorder()
        recorder.attach(to: monitor)
        monitor.start()

        // Running: an off-main post is delivered once the main queue drains.
        postOffMain(NSWorkspace.willSleepNotification, in: center)
        #expect(try await eventually { recorder.sleeps == 1 })

        // Queued before stop(): dropped.
        postOffMain(NSWorkspace.willSleepNotification, in: center)
        monitor.stop()
        try await drainMainQueue()
        #expect(recorder.sleeps == 1)

        // Queued before a stop()/start() cycle: dropped, while the new run still delivers.
        monitor.start()
        postOffMain(NSWorkspace.didWakeNotification, in: center)
        monitor.stop()
        monitor.start()
        try await drainMainQueue()
        #expect(recorder.wakes == 0)
        postOffMain(NSWorkspace.didWakeNotification, in: center)
        #expect(try await eventually { recorder.wakes == 1 })
        monitor.stop()
    }

    /// Posts from a background thread and returns once the observer queued its main-queue hop.
    private func postOffMain(_ name: Notification.Name, in center: NotificationCenter) {
        // `sync` on a global queue may run the block on the calling (main) thread, so post from a
        // real background thread and wait for it.
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(!Thread.isMainThread)
            center.post(name: name, object: nil)
            posted.signal()
        }
        posted.wait()
    }

    /// Lets already queued main-queue blocks run.
    private func drainMainQueue() async throws {
        try await Task.sleep(for: .milliseconds(30))
    }

    @Test("The default extractor reads NSWorkspace.applicationUserInfoKey")
    func defaultExtractor() {
        let current = NSRunningApplication.current
        let notification = Notification(
            name: NSWorkspace.didActivateApplicationNotification,
            userInfo: [NSWorkspace.applicationUserInfoKey: current]
        )
        let info = FrontmostAppMonitor.extractApplication(from: notification)
        #expect(info == ActiveApplicationInfo(current))
        #expect(info?.bundleIdentifier == current.bundleIdentifier)
        #expect(info?.localizedName == current.localizedName)
        #expect(
            FrontmostAppMonitor.extractApplication(
                from: Notification(name: NSWorkspace.didActivateApplicationNotification)
            ) == nil)
    }
}

// MARK: - PermissionsMonitor

/// Fake TCC state and a record of every system call.
@MainActor
private final class FakePermissionSystem {
    var inputMonitoring: InputMonitoringAccess = .unknown
    var accessibilityTrusted = false
    /// What a request changes the state to (simulating the user's answer to the prompt).
    var inputMonitoringAfterRequest: InputMonitoringAccess = .granted
    var accessibilityAfterRequest = true

    var checks = 0
    var inputMonitoringRequests = 0
    var accessibilityRequests = 0
    var openedURLs: [URL] = []

    func hooks(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) })
        -> PermissionsMonitor.SystemHooks
    {
        PermissionsMonitor.SystemHooks(
            checkInputMonitoring: { [unowned self] in
                checks += 1
                return inputMonitoring
            },
            requestInputMonitoring: { [unowned self] in
                inputMonitoringRequests += 1
                inputMonitoring = inputMonitoringAfterRequest
                return inputMonitoring == .granted
            },
            checkAccessibility: { [unowned self] in accessibilityTrusted },
            requestAccessibility: { [unowned self] in
                accessibilityRequests += 1
                accessibilityTrusted = accessibilityAfterRequest
                return accessibilityTrusted
            },
            openURL: { [unowned self] url in
                openedURLs.append(url)
                return true
            },
            sleep: sleep
        )
    }
}

/// Thread-safe record of what the polling sleeper saw.
private final class SleepProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var intervals: [Duration] = []
    private var cancellations = 0

    var requestedIntervals: [Duration] { lock.withLock { intervals } }
    var cancelled: Int { lock.withLock { cancellations } }

    /// Records the interval, then sleeps `actual` (cancellable).
    func sleeper(actual: Duration) -> @Sendable (Duration) async throws -> Void {
        { [self] interval in
            lock.withLock { intervals.append(interval) }
            do {
                try await Task.sleep(for: actual)
            } catch {
                lock.withLock { cancellations += 1 }
                throw error
            }
        }
    }
}

/// Waits (up to about 5 s) for `condition`, yielding to the polling task.
@MainActor
private func eventually(_ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@Suite("PermissionsMonitor")
@MainActor
struct PermissionsMonitorTests {
    @Test("refresh() maps both checks into a snapshot and never requests")
    func refresh() {
        let system = FakePermissionSystem()
        let monitor = PermissionsMonitor(hooks: system.hooks())
        #expect(monitor.snapshot == .unknown)
        #expect(!monitor.snapshot.allGranted)

        #expect(monitor.refresh() == PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .notTrusted))
        system.inputMonitoring = .denied
        #expect(monitor.refresh() == PermissionsSnapshot(inputMonitoring: .denied, accessibility: .notTrusted))
        system.inputMonitoring = .granted
        system.accessibilityTrusted = true
        let granted = monitor.refresh()
        #expect(granted == PermissionsSnapshot(inputMonitoring: .granted, accessibility: .trusted))
        #expect(granted.allGranted)
        #expect(granted.guidance.isEmpty)
        #expect(system.inputMonitoringRequests == 0)
        #expect(system.accessibilityRequests == 0)
        #expect(system.openedURLs.isEmpty)
    }

    @Test(
        "allGranted needs both permissions",
        arguments: [
            (InputMonitoringAccess.granted, AccessibilityStatus.trusted, true),
            (.granted, .notTrusted, false),
            (.granted, .unknown, false),
            (.denied, .trusted, false),
            (.unknown, .trusted, false),
        ])
    func allGranted(_ input: InputMonitoringAccess, _ accessibility: AccessibilityStatus, _ expected: Bool) {
        #expect(PermissionsSnapshot(inputMonitoring: input, accessibility: accessibility).allGranted == expected)
    }

    @Test("onChange fires only when the snapshot changes")
    func onChangeDeduplicates() {
        let system = FakePermissionSystem()
        let monitor = PermissionsMonitor(hooks: system.hooks())
        var changes: [PermissionsSnapshot] = []
        monitor.onChange = { changes.append($0) }
        monitor.refresh()
        monitor.refresh()
        system.accessibilityTrusted = true
        monitor.refresh()
        monitor.refresh()
        system.accessibilityTrusted = false
        monitor.refresh()
        #expect(
            changes == [
                PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .notTrusted),
                PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .trusted),
                PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .notTrusted),
            ])
        #expect(system.checks == 5)
    }

    @Test("Requests call their hook once and refresh the snapshot")
    func requests() {
        let system = FakePermissionSystem()
        let monitor = PermissionsMonitor(hooks: system.hooks())
        var changes: [PermissionsSnapshot] = []
        monitor.onChange = { changes.append($0) }

        let afterInput = monitor.requestInputMonitoring()
        #expect(system.inputMonitoringRequests == 1)
        #expect(system.accessibilityRequests == 0)
        #expect(afterInput == PermissionsSnapshot(inputMonitoring: .granted, accessibility: .notTrusted))

        system.accessibilityAfterRequest = false
        #expect(monitor.requestAccessibility() == afterInput)
        system.accessibilityAfterRequest = true
        let afterAccessibility = monitor.requestAccessibility()
        #expect(system.accessibilityRequests == 2)
        #expect(afterAccessibility.allGranted)
        #expect(changes == [afterInput, afterAccessibility])

        system.inputMonitoringAfterRequest = .denied
        #expect(monitor.requestInputMonitoring().inputMonitoring == .denied)
    }

    @Test("Deep links open the Input Monitoring and Accessibility panes")
    func deepLinks() {
        let system = FakePermissionSystem()
        let monitor = PermissionsMonitor(hooks: system.hooks())
        #expect(monitor.openInputMonitoringSettings())
        #expect(monitor.openAccessibilitySettings())
        #expect(
            system.openedURLs.map(\.absoluteString) == [
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            ])
        #expect(PermissionsMonitor.inputMonitoringSettingsURL.scheme == "x-apple.systempreferences")
        #expect(PermissionsMonitor.accessibilityPromptOptionKey == "AXTrustedCheckOptionPrompt")
    }

    @Test("Guidance names OpenSWSC, not a terminal, for each missing permission")
    func guidance() throws {
        #expect(PermissionsMonitor.inputMonitoringGuidance(for: .granted) == nil)
        #expect(PermissionsMonitor.accessibilityGuidance(for: .trusted) == nil)
        #expect(PermissionsMonitor.accessibilityGuidance(for: .unknown) == nil)
        for access in [InputMonitoringAccess.denied, .unknown] {
            let text = try #require(PermissionsMonitor.inputMonitoringGuidance(for: access))
            #expect(text.contains("OpenSWSC"))
            #expect(text.contains("Input Monitoring"))
            #expect(!text.localizedCaseInsensitiveContains("terminal"))
            #expect(text != access.guidance)
        }
        let accessibility = try #require(PermissionsMonitor.accessibilityGuidance(for: .notTrusted))
        #expect(accessibility.contains("OpenSWSC"))
        #expect(accessibility.contains("Accessibility"))

        let snapshot = PermissionsSnapshot(inputMonitoring: .denied, accessibility: .notTrusted)
        #expect(
            snapshot.guidance
                == [
                    PermissionsMonitor.inputMonitoringGuidance(for: .denied),
                    PermissionsMonitor.accessibilityGuidance(for: .notTrusted),
                ].compactMap { $0 })
        #expect(PermissionsSnapshot(inputMonitoring: .granted, accessibility: .notTrusted).guidance == [accessibility])
    }

    @Test("Polling refreshes at once and then periodically, reporting a grant made in System Settings")
    func pollingPicksUpGrant() async throws {
        let system = FakePermissionSystem()
        let probe = SleepProbe()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .milliseconds(1))))
        var changes: [PermissionsSnapshot] = []
        monitor.onChange = { changes.append($0) }

        monitor.startPolling(interval: .seconds(1))
        #expect(monitor.isPolling)
        #expect(changes == [PermissionsSnapshot(inputMonitoring: .unknown, accessibility: .notTrusted)])

        system.inputMonitoring = .granted
        system.accessibilityTrusted = true
        #expect(try await eventually { changes.count == 2 })
        #expect(changes.last?.allGranted == true)
        #expect(probe.requestedIntervals.allSatisfy { $0 == .seconds(1) })
        #expect(system.inputMonitoringRequests == 0)
        #expect(system.accessibilityRequests == 0)

        monitor.stopPolling()
        #expect(!monitor.isPolling)
        let checksAfterStop = system.checks
        try await Task.sleep(for: .milliseconds(30))
        #expect(system.checks <= checksAfterStop + 1)
        #expect(changes.count == 2)
    }

    @Test("stopPolling() cancels the pending sleep; the interval is clamped to 100 ms")
    func stopCancels() async throws {
        let system = FakePermissionSystem()
        let probe = SleepProbe()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .seconds(3600))))
        monitor.startPolling(interval: .zero)
        #expect(try await eventually { probe.requestedIntervals.count == 1 })
        #expect(probe.requestedIntervals == [.milliseconds(100)])
        monitor.stopPolling()
        monitor.stopPolling()
        #expect(try await eventually { probe.cancelled == 1 })
        #expect(system.checks == 1)
    }

    @Test("Restarting polling cancels the previous task")
    func restartCancelsPrevious() async throws {
        let system = FakePermissionSystem()
        let probe = SleepProbe()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .seconds(3600))))
        monitor.startPolling(interval: .seconds(1))
        #expect(try await eventually { probe.requestedIntervals.count == 1 })
        monitor.startPolling(interval: .seconds(5))
        #expect(try await eventually { probe.cancelled == 1 && probe.requestedIntervals.count == 2 })
        #expect(probe.requestedIntervals == [.seconds(1), .seconds(5)])
        monitor.stopPolling()
        #expect(try await eventually { probe.cancelled == 2 })
    }

    @Test("stopPolling() from onChange during the initial refresh leaves no task running")
    func stopFromInitialOnChange() async throws {
        let system = FakePermissionSystem()
        system.inputMonitoring = .granted
        system.accessibilityTrusted = true
        let probe = SleepProbe()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .seconds(3600))))
        monitor.onChange = { [unowned monitor] snapshot in
            if snapshot.allGranted { monitor.stopPolling() }
        }

        monitor.startPolling(interval: .milliseconds(100))

        #expect(monitor.snapshot.allGranted)
        #expect(!monitor.isPolling)
        // The cancelled task either never sleeps or is cancelled inside its first sleep.
        try await Task.sleep(for: .milliseconds(30))
        #expect(probe.cancelled == probe.requestedIntervals.count)
        #expect(system.checks == 1)
        #expect(!monitor.isPolling)
    }

    @Test("startPolling() from onChange during the initial refresh replaces the task cleanly")
    func restartFromInitialOnChange() async throws {
        let system = FakePermissionSystem()
        let probe = SleepProbe()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .seconds(3600))))
        var restarted = false
        monitor.onChange = { [unowned monitor] _ in
            guard !restarted else { return }
            restarted = true
            monitor.startPolling(interval: .seconds(5))
        }

        monitor.startPolling(interval: .seconds(1))

        #expect(restarted)
        #expect(monitor.isPolling)
        // Only the replacement keeps sleeping; the first task was cancelled before or in its sleep.
        #expect(try await eventually { probe.requestedIntervals.contains(.seconds(5)) })
        try await Task.sleep(for: .milliseconds(30))
        #expect(probe.cancelled == probe.requestedIntervals.count - 1)
        #expect(probe.requestedIntervals.last == .seconds(5))

        monitor.stopPolling()
        #expect(!monitor.isPolling)
        #expect(try await eventually { probe.cancelled == probe.requestedIntervals.count })
    }

    @Test("A sleeper that throws unexpectedly ends polling and clears isPolling")
    func sleeperFailureEndsPolling() async throws {
        struct SleeperFailure: Error {}
        let system = FakePermissionSystem()
        let monitor = PermissionsMonitor(hooks: system.hooks(sleep: { _ in throw SleeperFailure() }))
        monitor.startPolling(interval: .seconds(1))
        #expect(try await eventually { !monitor.isPolling })
        #expect(system.checks == 1)

        // A later start still works and a later stop is harmless.
        monitor.startPolling(interval: .seconds(1))
        #expect(try await eventually { !monitor.isPolling })
        monitor.stopPolling()
        #expect(system.checks == 2)
    }

    @Test("Releasing a polling monitor cancels its task")
    func deinitCancels() async throws {
        let system = FakePermissionSystem()
        let probe = SleepProbe()
        weak var weakMonitor: PermissionsMonitor?
        do {
            let monitor = PermissionsMonitor(hooks: system.hooks(sleep: probe.sleeper(actual: .seconds(3600))))
            monitor.startPolling()
            weakMonitor = monitor
            // Release while the task is inside its sleep.
            #expect(try await eventually { probe.requestedIntervals.count == 1 })
        }
        #expect(weakMonitor == nil)
        #expect(try await eventually { probe.cancelled == 1 })
    }
}
