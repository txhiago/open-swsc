// The app-wide state shared by the Menu Bar, the Configuration Window, and the Wave 6 views
// (`#13` visualizer, `#14` profile editor, `#15` hardware settings). Views read this model and call its
// methods; they never talk to `ProfileStore` or `RuntimeCoordinator` directly.

import Foundation
import Observation
import SWSCKit
import SWSCRuntime

/// A control the user can select in the visualizer (`#13`) and edit in the inspector (`#14`).
public enum EditableControl: Hashable, Sendable {
    /// One of the nine mappable buttons (`Button 1...6`, `Zoom +/-`, `REC`).
    case button(MappableButton)
    /// The puck's `X`/`Y` axes.
    case puckXY
    /// The puck's `Rz` twist.
    case puckRz

    /// Every editable control, in display order.
    public static let allCases: [EditableControl] =
        MappableButton.allCases.map(EditableControl.button) + [.puckXY, .puckRz]

    public var displayName: String {
        switch self {
        case let .button(button):
            return button.physicalButton.displayName
        case .puckXY:
            return "Puck X/Y"
        case .puckRz:
            return "Puck Twist (Rz)"
        }
    }
}

/// The sections of the Configuration Window.
public enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case controls
    case hardware
    case permissions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .controls: return "Controls & Profiles"
        case .hardware: return "Hardware & LEDs"
        case .permissions: return "Permissions"
        }
    }

    public var systemImage: String {
        switch self {
        case .controls: return "gamecontroller"
        case .hardware: return "lightbulb"
        case .permissions: return "lock.shield"
        }
    }
}

/// Owns the `ProfileStore` and the `RuntimeCoordinator`, mirrors their state for SwiftUI, and is the only
/// place that writes profiles and settings.
///
/// **Startup.** `init` loads settings and profiles from the store (invalid profile files are skipped and
/// listed in `storeWarnings`). When no valid profile exists, a curated starter profile
/// (`BuiltInProfiles.firstLaunchDefaultProfile()`) is created and saved non-destructively, so the editor
/// always has something useful to edit and the runtime has a profile to resolve. `start()` then starts the
/// runtime.
///
/// **Writes.** Every mutation validates and saves through `ProfileStore` first; only a successful save
/// updates `profiles` / `settings` and the running coordinator. A failure leaves the state unchanged,
/// sets `lastStoreError`, and returns `nil` / `false`.
@MainActor
@Observable
public final class AppModel {
    // MARK: Shared state

    /// The latest runtime state.
    public private(set) var snapshot: RuntimeSnapshot
    /// Every valid profile, sorted like `ProfileStore.loadProfiles()` (name, then ID).
    public private(set) var profiles: [Profile]
    /// The global settings.
    public private(set) var settings: AppSettings

    /// The section shown in the Configuration Window.
    public var selectedSection: MainSection = .controls
    /// The profile being edited (not necessarily the active one).
    public private(set) var selectedProfileID: UUID?
    /// The control focused in the visualizer and the inspector.
    public private(set) var selectedControl: EditableControl = .button(.button1)
    /// The switch position being edited when `followHardwareSwitch` is off.
    public var editingSwitchPosition: ProfileSwitchPosition = .position1
    /// The `Shift` layer being edited.
    public var editingShiftMask: ShiftMask = .base
    /// When `true`, the edited position follows the physical profile switch.
    public var followHardwareSwitch = true {
        didSet {
            if followHardwareSwitch { editingSwitchPosition = snapshot.profileSwitchPosition }
        }
    }

    /// The last failed store operation, cleared by the next successful one.
    public var lastStoreError: String?
    /// Non-fatal problems found while loading (for example a profile file that could not be read).
    public private(set) var storeWarnings: [String] = []
    /// Current Launch at Login registration state (`SMAppService.mainApp` via `LoginItemManager`).
    public private(set) var loginItemStatus: LoginItemStatus
    /// The last Launch at Login registration/unregistration failure, if any.
    public private(set) var loginItemError: String?

    // MARK: Derived state

    /// The profile being edited.
    public var selectedProfile: Profile? {
        selectedProfileID.flatMap { id in profiles.first { $0.id == id } }
    }

    /// The switch position being edited: the hardware position while following it.
    public var effectiveEditingSwitchPosition: ProfileSwitchPosition {
        followHardwareSwitch ? snapshot.profileSwitchPosition : editingSwitchPosition
    }

