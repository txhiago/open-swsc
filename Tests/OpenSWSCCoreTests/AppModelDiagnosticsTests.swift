// AppModel's plain-text diagnostic summary, its static `describe` helpers, and the small
// `EditableControl` and `MainSection` view vocabularies.

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

@Suite("AppModel: diagnostic summary")
@MainActor
struct AppModelDiagnosticSummaryTests {
    @Test("A clean, connected state lists the runtime, profile, LEDs, and store without problem lines")
    func cleanSummary() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        let harness = AppModelHarness(store: dir.store, loginItems: FakeLoginItemManager(status: .enabled))
        let model = harness.model
        model.start()

        let summary = model.diagnosticSummary()
        let lines = summary.components(separatedBy: "\n")

        #expect(lines.first?.hasPrefix("OpenSWSC ") == true)
        #expect(lines.contains { $0.hasPrefix("Bundle: ") })
        #expect(lines.contains { $0.hasPrefix("macOS: ") })
        #expect(lines.contains("Running: true, paused: false, suspended for sleep: false"))
        #expect(lines.contains("Connection: Connected: SideWinder Strategic Commander, open mode: shared"))
        #expect(lines.contains("Input Monitoring: granted, Accessibility: trusted (synthesis: trusted)"))
        #expect(lines.contains("Launch at Login: enabled"))
        #expect(lines.contains("REC button mode: macroRecorder, recording: idle"))
        #expect(lines.contains("Profile: Alpha (first profile), 1 profile(s)"))
        #expect(lines.contains { $0.hasPrefix("Switch: 1, layer: p1-s0, shift mask: ") })
        #expect(lines.contains { $0.hasPrefix("LEDs desired: ") && !$0.hasSuffix("applied: none") })
        #expect(lines.contains { $0.hasPrefix("Blink desired: ") })
        #expect(lines.contains("Store: \(dir.store.rootDirectory.path)"))
        #expect(!summary.contains("Last warning:"))
        #expect(!summary.contains("Store error:"))
        #expect(!summary.contains("Store warning:"))
        #expect(!summary.contains("Guidance:"))
        #expect(!summary.contains("Profile layers"))
    }

    @Test("Warnings, store problems, and permission guidance are appended")
    func summaryWithProblems() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try StoreSeed.write("{", to: dir.store.settingsURL)
        try StoreSeed.write("garbage", to: dir.store.profileURL(for: CoreFixtures.betaID))
        let harness = AppModelHarness(store: dir.store)
        let model = harness.model
        harness.transport.initialReport = [0xFF]
        harness.permissions.inputMonitoring = .denied
        model.start()

        let summary = model.diagnosticSummary()
        let lines = summary.components(separatedBy: "\n")

        #expect(lines.contains { $0.hasPrefix("Last warning: ") })
        #expect(lines.contains { $0.hasPrefix("Store error: Settings could not be loaded") })
        #expect(lines.contains { $0.hasPrefix("Store warning: Skipped ") })
        #expect(lines.contains { $0.hasPrefix("Guidance: ") })
        #expect(lines.contains { $0.hasPrefix("Input Monitoring: denied") })
    }

    @Test("Without profiles the summary says so")
    func summaryWithoutProfiles() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        let model = AppModelHarness(store: dir.store, attached: false).model
        #expect(model.deleteProfile(id: CoreFixtures.alphaID))
        model.start()

        let lines = model.diagnosticSummary().components(separatedBy: "\n")

        #expect(lines.contains("Profile: none (no profiles), 0 profile(s)"))
        #expect(lines.contains { $0.hasPrefix("Connection: Waiting for the controller, ") })
        #expect(lines.contains { $0.hasPrefix("LEDs desired: ") && $0.hasSuffix("applied: none") })
        #expect(lines.contains { $0.hasPrefix("Blink desired: ") && $0.hasSuffix("applied: none") })
    }
}

