// Wires the controller session, the mapping engine, and every output into one main-actor runtime (Stage 4.5).
// Source of truth: `docs/architecture.md` (Sections 3, 4, 5.1, 5.2, 5.3) and `docs/profile-schema.md`.
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, or SwiftUI.

import Foundation
import SWSCKit

/// The OpenSWSC runtime: `DeviceSessionManager` -> `MappingEngine` -> (`EventSynthesizing`, `MacroRunner`,
/// `ContinuousAxisTicker`, LED sync), driven by `FrontmostAppMonitor`, `ProfileResolver`, and
/// `PermissionsMonitor`, and observed through `RuntimeSnapshot`.
///
/// **Accessibility.** The blocked state is reconciled from the live status (the synthesizer's check and the
/// monitored permission) on `start()`, wake, every permission change, `refreshPermissions()`, and
/// `requestAccessibility()`, and is entered at once when a synthesis request, a ticker tick, or a macro step is
/// refused. While blocked, nothing is pressed: press-type actions (including the re-press of a continuous
/// `holdMouseButton`) are not dispatched, the ticker is stopped, and macros are cancelled; releases still go
/// out. A refused press re-checks the status, so access that comes back between two permission polls is
/// noticed on the next control press. Leaving the blocked state resyncs the engine with the controller
/// (held buttons stay inert, a still-deflected continuous drag presses its button again).
///
/// **Pipeline.** Every engine call goes through one path: perform `EngineOutput.actions` strictly in order,
/// feed the continuous axes to the ticker, write the engine's LED state, re-arm the one-shot deadline timer
/// for `MappingEngine.nextDeadline` (so a trailing `Shift` release debounce or a puck suppression window
/// commits without another Input Report), then publish the snapshot.
///
/// **Safety boundaries.** Disconnect, sleep, pause, a profile change (frontmost app, manual pin, profile or
/// settings update), a physical profile switch move, a `RecButtonMode` change, Accessibility revocation, and
/// `stop()` all end in the same state: the engine emits the exact release of every hold, running macros are
/// cancelled, the ticker stops (its remainders are cleared), the deadline timer is re-armed or cancelled,
/// and `EventSynthesizing.releaseAll()` runs as a final safety net, so no key or mouse button can stay down.
///
/// **Time.** The scheduler and the clock are injected and shared by the deadline timer, the ticker, and
/// `MacroRunner`, so tests drive every timeline on one virtual clock.
///
/// **Re-entrancy.** Snapshot notifications are deferred until the outermost entry point finishes and are
/// deduplicated, so `onSnapshotChange` may call any method (for example `stop()` or `setPaused(true)`).
@MainActor
public final class RuntimeCoordinator {  // swiftlint:disable:this type_body_length
    // MARK: Public state

    /// The latest published state.
    public private(set) var snapshot: RuntimeSnapshot = .initial
    /// Called once per distinct snapshot, after the change that produced it is complete.
    public var onSnapshotChange: (@MainActor (RuntimeSnapshot) -> Void)?
    /// Called when on-the-fly `REC` recording commits a new macro. The app wires this to persist via
    /// `ProfileStore` and call `updateProfiles(_:)`; when `nil`, the coordinator updates its in-memory
    /// `collection.profiles` directly.
    public var onRecordedMacroCommit: (@MainActor (MacroRecordingTarget, MacroDefinition) -> MacroCommitResult)?
    /// `true` between `start()` and `stop()`.
    public private(set) var isRunning = false
    /// The profiles and settings in use.
    public private(set) var collection: ProfileCollection
    /// The profile pinned by the user (automatic switching is off while it is set).
    public private(set) var manualPinnedProfileID: UUID?

    /// The global settings in use.
    public var settings: AppSettings { collection.settings }

    // MARK: Components

    let session: DeviceSessionManager
    let synthesizer: any EventSynthesizing
    let macroRunner: MacroRunner
    let macroRecordingCoordinator: MacroRecordingCoordinator
    let ticker: ContinuousAxisTicker
    let frontmostAppMonitor: FrontmostAppMonitor
    let permissionsMonitor: PermissionsMonitor
    let profileResolver: ProfileResolver
    private let scheduler: any MacroScheduling
    private let now: @MainActor () -> ContinuousClock.Instant
    private let permissionPollingInterval: Duration?

    // MARK: Runtime state

    private(set) var engine: MappingEngine
    private var resolutionReason: ProfileResolutionReason
    private var frontmostApp: ActiveApplicationInfo?
    /// The latest Input Report of the current connection (`nil` while disconnected, suspended, or stopped).
    private var lastReport: InputReport?
    private var isSuspendedForSleep = false
    /// `true` while event synthesis is blocked by missing Accessibility access: set by the first refused
    /// request or a failed check (so the cleanup runs once per revocation), cleared by a check that passes.
    private(set) var isAccessibilityBlocked = false
    private var lastPermissions: PermissionsSnapshot = .unknown

