// AppModel runtime pass-throughs, hardware switch mirroring, on-the-fly macro commits, and Launch at Login.
// Every controller frame, timer, permission answer, and login item change comes from the offline fakes.

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

/// A started harness over a store that holds `Alpha` and `Beta`.
@MainActor
private func makeStartedHarness(
    in dir: TemporaryDirectory,
    loginItems: FakeLoginItemManager = FakeLoginItemManager()
) throws -> AppModelHarness {
    try dir.store.saveProfile(CoreFixtures.alpha)
    try dir.store.saveProfile(CoreFixtures.beta)
    let harness = AppModelHarness(store: dir.store, loginItems: loginItems)
    harness.model.start()
    return harness
}

@Suite("AppModel: hardware switch and runtime controls")
@MainActor
struct AppModelRuntimeControlTests {
    @Test("The edited position mirrors the hardware switch until following is turned off, then re-syncs")
    func followHardwareSwitchMirrorsAndDetaches() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let model = harness.model
        let connection = try #require(harness.connection)

        connection.sendInput(CoreFrames.frame(position: .position2))
        #expect(model.snapshot.profileSwitchPosition == .position2)
        #expect(model.editingSwitchPosition == .position2)
        #expect(model.effectiveEditingSwitchPosition == .position2)

        model.followHardwareSwitch = false
        connection.sendInput(CoreFrames.frame(position: .position3))
        #expect(model.snapshot.profileSwitchPosition == .position3)
        #expect(model.editingSwitchPosition == .position2)
        #expect(model.effectiveEditingSwitchPosition == .position2)
        #expect(model.editingLayer == CoreFixtures.p2Base)

        model.followHardwareSwitch = true
        #expect(model.editingSwitchPosition == .position3)
        #expect(model.editingLayer == LayerKey(position: .position3))
    }

    @Test("Bound button presses reach the event synthesizer through the runtime")
    func buttonPressesReachTheSynthesizer() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let connection = try #require(harness.connection)

        connection.sendInput(CoreFrames.frame([.button1]))
        #expect(harness.model.snapshot.pressedButtons == [.button1])
        connection.sendInput(CoreFrames.frame())

        #expect(harness.synthesizer.callCount > 0)
        #expect(harness.model.snapshot.pressedButtons.isEmpty)
    }

    @Test("setPaused and togglePaused pause and resume the runtime")
    func pauseAndResume() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeStartedHarness(in: dir).model

        model.setPaused(true)
        #expect(model.snapshot.isPaused)
        model.togglePaused()
        #expect(!model.snapshot.isPaused)
        model.togglePaused()
        #expect(model.snapshot.isPaused)
        model.setPaused(false)
        #expect(!model.snapshot.isPaused)
    }

    @Test("setManualProfilePin pins a known profile, refuses an unknown one, and clears with nil")
    func manualProfilePin() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeStartedHarness(in: dir).model
        #expect(model.snapshot.activeProfile?.id == CoreFixtures.alphaID)

        #expect(model.setManualProfilePin(CoreFixtures.betaID))
        #expect(model.snapshot.manualPinnedProfileID == CoreFixtures.betaID)
        #expect(model.snapshot.activeProfile?.id == CoreFixtures.betaID)
        #expect(model.snapshot.profileResolutionReason == .manualPin)

        #expect(!model.setManualProfilePin(CoreFixtures.missingID))
        #expect(model.snapshot.manualPinnedProfileID == CoreFixtures.betaID)

        #expect(model.setManualProfilePin(nil))
        #expect(model.snapshot.manualPinnedProfileID == nil)
        #expect(model.snapshot.activeProfile?.id == CoreFixtures.alphaID)
    }

    @Test("retryDeviceConnect reconnects after an open failure")
    func retryDeviceConnect() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        let harness = AppModelHarness(store: dir.store)
        let model = harness.model
        harness.transport.openError = .openFailed(mode: .shared, code: .exclusiveAccess)

        model.start()
        #expect(!model.snapshot.isConnected)
        #expect(model.snapshot.connectionState == .error(.openFailed(mode: .shared, code: .exclusiveAccess)))

        harness.transport.openError = nil
        model.retryDeviceConnect()

        #expect(model.snapshot.isConnected)
        #expect(harness.transport.connections.count == 1)
    }

    @Test("The blink test needs a connected, active runtime and ends on its timer or on request")
    func blinkTest() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        let harness = AppModelHarness(store: dir.store)
        let model = harness.model

        #expect(!model.startBlinkTest())

        model.start()
        #expect(!model.startBlinkTest(duration: .zero))
        #expect(model.startBlinkTest(duration: .seconds(1)))
        #expect(model.snapshot.isBlinkTestActive)
        harness.scheduler.advance(by: .seconds(1))
        #expect(!model.snapshot.isBlinkTestActive)

        #expect(model.startBlinkTest())
        model.stopBlinkTest()
        #expect(!model.snapshot.isBlinkTestActive)

        model.setPaused(true)
        #expect(!model.startBlinkTest())
    }
}