@Suite("AppModel: describe helpers")
@MainActor
struct AppModelDescribeTests {
    @Test("Connection states")
    func connectionStates() {
        let named = HIDDeviceInfo(product: "Commander X")
        let error = DeviceSessionError.openFailed(mode: .shared, code: .exclusiveAccess)

        #expect(AppModel.describe(DeviceSessionState.stopped) == "Stopped")
        #expect(AppModel.describe(DeviceSessionState.waitingForDevice) == "Waiting for the controller")
        #expect(AppModel.describe(DeviceSessionState.connected(named)) == "Connected: Commander X")
        #expect(AppModel.describe(DeviceSessionState.connected(HIDDeviceInfo())) == "Connected: Strategic Commander")
        #expect(AppModel.describe(DeviceSessionState.error(error)) == error.message)
        #expect(error.message.hasPrefix("OpenSWSC could not open the Strategic Commander in shared mode ("))
    }

    @Test("Profile resolution reasons")
    func resolutionReasons() {
        let cases: [(ProfileResolutionReason, String)] = [
            (.manualPin, "pinned"),
            (.preservedForSelfApp, "kept while OpenSWSC is in front"),
            (.appMatch(bundleID: "com.example.game"), "matches com.example.game"),
            (.defaultProfile, "default profile"),
            (.firstProfile, "first profile"),
            (.noProfiles, "no profiles"),
        ]
        for (reason, expected) in cases {
            #expect(AppModel.describe(reason) == expected)
        }
    }

    @Test("Shift masks")
    func shiftMasks() {
        #expect(AppModel.describe(ShiftMask.base) == "Base")
        #expect(AppModel.describe(ShiftMask.shift2) == "Shift 2")
        #expect(AppModel.describe(ShiftMask([.shift1, .shift3])) == "Shift 1 + Shift 3")
        #expect(AppModel.describe(ShiftMask([.shift1, .shift2, .shift3])) == "Shift 1 + Shift 2 + Shift 3")
    }

    @Test("Macro recording phases")
    func recordingPhases() {
        let target = MacroRecordingTarget(
            profileID: CoreFixtures.alphaID, layer: CoreFixtures.p1Shift1, button: .button2)

        #expect(AppModel.describe(MacroRecordingPhase.idle) == "idle")
        #expect(
            AppModel.describe(MacroRecordingPhase.awaitingTarget(profileID: CoreFixtures.alphaID))
                == "awaiting target button")
        #expect(
            AppModel.describe(MacroRecordingPhase.recording(target: target, stepCount: 4))
                == "recording button2 in p1-s1 (4 steps)"
        )
    }
}

@Suite("EditableControl and MainSection")
struct EditableControlAndSectionTests {
    @Test("Every editable control is listed once, buttons first, with display names")
    func editableControls() {
        let all = EditableControl.allCases

        #expect(all.count == 11)
        #expect(Set(all).count == 11)
        #expect(all.prefix(9) == ArraySlice(MappableButton.allCases.map(EditableControl.button)))
        #expect(all.suffix(2) == [.puckXY, .puckRz])
        #expect(EditableControl.puckXY.displayName == "Puck X/Y")
        #expect(EditableControl.puckRz.displayName == "Puck Twist (Rz)")
        for button in MappableButton.allCases {
            #expect(EditableControl.button(button).displayName == button.physicalButton.displayName)
        }
    }

    @Test("Sections have stable IDs, titles, and SF Symbols")
    func sections() {
        #expect(MainSection.allCases == [.controls, .hardware, .permissions])
        #expect(MainSection.allCases.map(\.id) == ["controls", "hardware", "permissions"])
        #expect(MainSection.allCases.map(\.title) == ["Controls & Profiles", "Hardware & LEDs", "Permissions"])
        #expect(MainSection.allCases.map(\.systemImage) == ["gamecontroller", "lightbulb", "lock.shield"])
    }
}