    /// The layer being edited.
    public var editingLayer: LayerKey {
        LayerKey(position: effectiveEditingSwitchPosition, shiftMask: editingShiftMask)
    }

    /// Where profiles and settings are stored.
    public var storeLocation: URL { store.rootDirectory }

    // MARK: Dependencies

    @ObservationIgnored private let store: ProfileStore
    @ObservationIgnored private let coordinator: RuntimeCoordinator
    @ObservationIgnored private let loginItemManager: any LoginItemManaging
    @ObservationIgnored private var isShutDown = false

    /// - Parameters:
    ///   - store: Profile and settings persistence (defaults to `~/Library/Application Support/open-swsc/`).
    ///   - makeCoordinator: Builds the runtime for the loaded collection (defaults to the live runtime).
    ///   - loginItemManager: Wraps `SMAppService.mainApp` for Launch at Login (injectable for offline tests).
    public init(
        store: ProfileStore = ProfileStore(),
        makeCoordinator: (ProfileCollection) -> RuntimeCoordinator = { RuntimeCoordinator(collection: $0) },
        loginItemManager: any LoginItemManaging = LoginItemManager()
    ) {
        self.store = store
        self.loginItemManager = loginItemManager
        self.loginItemStatus = loginItemManager.status
        self.loginItemError = loginItemManager.lastError?.description
        var warnings: [String] = []
        var errors: [String] = []

        var settings = AppSettings.default
        do {
            settings = try store.loadSettings()
        } catch {
            errors.append("Settings could not be loaded, so defaults are used until you change a setting: \(error)")
        }

        var profiles: [Profile] = []
        do {
            let loaded = try store.loadProfiles()
            profiles = loaded.profiles
            warnings += loaded.failures.map { "Skipped \($0.fileURL.lastPathComponent): \($0.error)" }
        } catch {
            errors.append("Profiles could not be loaded: \(error)")
        }

        if profiles.isEmpty {
            let seed = BuiltInProfiles.firstLaunchDefaultProfile()
            do {
                profiles = [try store.saveProfile(seed)]
            } catch {
                // Still usable in memory; the first successful save persists it.
                profiles = [seed.normalized()]
                errors.append("The \"\(seed.name)\" starter profile could not be saved: \(error)")
            }
        }

        self.settings = settings
        self.profiles = profiles
        self.storeWarnings = warnings
        self.lastStoreError = errors.isEmpty ? nil : errors.joined(separator: "\n")
        let coordinator = makeCoordinator(ProfileCollection(profiles: profiles, settings: settings))
        self.coordinator = coordinator
        self.snapshot = coordinator.snapshot
        self.editingSwitchPosition = coordinator.snapshot.profileSwitchPosition
        self.selectedProfileID =
            settings.defaultProfileID.flatMap { id in profiles.first { $0.id == id }?.id }
            ?? profiles.first?.id

        coordinator.onSnapshotChange = { [weak self] snapshot in
            self?.apply(snapshot)
        }
        coordinator.onRecordedMacroCommit = { [weak self] target, macro in
            self?.commitRecordedMacro(target: target, macro: macro) ?? .failed("Application state is unavailable.")
        }
        loginItemManager.onChange = { [weak self] status in
            self?.loginItemStatus = status
            self?.loginItemError = self?.loginItemManager.lastError?.description
        }
    }

    // MARK: Lifecycle

    /// Starts the runtime (frontmost-app and permission monitoring, controller connection).
    public func start() {
        guard !isShutDown else { return }
        coordinator.start()
        apply(coordinator.snapshot)
    }