@Suite("AppModel: on-the-fly macro recording")
@MainActor
struct AppModelMacroRecordingTests {
    @Test("REC arms the recorder; cancelling leaves a notice that can be dismissed")
    func recArmsCancelsAndDismisses() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let model = harness.model
        let connection = try #require(harness.connection)

        connection.sendInput(CoreFrames.frame([.rec]))
        connection.sendInput(CoreFrames.frame())
        #expect(model.snapshot.macroRecording.phase == .awaitingTarget(profileID: CoreFixtures.alphaID))

        model.cancelMacroRecording()
        #expect(model.snapshot.macroRecording.phase == .idle)
        #expect(model.snapshot.macroRecording.lastNotice == .cancelled(reason: .userCancelled))

        model.dismissMacroRecordingNotice()
        #expect(model.snapshot.macroRecording.lastNotice == nil)
    }

    @Test("inspectRecordedMacro focuses the editor on the recorded profile, layer, and button")
    func inspectRecordedMacro() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeStartedHarness(in: dir).model
        model.selectedSection = .hardware

        model.inspectRecordedMacro(
            target: MacroRecordingTarget(profileID: CoreFixtures.betaID, layer: CoreFixtures.p1Shift1, button: .button3)
        )

        #expect(model.selectedProfileID == CoreFixtures.betaID)
        #expect(!model.followHardwareSwitch)
        #expect(model.editingLayer == CoreFixtures.p1Shift1)
        #expect(model.selectedControl == .button(.button3))
        #expect(model.selectedSection == .controls)

        model.inspectRecordedMacro(
            target: MacroRecordingTarget(profileID: CoreFixtures.missingID, layer: CoreFixtures.p2Base, button: .zoomIn)
        )

        #expect(model.selectedProfileID == CoreFixtures.betaID)
        #expect(model.editingLayer == CoreFixtures.p2Base)
        #expect(model.selectedControl == .button(.zoomIn))
    }

    @Test("A committed macro is saved into its profile, layer, and button")
    func commitSavesMacro() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let model = harness.model
        model.lastStoreError = "stale"
        let target = MacroRecordingTarget(profileID: CoreFixtures.alphaID, layer: CoreFixtures.p2Base, button: .button4)
        let commit = try #require(harness.coordinator.onRecordedMacroCommit)

        #expect(commit(target, CoreFixtures.recordedMacro) == .saved)

        let expected = ButtonBinding(action: .macro(CoreFixtures.recordedMacro))
        let inMemory = try #require(model.profiles.first { $0.id == CoreFixtures.alphaID })
        #expect(inMemory.layers[CoreFixtures.p2Base]?.buttons[.button4] == expected)
        #expect(inMemory.layers[CoreFixtures.p1Base] == CoreFixtures.alpha.layers[CoreFixtures.p1Base])
        let onDisk = try dir.store.loadProfile(id: CoreFixtures.alphaID)
        #expect(onDisk.layers[CoreFixtures.p2Base]?.buttons[.button4] == expected)
        #expect(model.lastStoreError == nil)
    }

    @Test("A commit into a removed profile fails without writing")
    func commitToRemovedProfileFails() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let target = MacroRecordingTarget(
            profileID: CoreFixtures.missingID, layer: CoreFixtures.p1Base, button: .button1)
        let commit = try #require(harness.coordinator.onRecordedMacroCommit)

        #expect(commit(target, CoreFixtures.recordedMacro) == .failed("The profile being recorded into was removed."))
        #expect(!dir.store.containsProfile(id: CoreFixtures.missingID))
    }

    @Test("A commit after shutdown fails without writing")
    func commitAfterShutdownFails() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let target = MacroRecordingTarget(profileID: CoreFixtures.alphaID, layer: CoreFixtures.p1Base, button: .button1)
        let commit = try #require(harness.coordinator.onRecordedMacroCommit)
        harness.model.shutdown()

        #expect(commit(target, CoreFixtures.recordedMacro) == .failed("OpenSWSC is shutting down."))
        #expect(try dir.store.loadProfile(id: CoreFixtures.alphaID) == CoreFixtures.alpha)
    }

    @Test("A commit disk error is reported only through the commit result, not lastStoreError")
    func commitDiskErrorLeavesStoreErrorUntouched() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let model = harness.model
        try StoreSeed.blockWrites(at: dir.store.profileURL(for: CoreFixtures.alphaID))
        let target = MacroRecordingTarget(profileID: CoreFixtures.alphaID, layer: CoreFixtures.p1Base, button: .button2)
        let commit = try #require(harness.coordinator.onRecordedMacroCommit)

        let result = commit(target, CoreFixtures.recordedMacro)

        guard case let .failed(message) = result else {
            Issue.record("Expected a failed commit, got \(result)")
            return
        }
        #expect(message.hasPrefix("Could not save \"Alpha\": "))
        #expect(model.lastStoreError == nil)
        #expect(model.profiles.first { $0.id == CoreFixtures.alphaID } == CoreFixtures.alpha)
    }

    @Test("A commit after the model is released fails with a clear message")
    func commitAfterModelReleaseFails() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        var harness: AppModelHarness? = AppModelHarness(store: dir.store)
        let coordinator = try #require(harness?.coordinator)
        let commit = try #require(coordinator.onRecordedMacroCommit)
        harness = nil
        let target = MacroRecordingTarget(profileID: CoreFixtures.alphaID, layer: CoreFixtures.p1Base, button: .button1)

        #expect(commit(target, CoreFixtures.recordedMacro) == .failed("Application state is unavailable."))
        #expect(harness == nil)
    }
}

