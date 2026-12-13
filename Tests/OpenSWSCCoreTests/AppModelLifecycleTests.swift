// AppModel startup, lifecycle, and selection, offline: every store lives in a temp dir and the runtime
// is a `RuntimeCoordinator` wired to in-memory fakes (no USB, no CGEvent, no TCC, no SMAppService).

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

@Suite("AppModel: startup")
@MainActor
struct AppModelStartupTests {
    @Test("An empty store seeds and saves the curated starter profile and selects it")
    func emptyStoreSeedsStarterProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = AppModelHarness(store: dir.store)
        let model = harness.model

        #expect(model.profiles.count == 1)
        let seeded = try #require(model.profiles.first)
        #expect(seeded.name == BuiltInProfiles.defaultStarterTemplate.displayName)
        #expect(dir.store.containsProfile(id: seeded.id))
        #expect(model.selectedProfileID == seeded.id)
        #expect(model.selectedProfile == seeded)
        #expect(model.lastStoreError == nil)
        #expect(model.storeWarnings.isEmpty)
        #expect(model.settings == .default)
        #expect(model.storeLocation == dir.store.rootDirectory)
        #expect(harness.initialCollection == ProfileCollection(profiles: model.profiles, settings: .default))
        #expect(model.snapshot == harness.coordinator.snapshot)
        #expect(model.selectedSection == .controls)
        #expect(model.selectedControl == .button(.button1))
        #expect(model.followHardwareSwitch)
        #expect(model.editingShiftMask == .base)
    }

    @Test("Existing profiles load sorted by name, and no starter profile is added")
    func existingProfilesLoadWithoutSeeding() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.beta)
        try dir.store.saveProfile(CoreFixtures.alpha)

        let model = AppModelHarness(store: dir.store).model

        #expect(model.profiles.map(\.id) == [CoreFixtures.alphaID, CoreFixtures.betaID])
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
        #expect(model.lastStoreError == nil)
    }

    @Test("A corrupted profile file is skipped and listed in storeWarnings")
    func corruptedProfileBecomesWarning() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        try StoreSeed.write("{ not json", to: dir.store.profileURL(for: CoreFixtures.betaID))

        let model = AppModelHarness(store: dir.store).model

        #expect(model.profiles.map(\.id) == [CoreFixtures.alphaID])
        #expect(model.storeWarnings.count == 1)
        let warning = try #require(model.storeWarnings.first)
        #expect(warning.hasPrefix("Skipped \(CoreFixtures.betaID.uuidString).json: "))
        #expect(model.lastStoreError == nil)
    }

    @Test("Corrupted settings fall back to defaults and report a store error")
    func corruptedSettingsFallBackToDefaults() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        try StoreSeed.write("{ \"schemaVersion\": ", to: dir.store.settingsURL)

        let model = AppModelHarness(store: dir.store).model

        #expect(model.settings == .default)
        let error = try #require(model.lastStoreError)
        #expect(error.hasPrefix("Settings could not be loaded, so defaults are used until you change a setting: "))
        #expect(!error.contains("\n"))
        #expect(model.profiles.map(\.id) == [CoreFixtures.alphaID])
    }

    @Test("An unreadable profiles folder reports both errors and keeps the starter profile in memory")
    func unreadableProfilesFolderKeepsSeedInMemory() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        // A regular file where the `profiles/` folder should be: listing and saving both fail.
        try StoreSeed.write("not a folder", to: dir.store.profilesDirectory)

        let model = AppModelHarness(store: dir.store).model

        let seeded = try #require(model.profiles.first)
        #expect(model.profiles.count == 1)
        #expect(seeded.name == BuiltInProfiles.defaultStarterTemplate.displayName)
        #expect(model.selectedProfileID == seeded.id)
        let lines = try #require(model.lastStoreError).components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines.first?.hasPrefix("Profiles could not be loaded: ") == true)
        #expect(lines.last?.hasPrefix("The \"\(seeded.name)\" starter profile could not be saved: ") == true)
    }

    @Test("The saved default profile is selected; a missing default falls back to the first profile")
    func defaultProfileSelection() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        try dir.store.saveProfile(CoreFixtures.beta)

        try dir.store.saveSettings(AppSettings(defaultProfileID: CoreFixtures.betaID))
        #expect(AppModelHarness(store: dir.store).model.selectedProfileID == CoreFixtures.betaID)

        try dir.store.saveSettings(AppSettings(defaultProfileID: CoreFixtures.missingID))
        let model = AppModelHarness(store: dir.store).model
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
        #expect(model.settings.defaultProfileID == CoreFixtures.missingID)
    }

    @Test("The initial Launch at Login status and error mirror the manager")
    func initialLoginItemState() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let manager = FakeLoginItemManager(status: .requiresApproval, lastError: .registrationFailed("denied"))

        let model = AppModelHarness(store: dir.store, loginItems: manager).model

        #expect(model.loginItemStatus == .requiresApproval)
        #expect(model.loginItemError == LoginItemError.registrationFailed("denied").description)
    }
}

