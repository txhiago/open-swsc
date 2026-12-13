// Offline Swift Testing suite for `LoginItemManager` (Stage 6.2, Issue #17).
// Uses fake `SystemHooks` only: never calls `SMAppService.mainApp` or modifies system login items.

import Foundation
import ServiceManagement
import Testing

@testable import SWSCRuntime

private struct FakeServiceError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
private final class FakeLoginItemEnvironment {
    var isBundledApp: Bool
    var status: LoginItemStatus
    var registerHandler: ((FakeLoginItemEnvironment) throws -> Void)?
    var unregisterHandler: ((FakeLoginItemEnvironment) throws -> Void)?
    var registerCalls = 0
    var unregisterCalls = 0
    var openSettingsCalls = 0
    var openSettingsResult = true

    init(isBundledApp: Bool = true, status: LoginItemStatus = .notRegistered) {
        self.isBundledApp = isBundledApp
        self.status = status
    }

    func makeHooks() -> LoginItemManager.SystemHooks {
        LoginItemManager.SystemHooks(
            isBundledApp: { self.isBundledApp },
            readStatus: { self.status },
            register: {
                self.registerCalls += 1
                if let handler = self.registerHandler {
                    try handler(self)
                } else {
                    self.status = .enabled
                }
            },
            unregister: {
                self.unregisterCalls += 1
                if let handler = self.unregisterHandler {
                    try handler(self)
                } else {
                    self.status = .notRegistered
                }
            },
            openLoginItemsSettings: {
                self.openSettingsCalls += 1
                return self.openSettingsResult
            }
        )
    }
}

@Suite("LoginItemManager")
@MainActor
struct LoginItemManagerTests {
    @Test("Reports unavailableOutsideAppBundle and never calls SMAppService when unbundled")
    func unbundledGracefulHandling() {
        let env = FakeLoginItemEnvironment(isBundledApp: false, status: .notRegistered)
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(manager.status == .unavailableOutsideAppBundle)
        #expect(!manager.status.isAvailable)
        #expect(!manager.status.isRegisteredOrPending)
        #expect(manager.lastError == nil)

        let enabledResult = manager.setEnabled(true)
        #expect(!enabledResult)
        #expect(manager.status == .unavailableOutsideAppBundle)
        #expect(manager.lastError == .unavailableOutsideAppBundle)
        #expect(env.registerCalls == 0)
        #expect(env.unregisterCalls == 0)
    }

    @Test("Registers and unregisters cleanly when running from an app bundle")
    func registerAndUnregisterHappyPath() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .notRegistered)
        let manager = LoginItemManager(hooks: env.makeHooks())
        var observed: [LoginItemStatus] = []
        manager.onChange = { observed.append($0) }

        #expect(manager.status == .notRegistered)
        #expect(manager.setEnabled(true))
        #expect(manager.status == .enabled)
        #expect(manager.status.isRegisteredOrPending)
        #expect(manager.lastError == nil)
        #expect(env.registerCalls == 1)

        #expect(manager.setEnabled(false))
        #expect(manager.status == .notRegistered)
        #expect(!manager.status.isRegisteredOrPending)
        #expect(manager.lastError == nil)
        #expect(env.unregisterCalls == 1)
        #expect(observed == [.enabled, .notRegistered])
    }

    @Test("Treats EPERM transitioning into requiresApproval as pending approval rather than failure")
    func requiresApprovalOnRegisterThrow() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .notRegistered)
        env.registerHandler = { state in
            state.status = .requiresApproval
            throw FakeServiceError(message: "Operation not permitted")
        }
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(manager.setEnabled(true))
        #expect(manager.status == .requiresApproval)
        #expect(manager.status.isRegisteredOrPending)
        #expect(manager.lastError == nil)
    }

    @Test("Surfaces registrationFailed when register throws and status stays notRegistered")
    func registerFailureSetsError() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .notRegistered)
        env.registerHandler = { _ in
            throw FakeServiceError(message: "Invalid code signature")
        }
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(!manager.setEnabled(true))
        #expect(manager.status == .notRegistered)
        #expect(manager.lastError == .registrationFailed("Invalid code signature"))

        // Refresh clears stale error once OS status changes externally
        env.status = .enabled
        #expect(manager.refresh() == .enabled)
        #expect(manager.lastError == nil)
    }

    @Test("Treats unregister throwing while already notRegistered as cleanly disabled")
    func unregisterAlreadyDisabledIsIdempotent() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .notRegistered)
        env.unregisterHandler = { _ in
            throw FakeServiceError(message: "Service not registered")
        }
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(manager.setEnabled(false))
        #expect(manager.status == .notRegistered)
        #expect(manager.lastError == nil)
    }

    @Test("Surfaces unregistrationFailed when unregister throws and item remains enabled")
    func unregisterFailureSetsError() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .enabled)
        env.unregisterHandler = { _ in
            throw FakeServiceError(message: "Busy")
        }
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(!manager.setEnabled(false))
        #expect(manager.status == .enabled)
        #expect(manager.lastError == .unregistrationFailed("Busy"))
    }

    @Test("openLoginItemsSettings forwards to hook and SMAppService.Status mapping covers every case")
    func openSettingsAndStatusMapping() {
        let env = FakeLoginItemEnvironment(isBundledApp: true, status: .requiresApproval)
        let manager = LoginItemManager(hooks: env.makeHooks())

        #expect(manager.openLoginItemsSettings())
        #expect(env.openSettingsCalls == 1)

        #expect(LoginItemManager.mapServiceStatus(.enabled) == .enabled)
        #expect(LoginItemManager.mapServiceStatus(.notRegistered) == .notRegistered)
        #expect(LoginItemManager.mapServiceStatus(.requiresApproval) == .requiresApproval)
        #expect(LoginItemManager.mapServiceStatus(.notFound) == .notFound)

        for status in [
            LoginItemStatus.enabled,
            .notRegistered,
            .requiresApproval,
            .notFound,
            .unavailableOutsideAppBundle,
        ] {
            #expect(!LoginItemManager.statusTitle(for: status).isEmpty)
            #expect(!LoginItemManager.statusDescription(for: status).isEmpty)
        }
    }
}