@Suite("AppModel: permissions")
@MainActor
struct AppModelPermissionTests {
    @Test("Permission checks, requests, and System Settings links go through the runtime")
    func permissionPassThroughs() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeStartedHarness(in: dir)
        let model = harness.model
        #expect(model.snapshot.permissions.inputMonitoring == .granted)

        harness.permissions.inputMonitoring = .denied
        model.refreshPermissions()
        #expect(model.snapshot.permissions.inputMonitoring == .denied)

        model.requestInputMonitoring()
        model.requestAccessibility()
        #expect(harness.permissions.inputMonitoringRequests == 1)
        #expect(harness.permissions.accessibilityRequests == 1)

        model.openInputMonitoringSettings()
        model.openAccessibilitySettings()
        #expect(
            harness.permissions.openedURLs == [
                PermissionsMonitor.inputMonitoringSettingsURL, PermissionsMonitor.accessibilitySettingsURL,
            ]
        )
    }
}

@Suite("AppModel: Launch at Login")
@MainActor
struct AppModelLaunchAtLoginTests {
    @Test("refreshLoginItemStatus re-reads the status and clears a stale error")
    func refreshStatus() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let loginItems = FakeLoginItemManager(status: .notRegistered, lastError: .registrationFailed("old"))
        let model = try makeStartedHarness(in: dir, loginItems: loginItems).model
        #expect(model.loginItemError == "Could not enable Launch at Login: old")
        let refreshesBefore = loginItems.refreshCount
        loginItems.statusOnRefresh = .requiresApproval

        model.refreshLoginItemStatus()

        #expect(loginItems.refreshCount == refreshesBefore + 1)
        #expect(model.loginItemStatus == .requiresApproval)
        #expect(model.loginItemError == nil)
    }

    @Test("Enabling and disabling register the login item and persist the setting")
    func enableAndDisable() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let loginItems = FakeLoginItemManager()
        let model = try makeStartedHarness(in: dir, loginItems: loginItems).model

        #expect(model.setLaunchAtLogin(true))
        #expect(model.loginItemStatus == .enabled)
        #expect(model.loginItemError == nil)
        #expect(model.settings.launchAtLogin)
        #expect(try dir.store.loadSettings().launchAtLogin)

        #expect(model.setLaunchAtLogin(true))
        #expect(loginItems.setEnabledCalls == [true, true])

        #expect(model.setLaunchAtLogin(false))
        #expect(model.loginItemStatus == .notRegistered)
        #expect(!model.settings.launchAtLogin)
        #expect(try !dir.store.loadSettings().launchAtLogin)
    }

    @Test("A registration failure surfaces the error and keeps the setting")
    func enableFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let loginItems = FakeLoginItemManager()
        loginItems.setEnabledFailure = .registrationFailed("Operation not permitted")
        let model = try makeStartedHarness(in: dir, loginItems: loginItems).model

        #expect(!model.setLaunchAtLogin(true))

        #expect(model.loginItemStatus == .notRegistered)
        #expect(model.loginItemError == "Could not enable Launch at Login: Operation not permitted")
        #expect(!model.settings.launchAtLogin)
    }

    @Test("Changes made outside OpenSWSC update the status and error")
    func externalChange() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let loginItems = FakeLoginItemManager()
        let model = try makeStartedHarness(in: dir, loginItems: loginItems).model

        loginItems.simulateExternalChange(to: .unavailableOutsideAppBundle, error: .unavailableOutsideAppBundle)

        #expect(model.loginItemStatus == .unavailableOutsideAppBundle)
        #expect(model.loginItemError == LoginItemError.unavailableOutsideAppBundle.description)
    }

    @Test("openLoginItemsSettings returns the manager's result")
    func openLoginItemsSettings() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let loginItems = FakeLoginItemManager()
        let model = try makeStartedHarness(in: dir, loginItems: loginItems).model

        #expect(model.openLoginItemsSettings())
        loginItems.openSettingsResult = false
        #expect(!model.openLoginItemsSettings())
        #expect(loginItems.openSettingsCount == 2)
    }
}