@Suite("AppModel: lifecycle")
@MainActor
struct AppModelLifecycleTests {
    @Test("start() runs and connects once; a second start() is a no-op")
    func startIsIdempotent() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = AppModelHarness(store: dir.store)
        #expect(!harness.model.snapshot.isRunning)

        harness.model.start()
        #expect(harness.model.snapshot.isRunning)
        #expect(harness.model.snapshot.isConnected)
        #expect(harness.transport.connections.count == 1)

        harness.model.start()
        #expect(harness.transport.connections.count == 1)
        #expect(harness.model.snapshot == harness.coordinator.snapshot)
    }

    @Test("shutdown() stops the runtime and closes the controller; it is idempotent and final")
    func shutdownIsIdempotentAndFinal() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = AppModelHarness(store: dir.store)
        harness.model.start()
        let connection = try #require(harness.connection)

        harness.model.shutdown()
        #expect(!harness.model.snapshot.isRunning)
        #expect(harness.model.snapshot.connectionState == .stopped)
        #expect(!connection.isOpen)

        harness.model.shutdown()
        harness.model.start()
        #expect(!harness.model.snapshot.isRunning)
        #expect(harness.transport.connections.count == 1)
    }

    @Test("After shutdown(), permission and login item refreshes and Launch at Login changes are ignored")
    func postShutdownGuards() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = AppModelHarness(store: dir.store)
        harness.model.start()
        harness.model.shutdown()
        let permissionsBefore = harness.model.snapshot.permissions

        harness.permissions.inputMonitoring = .denied
        harness.model.refreshPermissions()
        #expect(harness.model.snapshot.permissions == permissionsBefore)

        harness.loginItems.statusOnRefresh = .enabled
        harness.model.refreshLoginItemStatus()
        #expect(harness.loginItems.refreshCount == 0)
        #expect(harness.model.loginItemStatus == .notRegistered)

        #expect(!harness.model.setLaunchAtLogin(true))
        #expect(harness.loginItems.setEnabledCalls.isEmpty)
        #expect(!harness.model.settings.launchAtLogin)
        #expect(try dir.store.loadSettings() == .default)
    }
}

@Suite("AppModel: selection")
@MainActor
struct AppModelSelectionTests {
    @Test("selectControl focuses any editable control")
    func selectControl() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = AppModelHarness(store: dir.store).model

        for control in EditableControl.allCases {
            model.selectControl(control)
            #expect(model.selectedControl == control)
        }
    }

    @Test("selectProfile accepts a known ID and nil, and ignores an unknown ID")
    func selectProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        try dir.store.saveProfile(CoreFixtures.beta)
        let model = AppModelHarness(store: dir.store).model

        model.selectProfile(CoreFixtures.betaID)
        #expect(model.selectedProfileID == CoreFixtures.betaID)
        #expect(model.selectedProfile?.name == "Beta")

        model.selectProfile(CoreFixtures.missingID)
        #expect(model.selectedProfileID == CoreFixtures.betaID)

        model.selectProfile(nil)
        #expect(model.selectedProfileID == nil)
        #expect(model.selectedProfile == nil)

        model.selectProfile(CoreFixtures.missingID)
        #expect(model.selectedProfileID == nil)
    }

    @Test("editingLayer combines the effective switch position with the edited Shift mask")
    func editingLayer() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = AppModelHarness(store: dir.store).model

        model.editingShiftMask = [.shift1, .shift3]
        #expect(model.editingLayer == LayerKey(position: .position1, shiftMask: [.shift1, .shift3]))

        model.followHardwareSwitch = false
        model.editingSwitchPosition = .position3
        #expect(model.effectiveEditingSwitchPosition == .position3)
        #expect(model.editingLayer == LayerKey(position: .position3, shiftMask: [.shift1, .shift3]))

        model.selectedSection = .hardware
        #expect(model.selectedSection == .hardware)
    }
}