    /// Stops the runtime: releases every held output, cancels macros, turns the LEDs off (per
    /// `LEDSettings.turnOffLEDsOnQuitOrSleep`), and closes the controller. Idempotent; call before quitting.
    public func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        coordinator.stop()
        apply(coordinator.snapshot)
    }

    // MARK: Selection

    /// Focuses a control in the visualizer and the inspector.
    public func selectControl(_ control: EditableControl) {
        selectedControl = control
    }

    /// Selects the profile to edit; an unknown ID is ignored.
    public func selectProfile(_ id: UUID?) {
        guard let id else {
            selectedProfileID = nil
            return
        }
        guard profiles.contains(where: { $0.id == id }) else { return }
        selectedProfileID = id
    }

    // MARK: Profiles

    /// Creates, saves, and selects an empty profile.
    @discardableResult
    public func createProfile(name: String) -> Profile? {
        guard let saved = persist(Profile(name: name)) else { return nil }
        selectedProfileID = saved.id
        return saved
    }

    /// Instantiates, saves, and selects a curated built-in starter profile with a unique name.
    @discardableResult
    public func createProfile(from template: BuiltInProfileTemplate) -> Profile? {
        let name = BuiltInProfiles.uniqueName(base: template.displayName, existingNames: profiles.map(\.name))
        guard let saved = persist(template.makeProfile(name: name)) else { return nil }
        selectedProfileID = saved.id
        return saved
    }

    /// Validates and saves a new or edited profile, then applies it live.
    @discardableResult
    public func saveProfile(_ profile: Profile) -> Bool {
        persist(profile) != nil
    }

    /// Saves and selects a copy of a profile under a new ID (`"<name> Copy"`).
    @discardableResult
    public func duplicateProfile(id: UUID) -> Profile? {
        guard var copy = profiles.first(where: { $0.id == id }) else {
            lastStoreError = "The profile to duplicate no longer exists."
            return nil
        }
        copy.id = UUID()
        copy.name += " Copy"
        guard let saved = persist(copy) else { return nil }
        selectedProfileID = saved.id
        return saved
    }

    /// Deletes a profile file. A pin or default that pointed to it is cleared, and another profile is
    /// selected. Deleting the last profile is allowed; the next launch creates a new `"Default"` profile.
    @discardableResult
    public func deleteProfile(id: UUID) -> Bool {
        do {
            try store.deleteProfile(id: id)
        } catch {
            lastStoreError = "Could not delete the profile: \(error)"
            return false
        }
        lastStoreError = nil
        profiles.removeAll { $0.id == id }
        coordinator.updateProfiles(profiles)
        if settings.defaultProfileID == id {
            var newSettings = settings
            newSettings.defaultProfileID = nil
            updateSettings(newSettings)
        }
        if selectedProfileID == id {
            selectedProfileID = snapshot.activeProfile?.id ?? profiles.first?.id
        }
        return true
    }

    /// Sets (or clears with `nil`) the profile used when no app-specific profile matches.
    @discardableResult
    public func setDefaultProfile(_ id: UUID?) -> Bool {
        if let id, !profiles.contains(where: { $0.id == id }) {
            lastStoreError = "The selected default profile no longer exists."
            return false
        }
        var newSettings = settings
        newSettings.defaultProfileID = id
        return updateSettings(newSettings)
    }

    /// Imports a profile file (validated; see `ProfileImportConflictPolicy`), then selects it.
    @discardableResult
    public func importProfile(from url: URL, conflictPolicy: ProfileImportConflictPolicy = .assignNewID) -> Profile? {
        let imported: Profile
        do {
            imported = try store.importProfile(contentsOf: url, conflictPolicy: conflictPolicy)
        } catch {
            lastStoreError = "Could not import \(url.lastPathComponent): \(error)"
            return nil
        }
        lastStoreError = nil
        upsert(imported)
        selectedProfileID = imported.id
        return imported
    }

    /// Exports a saved profile as portable JSON.
    @discardableResult
    public func exportProfile(id: UUID, to url: URL) -> Bool {
        do {
            try store.exportProfile(id: id, to: url)
        } catch {
            lastStoreError = "Could not export the profile: \(error)"
            return false
        }
        lastStoreError = nil
        return true
    }

    // MARK: Settings

    /// Validates and saves the global settings, then applies them live.
    @discardableResult
    public func updateSettings(_ newSettings: AppSettings) -> Bool {
        do {
            try store.saveSettings(newSettings)
        } catch {
            lastStoreError = "Could not save the settings: \(error)"
            return false
        }
        lastStoreError = nil
        settings = newSettings
        coordinator.updateSettings(newSettings)
        return true
    }

    // MARK: Runtime pass-throughs

    /// Pauses or resumes mapping (pausing releases everything and turns the LEDs off).
    public func setPaused(_ paused: Bool) {
        coordinator.setPaused(paused)
    }

    public func togglePaused() {
        coordinator.togglePaused()
    }

    /// Pins a profile (automatic switching off) or returns to automatic switching with `nil`.
    @discardableResult
    public func setManualProfilePin(_ id: UUID?) -> Bool {
        coordinator.setManualProfilePin(id)
    }

    public func retryDeviceConnect() {
        coordinator.retryDeviceConnect()
    }

    /// Temporarily blinks every hardware LED with the configured blink cadence (no-op unless connected and active).
    @discardableResult
    public func startBlinkTest(duration: Duration = .seconds(3)) -> Bool {
        coordinator.startBlinkTest(duration: duration)
    }

    /// Stops an active hardware blink test early and restores normal LED indicators.
    public func stopBlinkTest() {
        coordinator.stopBlinkTest()
    }

    /// Cancels an active on-the-fly `REC` macro recording session cleanly without overwriting any binding.
    public func cancelMacroRecording() {
        coordinator.cancelMacroRecording()
    }

    /// Dismisses the latest on-the-fly macro recording status notice.
    public func dismissMacroRecordingNotice() {
        coordinator.dismissMacroRecordingNotice()
    }

    /// Focuses the Configuration Window editor on a freshly recorded macro's profile, layer, and button.
    public func inspectRecordedMacro(target: MacroRecordingTarget) {
        if profiles.contains(where: { $0.id == target.profileID }) {
            selectedProfileID = target.profileID
        }
        followHardwareSwitch = false
        editingSwitchPosition = target.layer.position
        editingShiftMask = target.layer.shiftMask
        selectedControl = .button(target.button)
        selectedSection = .controls
    }

    /// Re-checks both permissions without prompting (for example when the app becomes active).
    public func refreshPermissions() {
        guard !isShutDown else { return }
        coordinator.refreshPermissions()
    }

    /// Requests Input Monitoring; may show the macOS prompt. Call only from a user action.
    public func requestInputMonitoring() {
        coordinator.requestInputMonitoring()
    }

    /// Requests Accessibility; may show the macOS prompt. Call only from a user action.
    public func requestAccessibility() {
        coordinator.requestAccessibility()
    }

    public func openInputMonitoringSettings() {
        coordinator.openInputMonitoringSettings()
    }

    public func openAccessibilitySettings() {
        coordinator.openAccessibilitySettings()
    }

    // MARK: Launch at Login

    /// Re-reads the current `SMAppService.mainApp` status without mutating system registration.
    public func refreshLoginItemStatus() {
        guard !isShutDown else { return }
        loginItemStatus = loginItemManager.refresh()
        loginItemError = loginItemManager.lastError?.description
    }

    /// Registers or unregisters OpenSWSC as a macOS login item and persists `settings.launchAtLogin`.
    /// Returns `false` without touching the registration after `shutdown()`.
    @discardableResult
    public func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        guard !isShutDown else { return false }
        let succeeded = loginItemManager.setEnabled(enabled)
        loginItemStatus = loginItemManager.status
        loginItemError = loginItemManager.lastError?.description
        guard succeeded else { return false }
        if settings.launchAtLogin != enabled {
            var updated = settings
            updated.launchAtLogin = enabled
            _ = updateSettings(updated)
        }
        return true
    }

    /// Opens System Settings > General > Login Items.
    @discardableResult
    public func openLoginItemsSettings() -> Bool {
        loginItemManager.openLoginItemsSettings()
    }

    // MARK: Diagnostics

    /// A plain-text report for bug reports (no profile contents).
    public func diagnosticSummary() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unbundled"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        let snapshot = self.snapshot
        var lines = [
            "OpenSWSC \(version) (\(build))",
            "Bundle: \(Bundle.main.bundleIdentifier ?? "none (not running from OpenSWSC.app)")",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Running: \(snapshot.isRunning), paused: \(snapshot.isPaused), suspended for sleep: \(snapshot.isSuspendedForSleep)",
            "Connection: \(Self.describe(snapshot.connectionState)), open mode: \(snapshot.openMode.rawValue)",
            "Input Monitoring: \(snapshot.permissions.inputMonitoring.rawValue), "
                + "Accessibility: \(snapshot.permissions.accessibility.rawValue) "
                + "(synthesis: \(snapshot.accessibilitySynthesisStatus.rawValue))",
            "Launch at Login: \(loginItemStatus.rawValue)",
            "REC button mode: \(settings.recButtonMode.rawValue), recording: \(Self.describe(snapshot.macroRecording.phase))",
            "Profile: \(snapshot.activeProfile?.name ?? "none") (\(Self.describe(snapshot.profileResolutionReason))), "
                + "\(profiles.count) profile(s)",
            "Switch: \(snapshot.profileSwitchPosition.rawValue), layer: \(snapshot.activeLayer), "
                + "shift mask: \(snapshot.shiftMask)",
            "LEDs desired: \(snapshot.desiredLEDs.slotValuesDescription), applied: "
                + "\(snapshot.appliedLEDs?.slotValuesDescription ?? "none")",
            "Blink desired: \(snapshot.desiredBlinkTiming), applied: "
                + "\(snapshot.appliedBlinkTiming.map { String(describing: $0) } ?? "none")",
            "Store: \(store.rootDirectory.path)",
        ]
        if let warning = snapshot.lastWarning {
            lines.append("Last warning: \(warning)")
        }
        if let lastStoreError {
            lines.append("Store error: \(lastStoreError)")
        }
        lines += storeWarnings.map { "Store warning: \($0)" }
        lines += snapshot.guidance.map { "Guidance: \($0)" }
        return lines.joined(separator: "\n")
    }

    // MARK: Display helpers

    /// A short connection description for status lines.
    public static func describe(_ state: DeviceSessionState) -> String {
        switch state {
        case .stopped:
            return "Stopped"
        case .waitingForDevice:
            return "Waiting for the controller"
        case let .connected(info):
            return "Connected: \(info.product ?? "Strategic Commander")"
        case let .error(error):
            return error.message
        }
    }

    /// Why the active profile was chosen, for status lines.
    public static func describe(_ reason: ProfileResolutionReason) -> String {
        switch reason {
        case .manualPin: return "pinned"
        case .preservedForSelfApp: return "kept while OpenSWSC is in front"
        case let .appMatch(bundleID): return "matches \(bundleID)"
        case .defaultProfile: return "default profile"
        case .firstProfile: return "first profile"
        case .noProfiles: return "no profiles"
        }
    }

    /// `"Base"` or the pressed `Shift` buttons (for example `"Shift 1 + Shift 3"`).
    public static func describe(_ mask: ShiftMask) -> String {
        guard mask != .base else { return "Base" }
        let names = [(ShiftMask.shift1, "Shift 1"), (.shift2, "Shift 2"), (.shift3, "Shift 3")]
            .filter { mask.contains($0.0) }
            .map(\.1)
        return names.joined(separator: " + ")
    }

    /// Short description of the on-the-fly `REC` recording phase for diagnostics.
    public static func describe(_ phase: MacroRecordingPhase) -> String {
        switch phase {
        case .idle:
            return "idle"
        case .awaitingTarget:
            return "awaiting target button"
        case let .recording(target, stepCount):
            return "recording \(target.button.rawValue) in \(target.layer.rawValue) (\(stepCount) steps)"
        }
    }

    // MARK: Private

    private func apply(_ newSnapshot: RuntimeSnapshot) {
        snapshot = newSnapshot
        // While following, the edited position mirrors the switch, so turning following off keeps it.
        if followHardwareSwitch, editingSwitchPosition != newSnapshot.profileSwitchPosition {
            editingSwitchPosition = newSnapshot.profileSwitchPosition
        }
    }

    /// Persists an on-the-fly recorded macro into its target profile, layer, and button via `ProfileStore`.
    private func commitRecordedMacro(target: MacroRecordingTarget, macro: MacroDefinition) -> MacroCommitResult {
        guard !isShutDown else { return .failed("OpenSWSC is shutting down.") }
        guard let existing = profiles.first(where: { $0.id == target.profileID }) else {
            return .failed("The profile being recorded into was removed.")
        }
        let updated = ProfileEdits.setting(
            ButtonBinding(label: nil, action: .macro(macro)),
            for: target.button,
            in: target.layer,
            of: existing
        )
        do {
            let saved = try store.saveProfile(updated)
            lastStoreError = nil
            upsert(saved)
            return .saved
        } catch {
            // Surface commit save failures through `MacroRecordingBanner` only, avoiding a duplicate `StoreErrorBanner`.
            return .failed("Could not save \"\(existing.name)\": \(error)")
        }
    }

    /// Saves a profile, keeps the in-memory list sorted, and updates the runtime.
    private func persist(_ profile: Profile) -> Profile? {
        let saved: Profile
        do {
            saved = try store.saveProfile(profile)
        } catch {
            lastStoreError = "Could not save \"\(profile.name)\": \(error)"
            return nil
        }
        lastStoreError = nil
        upsert(saved)
        return saved
    }

    private func upsert(_ profile: Profile) {
        profiles.removeAll { $0.id == profile.id }
        profiles.append(profile)
        profiles.sort { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        coordinator.updateProfiles(profiles)
    }
}