    private var deadlineWork: (any MacroScheduledWork)?
    private var deadlineGeneration = 0
    private var blinkTestWork: (any MacroScheduledWork)?
    private var blinkTestGeneration = 0
    private var isBlinkTestRunning = false
    /// Bumped by every safety boundary, so an output whose dispatch triggered a nested boundary stops.
    private var boundaryEpoch = 0

    private var batchDepth = 0
    private var isNotifying = false
    private var lastNotified: RuntimeSnapshot

    // MARK: Init

    /// A fully injectable coordinator (tests pass fakes for every system dependency).
    ///
    /// - Parameters:
    ///   - collection: The profiles and settings to start with.
    ///   - transport: The HID transport for `DeviceSessionManager`.
    ///   - synthesizer: The keyboard and mouse output (shared by the dispatcher, macros, and the ticker).
    ///   - frontmostAppMonitor: Frontmost app, sleep, and wake notifications.
    ///   - permissionsMonitor: Input Monitoring and Accessibility checks.
    ///   - profileResolver: Selects the active profile.
    ///   - scheduler: Runs the deadline timer, ticker ticks, and macro delays.
    ///   - now: The clock for the deadline timer, the ticker, and the session.
    ///   - tickerConfiguration: Tick interval and base rates of the continuous axes.
    ///   - zeroDelayRepeatInterval: `MacroRunner`'s pause between repeat iterations without delays.
    ///   - permissionPollingInterval: How often permissions are re-checked while running; `nil` checks only
    ///     on `start()`, wake, and explicit refreshes.
    public init(
        collection: ProfileCollection = ProfileCollection(),
        transport: any HIDDeviceTransport,
        synthesizer: any EventSynthesizing,
        frontmostAppMonitor: FrontmostAppMonitor,
        permissionsMonitor: PermissionsMonitor,
        profileResolver: ProfileResolver = ProfileResolver(),
        globalKeyRecorder: (any GlobalKeyRecording)? = nil,
        scheduler: any MacroScheduling = TaskMacroScheduler(),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now },
        tickerConfiguration: ContinuousAxisTicker.Configuration = .default,
        zeroDelayRepeatInterval: Duration = .milliseconds(10),
        permissionPollingInterval: Duration? = .seconds(2)
    ) {
        let settings = collection.settings
        self.collection = collection
        self.synthesizer = synthesizer
        self.frontmostAppMonitor = frontmostAppMonitor
        self.permissionsMonitor = permissionsMonitor
        self.profileResolver = profileResolver
        self.scheduler = scheduler
        self.now = now
        self.permissionPollingInterval = permissionPollingInterval
        let resolution = profileResolver.resolve(collection: collection, activeBundleID: nil)
        resolutionReason = resolution.reason
        let engine = MappingEngine(
            profile: resolution.profile,
            globalTuning: settings.globalTuning,
            ledSettings: settings.ledSettings,
            recButtonMode: settings.recButtonMode
        )
        self.engine = engine
        // Seeded with the profile's indicators, so they show even when the first GetReport fails.
        session = DeviceSessionManager(
            transport: transport,
            openMode: settings.hidOpenMode,
            blinkTiming: settings.ledSettings.blinkTimingReport,
            ledState: engine.leds,
            now: now
        )
        macroRunner = MacroRunner(
            synthesizer: synthesizer,
            scheduler: scheduler,
            zeroDelayRepeatInterval: zeroDelayRepeatInterval
        )
        macroRecordingCoordinator = MacroRecordingCoordinator(
            settings: settings.macroRecordingSettings,
            recorder: globalKeyRecorder ?? LiveGlobalKeyRecorder(now: now),
            scheduler: scheduler,
            now: now
        )
        ticker = ContinuousAxisTicker(
            synthesizer: synthesizer,
            scheduler: scheduler,
            configuration: tickerConfiguration,
            now: now
        )
        lastNotified = .initial
        wireCallbacks()
        snapshot = makeSnapshot()
        lastNotified = snapshot
    }

    /// The production runtime: the live HID transport, `CGEventSynthesizer`, the shared workspace, and the
    /// real permission checks.
    public convenience init(collection: ProfileCollection) {
        self.init(
            collection: collection,
            transport: LiveHIDDeviceTransport(),
            synthesizer: CGEventSynthesizer(),
            frontmostAppMonitor: FrontmostAppMonitor(),
            permissionsMonitor: PermissionsMonitor()
        )
    }

    // MARK: Lifecycle

    /// Starts monitoring the frontmost app and permissions, resolves the profile, and connects to the
    /// controller. No-op while running.
    public func start() {
        guard !isRunning else { return }
        batch {
            isRunning = true
            isSuspendedForSleep = false
            isAccessibilityBlocked = false
            frontmostAppMonitor.start()
            frontmostApp = frontmostAppMonitor.frontmostApp
            reResolveProfile()
            if let permissionPollingInterval {
                permissionsMonitor.startPolling(interval: permissionPollingInterval)
            } else {
                permissionsMonitor.refresh()
            }
            // Before connecting, so a denied Accessibility already blocks the initial sync.
            reconcileAccessibility()
            guard isRunning else { return }
            cancelBlinkTestTimer()
            // The desired LEDs may be stale after `stop()`; they also apply when the first GetReport fails.
            session.setLEDState(engine.leds)
            session.start()
        }
    }

    /// Releases everything, stops every monitor, turns the LEDs off (per
    /// `LEDSettings.turnOffLEDsOnQuitOrSleep`), closes the controller, and publishes the final snapshot.
    /// Idempotent.
    public func stop() {
        guard isRunning else { return }
        batch {
            isRunning = false
            cancelBlinkTestTimer()
            frontmostAppMonitor.stop()
            permissionsMonitor.stopPolling()
            lastReport = nil
            if collection.settings.ledSettings.turnOffLEDsOnQuitOrSleep {
                // LEDs off and the controller closed first: the boundary's LED update then only records the
                // desired state, so the base-layer indicators never flash before going dark.
                session.stop(turnOffLEDs: true)
                runBoundary { $0.reset() }
                macroRecordingCoordinator.cancel(reason: .stopped)
            } else {
                runBoundary { $0.reset() }
                macroRecordingCoordinator.cancel(reason: .stopped)
                session.stop(turnOffLEDs: false)
            }
            isSuspendedForSleep = false
            isAccessibilityBlocked = false
        }
    }

    // MARK: Pause

    /// Pauses (a safety boundary; LEDs off) or resumes mapping. Controls held across a resume stay inert
    /// until released.
    public func setPaused(_ paused: Bool) {
        guard paused != engine.isPaused else { return }
        batch {
            if paused {
                cancelBlinkTestTimer()
                runBoundary { $0.setPaused(true) }
                macroRecordingCoordinator.cancel(reason: .paused)
            } else {
                apply(engine.setPaused(false))
            }
        }
    }

    /// Flips `isPaused`.
    public func togglePaused() {
        setPaused(!engine.isPaused)
    }

    // MARK: Profiles and settings

    /// Pins a profile (turning automatic switching off) or clears the pin with `nil`. A pin to an unknown
    /// profile is refused. Returns whether the pin was accepted.
    @discardableResult
    public func setManualProfilePin(_ profileID: UUID?) -> Bool {
        if let profileID, collection.profile(withID: profileID) == nil { return false }
        batch {
            manualPinnedProfileID = profileID
            reResolveProfile()
        }
        return true
    }

    /// Replaces the profile list (for example after an edit). A different resolved profile, or an edited
    /// version of the active one, is a safety boundary. A pin to a removed profile is cleared.
    public func updateProfiles(_ profiles: [Profile]) {
        batch {
            collection.profiles = profiles
            if let pinned = manualPinnedProfileID, collection.profile(withID: pinned) == nil {
                manualPinnedProfileID = nil
            }
            reResolveProfile()
        }
    }

    /// Applies new global settings live: LED policy and blink timing, `recButtonMode` (a boundary when it
    /// changes), `globalTuning`, `defaultProfileID`, `ignoreSelfAppForAutoSwitch` (a boundary when the
    /// resolved profile changes), and `hidOpenMode` (reopens the controller).
    public func updateSettings(_ newSettings: AppSettings) {
        batch {
            let old = collection.settings
            collection.settings = newSettings
            if newSettings.ledSettings != old.ledSettings {
                session.setBlinkTiming(newSettings.ledSettings.blinkTimingReport)
                apply(engine.setLEDSettings(newSettings.ledSettings))
            }
            if newSettings.macroRecordingSettings != old.macroRecordingSettings {
                macroRecordingCoordinator.updateSettings(newSettings.macroRecordingSettings)
            }
            let recModeDisabled =
                newSettings.recButtonMode != old.recButtonMode
                && newSettings.recButtonMode != .macroRecorder
            if newSettings.recButtonMode != old.recButtonMode {
                runBoundary { $0.setRecButtonMode(newSettings.recButtonMode) }
            }
            reResolveProfile(recordingCancelReason: recModeDisabled ? .recModeChanged : .profileChanged)
            if recModeDisabled {
                macroRecordingCoordinator.cancel(reason: .recModeChanged)
            }
            if newSettings.hidOpenMode != old.hidOpenMode {
                session.setOpenMode(newSettings.hidOpenMode)
            }
        }
    }

    // MARK: Device and permissions

    /// Retries opening the controller after a failure.
    public func retryDeviceConnect() {
        batch { session.retryConnect() }
    }

    /// All seven hardware LEDs (`Button 1...6` amber and `REC` red) set to firmware-valid `fastBlink` (`2`).
    static let blinkTestLEDState: LEDStateReport = LEDPolicyEvaluator.report(
        from: Array(repeating: .fastBlink, count: HardwareConstants.ledSlotCount)
    )

    /// `true` while a temporary hardware LED blink test is active.
    public var isBlinkTestActive: Bool { isBlinkTestRunning }

    /// Cancels an active on-the-fly macro recording session cleanly without modifying any binding.
    public func cancelMacroRecording() {
        batch {
            macroRecordingCoordinator.cancel(reason: .userCancelled)
        }
    }

    /// Clears the last on-the-fly macro recording status notice.
    public func dismissMacroRecordingNotice() {
        batch {
            macroRecordingCoordinator.dismissNotice()
        }
    }

    /// Temporarily blinks every hardware LED (`Button 1...6` amber and `REC` red) using the current
    /// `LEDSettings` blink cadence, then restores the normal LED state after `duration`.
    ///
    /// Calling again while active restarts the timer. Returns `false` (no-op) when stopped, sleeping,
    /// paused, recording a macro, disconnected, or `duration <= .zero`.
    @discardableResult
    public func startBlinkTest(duration: Duration = .seconds(3)) -> Bool {
        guard isRunning, !isSuspendedForSleep, !engine.isPaused,
            !macroRecordingCoordinator.isActive, session.state.isConnected, duration > .zero
        else {
            return false
        }
        batch {
            cancelBlinkTestTimer()
            isBlinkTestRunning = true
            session.setBlinkTiming(collection.settings.ledSettings.blinkTimingReport)
            session.setLEDState(Self.blinkTestLEDState)
            let generation = blinkTestGeneration
            let work = scheduler.schedule(after: duration) { [weak self] in
                guard let self, self.blinkTestGeneration == generation else { return }
                self.blinkTestWork = nil
                self.isBlinkTestRunning = false
                self.batch {
                    self.syncDesiredLEDState()
                }
            }
            if isBlinkTestRunning {
                blinkTestWork = work
            }
        }
        return true
    }

    /// Ends an active hardware blink test early and restores the normal LED state. No-op when idle.
    public func stopBlinkTest() {
        guard isBlinkTestRunning else { return }
        batch {
            cancelBlinkTestTimer()
            syncDesiredLEDState()
        }
    }

    /// Re-checks both permissions without prompting.
    @discardableResult
    public func refreshPermissions() -> PermissionsSnapshot {
        var result = PermissionsSnapshot.unknown
        batch {
            result = permissionsMonitor.refresh()
            reconcileAccessibility()
        }
        return result
    }

    /// Requests Input Monitoring (may show the macOS prompt). Call only from an explicit user action.
    @discardableResult
    public func requestInputMonitoring() -> PermissionsSnapshot {
        var result = PermissionsSnapshot.unknown
        batch { result = permissionsMonitor.requestInputMonitoring() }
        return result
    }

    /// Requests Accessibility (may show the macOS prompt). Call only from an explicit user action.
    @discardableResult
    public func requestAccessibility() -> PermissionsSnapshot {
        var result = PermissionsSnapshot.unknown
        batch {
            result = permissionsMonitor.requestAccessibility()
            reconcileAccessibility()
        }
        return result
    }

    /// Opens System Settings > Privacy & Security > Input Monitoring.
    @discardableResult
    public func openInputMonitoringSettings() -> Bool {
        permissionsMonitor.openInputMonitoringSettings()
    }

    /// Opens System Settings > Privacy & Security > Accessibility.
    @discardableResult
    public func openAccessibilitySettings() -> Bool {
        permissionsMonitor.openAccessibilitySettings()
    }

    // MARK: - Wiring

    private func wireCallbacks() {
        session.onStateChange = { [weak self] _ in
            self?.batch {}
        }
        session.onWarning = { [weak self] _ in
            self?.batch {}
        }
        session.onInitialReport = { [weak self] report, instant in
            self?.handleInitialReport(report, at: instant)
        }
        session.onInputReport = { [weak self] report, instant in
            self?.handleInputReport(report, at: instant)
        }
        session.onDisconnected = { [weak self] _, _ in
            self?.handleDisconnected()
        }
        macroRunner.onActiveButtonsChange = { [weak self] buttons in
            self?.handleActiveMacroButtons(buttons)
        }
        macroRecordingCoordinator.onStateChange = { [weak self] _ in
            self?.handleMacroRecordingStateChange()
        }
        macroRecordingCoordinator.onCommitMacro = { [weak self] target, macro in
            self?.handleCommitRecordedMacro(target: target, macro: macro) ?? .failed("Runtime is unavailable.")
        }
        ticker.onAccessibilityNotTrusted = { [weak self] in
            self?.handleAccessibilityNotTrusted()
        }
        frontmostAppMonitor.onFrontmostAppChange = { [weak self] app in
            self?.handleFrontmostApp(app)
        }
        frontmostAppMonitor.onWillSleep = { [weak self] in
            self?.handleWillSleep()
        }
        frontmostAppMonitor.onDidWake = { [weak self] in
            self?.handleDidWake()
        }
        permissionsMonitor.onChange = { [weak self] permissions in
            self?.handlePermissions(permissions)
        }
    }

    // MARK: - Event handlers

    private func handleInitialReport(_ report: InputReport, at instant: ContinuousClock.Instant) {
        guard isRunning, !isSuspendedForSleep else { return }
        batch {
            lastReport = report
            // Blink timing first, so mapped blinking LEDs never start with a stale cadence. The session's
            // own post-sync writes are then skipped as duplicates.
            session.setBlinkTiming(collection.settings.ledSettings.blinkTimingReport)
            runBoundary { $0.synchronize(with: report, at: instant) }
        }
    }

    private func handleInputReport(_ report: InputReport, at instant: ContinuousClock.Instant) {
        guard isRunning, !isSuspendedForSleep else { return }
        batch {
            lastReport = report
            let output = engine.process(report: report, at: instant)
            apply(output)
            processRecordingEdges(from: output)
        }
    }

    private func handleDisconnected() {
        batch {
            lastReport = nil
            cancelBlinkTestTimer()
            // During `stop()`, the boundary and recording cancellation are handled by `stop()` itself.
            guard isRunning else { return }
            runBoundary { $0.reset() }
            macroRecordingCoordinator.cancel(reason: .deviceDisconnected)
        }
    }

    private func handleActiveMacroButtons(_ buttons: Set<MappableButton>) {
        batch {
            engine.activeMacroButtons = buttons
            if synthesizer.accessibilityStatus == .notTrusted {
                // A macro step was refused (for example after a delay step): clean up the other holds and the
                // ticker now, not at the next permission poll.
                handleAccessibilityNotTrusted()
            }
            syncDesiredLEDState()
        }
    }

    private func handleFrontmostApp(_ app: ActiveApplicationInfo?) {
        batch {
            frontmostApp = app
            reResolveProfile()
        }
    }

    private func handleWillSleep() {
        guard isRunning, !isSuspendedForSleep else { return }
        batch {
            isSuspendedForSleep = true
            lastReport = nil
            cancelBlinkTestTimer()
            if collection.settings.ledSettings.turnOffLEDsOnQuitOrSleep {
                // LEDs off and writes deferred first, so the boundary's LED update writes nothing until wake.
                session.prepareForSleep(turnOffLEDs: true)
                runBoundary { $0.reset() }
                macroRecordingCoordinator.cancel(reason: .systemSleep)
            } else {
                runBoundary { $0.reset() }
                macroRecordingCoordinator.cancel(reason: .systemSleep)
                session.prepareForSleep(turnOffLEDs: false)
            }
        }
    }

    private func handleDidWake() {
        guard isRunning else { return }
        batch {
            isSuspendedForSleep = false
            permissionsMonitor.refresh()
            // Before the resync, so a revocation during sleep blocks it.
            reconcileAccessibility()
            guard isRunning else { return }
            // Re-reads the controller state (`onInitialReport` -> `synchronize`) and re-applies blink timing
            // and LEDs, or reconnects.
            session.handleWake()
        }
    }

    private func handlePermissions(_ permissions: PermissionsSnapshot) {
        batch {
            let previous = lastPermissions
            lastPermissions = permissions
            reconcileAccessibility()
            if macroRecordingCoordinator.isActive {
                let missingInput = permissions.inputMonitoring != .granted
                let missingAccessibility = permissions.accessibility != .trusted || isAccessibilityBlocked
                if missingInput || missingAccessibility {
                    macroRecordingCoordinator.cancel(
                        reason: .permissionsMissing(
                            missingInputMonitoring: missingInput,
                            missingAccessibility: missingAccessibility
                        ))
                }
            }
            if isRunning, previous.inputMonitoring != .granted, permissions.inputMonitoring == .granted,
                case .error = session.state
            {
                session.retryConnect()
            }
        }
    }

    // MARK: - Accessibility

    /// `true` when either the synthesizer's live check or the monitored permission reports `.notTrusted`.
    private func isAccessibilityRefused() -> Bool {
        synthesizer.refreshAccessibilityStatus() == .notTrusted
            || permissionsMonitor.snapshot.accessibility == .notTrusted
    }

    /// Brings `isAccessibilityBlocked` in line with the live status: blocks (with the safety cleanup) or
    /// resumes. Not needed while stopped (`start()` reconciles).
    private func reconcileAccessibility() {
        guard isRunning else { return }
        if isAccessibilityRefused() {
            handleAccessibilityNotTrusted()
        } else {
            resumeAfterAccessibilityGrant()
        }
    }

    /// Runs the safety cleanup once per revocation: macros, ticker, holds, and `releaseAll()`. Holds are
    /// released through a boundary sync with the current controller state, so the snapshot keeps showing
    /// the held controls; the sync's re-press of a continuous `holdMouseButton` is not dispatched while
    /// blocked.
    private func handleAccessibilityNotTrusted() {
        guard !isAccessibilityBlocked else { return }
        isAccessibilityBlocked = true
        batch {
            let report = session.state.isConnected ? lastReport : nil
            let instant = now()
            runBoundary { engine in
                if let report {
                    engine.synchronize(with: report, at: instant)
                } else {
                    engine.reset()
                }
            }
            if macroRecordingCoordinator.isActive {
                macroRecordingCoordinator.cancel(
                    reason: .permissionsMissing(
                        missingInputMonitoring: permissionsMonitor.snapshot.inputMonitoring != .granted,
                        missingAccessibility: true
                    ))
            }
        }
    }

    /// Leaves the blocked state. While connected, a resync boundary makes the engine match what is really
    /// held (nothing): held buttons stay inert until released, and a still-deflected continuous
    /// `holdMouseButton` presses its button again, so the ticker resumes button-matched dragging.
    private func resumeAfterAccessibilityGrant() {
        guard isAccessibilityBlocked else { return }
        isAccessibilityBlocked = false
        batch {
            if isRunning, !isSuspendedForSleep, session.state.isConnected, let report = lastReport {
                let instant = now()
                runBoundary { $0.synchronize(with: report, at: instant) }
            } else {
                syncTicker()
            }
        }
    }

    /// A press while blocked: instead of dispatching it, re-checks access. When the synthesizer is trusted
    /// again (re-granted between two polls), the monitor is refreshed too, so the snapshot and its guidance
    /// clear now, and output resumes (the control that pressed stays inert until released).
    private func probeAccessibilityWhileBlocked() {
        guard synthesizer.refreshAccessibilityStatus() != .notTrusted else { return }
        permissionsMonitor.refresh()
        reconcileAccessibility()
    }

    // MARK: - Profile resolution

    private func reResolveProfile(recordingCancelReason: MacroRecordingCancelReason = .profileChanged) {
        let resolution = profileResolver.resolve(
            collection: collection,
            activeBundleID: frontmostApp?.bundleIdentifier,
            manualProfileID: manualPinnedProfileID,
            previousProfileID: engine.profile?.id
        )
        resolutionReason = resolution.reason
        let globalTuning = collection.settings.globalTuning
        let instant = now()
        if resolution.profile != engine.profile {
            runBoundary { $0.setProfile(resolution.profile, globalTuning: globalTuning, at: instant) }
            macroRecordingCoordinator.cancel(reason: recordingCancelReason)
        } else if globalTuning != engine.globalTuning {
            // Tuning only: holds survive; the new thresholds and debounce apply immediately.
            apply(engine.setGlobalTuning(globalTuning, at: instant))
        }
    }

    // MARK: - Output pipeline

    /// Runs one safety boundary: cancels the deadline timer and the ticker, lets the engine emit its exact
    /// releases, then makes sure macros are cancelled and `releaseAll()` runs even when the engine emitted no
    /// `cancelAllMacros` (while paused, or when nothing changed).
    private func runBoundary(_ body: (inout MappingEngine) -> EngineOutput) {
        boundaryEpoch &+= 1
        cancelDeadline()
        ticker.stop()
        apply(body(&engine), isBoundary: true)
    }

    /// Performs an engine output in order, then syncs the ticker, LEDs, and deadline timer.
    private func apply(_ output: EngineOutput, isBoundary: Bool = false) {
        let epoch = boundaryEpoch
        for action in output.actions {
            perform(action)
            // A nested safety boundary (Accessibility revocation) already synced everything.
            guard epoch == boundaryEpoch else { return }
        }
        if isBoundary, !output.actions.contains(.cancelAllMacros) {
            // The engine omits `cancelAllMacros` while paused; nothing can be re-engaged then, so the safety
            // net runs after the exact releases.
            macroRunner.cancelAll()
            synthesizer.releaseAll()
            guard epoch == boundaryEpoch else { return }
        }
        if output.actions.contains(.cancelAllMacros) {
            // A boundary inside `process(report:at:)` (physical switch move): restart continuous output
            // from the new layer with clean remainders.
            ticker.stop()
        }
        syncTicker()
        syncDesiredLEDState()
        armDeadline()
    }

    private func perform(_ event: EngineEvent) {
        if isAccessibilityBlocked, event.isPress {
            // Nothing is pressed while blocked, so the engine's holds never outlive the tracker's.
            probeAccessibilityWhileBlocked()
            return
        }
        let outcome: SynthesisOutcome?
        switch event {
        case let .keyDown(combo):
            outcome = synthesizer.keyDown(combo)
        case let .keyUp(combo):
            synthesizer.keyUp(combo)
            outcome = nil
        case let .keyTap(combo):
            outcome = synthesizer.keyTap(combo)
        case let .mouseDown(button):
            outcome = synthesizer.mouseDown(button)
        case let .mouseUp(button):
            synthesizer.mouseUp(button)
            outcome = nil
        case let .mouseClick(button, clickCount):
            outcome = synthesizer.mouseClick(button, clickCount: clickCount)
        case let .scrollStep(deltaX, deltaY):
            outcome = synthesizer.scroll(deltaX: deltaX, deltaY: deltaY, unit: .line)
        case let .macroTrigger(macro, source):
            let result = macroRunner.trigger(macro, source: Self.macroSource(for: source))
            outcome = result == .accessibilityNotTrusted ? .accessibilityNotTrusted : nil
        case let .macroRelease(source):
            macroRunner.release(source: Self.macroSource(for: source))
            outcome = nil
        case .cancelAllMacros:
            // Emitted last in every engine boundary block, after the exact hold releases.
            macroRunner.cancelAll()
            synthesizer.releaseAll()
            outcome = nil
        }
        if outcome == .accessibilityNotTrusted {
            handleAccessibilityNotTrusted()
        }
    }

    private static func macroSource(for source: EngineControlSource) -> MacroSource {
        switch source {
        case let .button(button): .button(button)
        case let .axisDirection(direction): .control(direction.rawValue)
        }
    }

    private func syncTicker() {
        if isRunning, !isSuspendedForSleep, !isAccessibilityBlocked {
            ticker.update(engine.continuousAxes)
        } else {
            ticker.stop()
        }
    }

    // MARK: - Deadline timer

    private func armDeadline() {
        cancelDeadline()
        guard isRunning, !isSuspendedForSleep, let deadline = engine.nextDeadline else { return }
        let generation = deadlineGeneration
        let delay = max(deadline - now(), .zero)
        deadlineWork = scheduler.schedule(after: delay) { [weak self] in
            guard let self, self.deadlineGeneration == generation else { return }
            self.deadlineWork = nil
            self.batch {
                let output = self.engine.advance(to: self.now())
                self.apply(output)
                self.processRecordingEdges(from: output)
            }
        }
    }

    // MARK: - On-the-fly REC macro recording

    private func processRecordingEdges(from output: EngineOutput) {
        guard isRunning, !isSuspendedForSleep, !engine.isPaused else { return }
        let pressEdges = output.committedButtonEdges.filter { $0.kind == .pressed }
        guard !pressEdges.isEmpty else { return }

        if macroRecordingCoordinator.isActive {
            for edge in pressEdges {
                guard macroRecordingCoordinator.isActive else { break }
                if edge.button == .rec {
                    handleRecPress(at: edge.instant)
                } else if let mappable = edge.button.mappableButton {
                    macroRecordingCoordinator.handleButtonPress(mappable, in: engine.activeLayer, at: edge.instant)
                }
            }
        } else if collection.settings.recButtonMode == .macroRecorder,
            let recEdge = pressEdges.first(where: { $0.button == .rec })
        {
            handleRecPress(at: recEdge.instant)
        }
    }

    private func handleRecPress(at instant: ContinuousClock.Instant) {
        if !macroRecordingCoordinator.isActive {
            let currentPermissions = permissionsMonitor.refresh()
            let synthStatus = synthesizer.refreshAccessibilityStatus()
            reconcileAccessibility()
            macroRecordingCoordinator.handleRecPress(
                activeProfileID: engine.profile?.id,
                permissions: currentPermissions,
                synthesizerAccessibility: synthStatus,
                at: instant
            )
        } else {
            macroRecordingCoordinator.handleRecPress(
                activeProfileID: engine.profile?.id,
                permissions: permissionsMonitor.snapshot,
                synthesizerAccessibility: synthesizer.accessibilityStatus,
                at: instant
            )
        }
    }

    private func handleMacroRecordingStateChange() {
        batch {
            if macroRecordingCoordinator.isActive {
                cancelBlinkTestTimer()
                session.setBlinkTiming(collection.settings.ledSettings.blinkTimingReport)
                if !engine.isOutputSuppressed {
                    runBoundary { $0.setOutputSuppressed(true) }
                }
                syncDesiredLEDState()
            } else if engine.isOutputSuppressed {
                apply(engine.setOutputSuppressed(false))
            } else {
                syncDesiredLEDState()
            }
        }
    }

    private func handleCommitRecordedMacro(
        target: MacroRecordingTarget,
        macro: MacroDefinition
    ) -> MacroCommitResult {
        if let onRecordedMacroCommit {
            return onRecordedMacroCommit(target, macro)
        }
        guard let index = collection.profiles.firstIndex(where: { $0.id == target.profileID }) else {
            return .failed("The active profile is no longer available.")
        }
        var updated = collection.profiles
        var profile = updated[index]
        var layer = profile.layers[target.layer] ?? Layer()
        layer.buttons[target.button] = ButtonBinding(label: nil, action: .macro(macro))
        profile.layers[target.layer] = layer
        updated[index] = profile
        updateProfiles(updated)
        return .saved
    }

    private func cancelDeadline() {
        deadlineGeneration &+= 1
        deadlineWork?.cancel()
        deadlineWork = nil
    }

    /// `true` while the deadline timer is armed.
    var isDeadlineArmed: Bool { deadlineWork != nil }

    private func syncDesiredLEDState() {
        if let recordingLEDs = macroRecordingCoordinator.ledOverride {
            session.setLEDState(recordingLEDs)
        } else if isBlinkTestRunning {
            session.setLEDState(Self.blinkTestLEDState)
        } else {
            session.setLEDState(engine.leds)
        }
    }

    private func cancelBlinkTestTimer() {
        blinkTestGeneration &+= 1
        blinkTestWork?.cancel()
        blinkTestWork = nil
        isBlinkTestRunning = false
    }

    // MARK: - Snapshot

    /// Runs `body`, then publishes once the outermost batch ends.
    private func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0 {
            publish()
        }
    }

    private func publish() {
        snapshot = makeSnapshot()
        guard !isNotifying else { return }
        isNotifying = true
        defer { isNotifying = false }
        // An observer may change the coordinator; keep notifying until the state is stable.
        while snapshot != lastNotified {
            let current = snapshot
            lastNotified = current
            onSnapshotChange?(current)
        }
    }

    /// The engine's continuous axes, without a held mouse button while blocked (nothing is pressed then).
    private var effectiveContinuousAxes: ContinuousAxesSnapshot {
        var axes = engine.continuousAxes
        if isAccessibilityBlocked {
            axes.heldMouseButton = nil
        }
        return axes
    }

    private func makeSnapshot() -> RuntimeSnapshot {
        let report = (isRunning && !isSuspendedForSleep) ? lastReport : nil
        let transportError: DeviceSessionError? = if case let .error(error) = session.state { error } else { nil }
        return RuntimeSnapshot(
            isRunning: isRunning,
            connectionState: session.state,
            openMode: session.openMode,
            isSuspendedForSleep: isSuspendedForSleep,
            isPaused: engine.isPaused,
            rawPuck: report.map { RawPuckValues(x: Int($0.x), y: Int($0.y), rz: Int($0.rz)) } ?? .zero,
            conditionedPuck: report == nil
                ? .zero
                : ConditionedPuckValues(
                    x: engine.conditionedAxisValue(for: .x),
                    y: engine.conditionedAxisValue(for: .y),
                    rz: engine.conditionedAxisValue(for: .rz)
                ),
            pressedButtons: Set(engine.pressedButtons),
            engagedDirections: Set(engine.engagedDirections),
            continuousAxes: effectiveContinuousAxes,
            profileSwitchPosition: engine.profileSwitchPosition,
            shiftMask: engine.shiftMask,
            activeLayer: engine.activeLayer,
            activeProfile: engine.profile,
            profileResolutionReason: resolutionReason,
            manualPinnedProfileID: manualPinnedProfileID,
            frontmostApp: frontmostApp,
            activeMacroButtons: macroRunner.activeButtons,
            desiredLEDs: session.desiredLEDState,
            appliedLEDs: session.lastWrittenLEDState,
            desiredBlinkTiming: session.blinkTiming,
            appliedBlinkTiming: session.lastWrittenBlinkTiming,
            isBlinkTestActive: isBlinkTestRunning,
            macroRecording: macroRecordingCoordinator.snapshot,
            permissions: permissionsMonitor.snapshot,
            accessibilitySynthesisStatus: synthesizer.accessibilityStatus,
            lastWarning: session.lastWarning,
            lastTransportError: transportError
        )
    }
}

extension EngineEvent {
    /// `true` for an event that presses or posts something (not a release or a cancellation).
    fileprivate var isPress: Bool {
        switch self {
        case .keyDown, .keyTap, .mouseDown, .mouseClick, .scrollStep, .macroTrigger:
            true
        case .keyUp, .mouseUp, .macroRelease, .cancelAllMacros:
            false
        }
    }
}
