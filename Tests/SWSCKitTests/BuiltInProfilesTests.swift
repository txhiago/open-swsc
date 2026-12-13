// Offline validation and round-trip tests for Stage 6.2 built-in starter profiles (`BuiltInProfiles`).

import Foundation
import Testing

@testable import SWSCKit

@Suite("Built-in starter profiles")
struct BuiltInProfilesTests {
    @Test("Every template validates and round-trips cleanly through ProfileStore")
    func everyTemplateValidatesAndRoundTripsThroughStore() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("swsc-builtin-profiles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = ProfileStore(rootDirectory: tempRoot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let decoder = JSONDecoder()

        for template in BuiltInProfiles.allTemplates {
            let profile = template.makeProfile()
            try profile.validate()
            #expect(profile.schemaVersion == ProfileSchema.currentVersion)
            #expect(profile.name == template.displayName)
            #expect(profile.tuningOverride == nil)
            #expect(profile.associatedBundleIDs.isEmpty)
            #expect(!profile.layers.isEmpty)

            // Raw JSON Codable round-trip
            let encoded = try encoder.encode(profile)
            let decoded = try decoder.decode(Profile.self, from: encoded)
            #expect(decoded == profile)

            // ProfileStore save + reload round-trip
            let saved = try store.saveProfile(profile)
            #expect(saved == profile)
            let loaded = try store.loadProfile(id: profile.id)
            #expect(loaded == profile)
        }

        let allLoaded = try store.loadProfiles()
        #expect(allLoaded.failures.isEmpty)
        #expect(allLoaded.profiles.count == BuiltInProfiles.allTemplates.count)
    }

    @Test("Instantiating a template generates fresh UUIDs and honors custom names")
    func freshUUIDsAndCustomName() throws {
        let first = BuiltInProfileTemplate.rtsGeneric.makeProfile()
        let second = BuiltInProfileTemplate.rtsGeneric.makeProfile()
        #expect(first.id != second.id)

        let custom = BuiltInProfileTemplate.creativeTimeline.makeProfile(name: "  DaVinci Resolve  ")
        #expect(custom.name == "DaVinci Resolve")
        try custom.validate()

        let blankName = BuiltInProfileTemplate.macOSProductivity.makeProfile(name: "   ")
        #expect(blankName.name == BuiltInProfileTemplate.macOSProductivity.displayName)
        try blankName.validate()
    }

    @Test("First-launch default profile is non-empty, valid, and inherits verified defaults")
    func firstLaunchDefaultProfile() throws {
        let starter = BuiltInProfiles.firstLaunchDefaultProfile()
        try starter.validate()
        #expect(starter.name == BuiltInProfiles.defaultStarterTemplate.displayName)
        #expect(starter.tuningOverride == nil)
        #expect(starter.effectiveTuning(global: .default) == HardwareTuning.default)
        #expect(starter.layers[LayerKey(position: .position1, shiftMask: .base)] != nil)
    }

    @Test("RTS Generic maps puck pan, twist, Zoom, and Switch 1-3 + Shift 1-3 bindings")
    func rtsGenericCoverage() throws {
        let profile = BuiltInProfileTemplate.rtsGeneric.makeProfile()
        try profile.validate()

        if case let .discreteDirections(left, right, forward, back) = profile.defaultAxes.xy {
            #expect(left != nil && right != nil && forward != nil && back != nil)
        } else {
            Issue.record("Expected RTS Generic X/Y default axes to use discreteDirections")
        }

        if case let .discreteDirections(ccw, cw) = profile.defaultAxes.rz {
            #expect(ccw != nil && cw != nil)
        } else {
            Issue.record("Expected RTS Generic Rz default axes to use discreteDirections")
        }

        let p1Base = try #require(profile.layers[LayerKey(position: .position1, shiftMask: .base)])
        for button in [MappableButton.button1, .button2, .button3, .button4, .button5, .button6, .zoomIn, .zoomOut] {
            #expect(p1Base.buttons[button] != nil)
        }
        #expect(profile.layers[LayerKey(position: .position1, shiftMask: .shift1)] != nil)
        #expect(profile.layers[LayerKey(position: .position1, shiftMask: .shift2)] != nil)
        #expect(profile.layers[LayerKey(position: .position1, shiftMask: .shift3)] != nil)
        #expect(profile.layers[LayerKey(position: .position2, shiftMask: .base)] != nil)
        #expect(profile.layers[LayerKey(position: .position3, shiftMask: .base)] != nil)
    }

    @Test("macOS Productivity maps smooth 2D scroll, tab twist, and Spaces layer")
    func macOSProductivityCoverage() throws {
        let profile = BuiltInProfileTemplate.macOSProductivity.makeProfile()
        try profile.validate()

        if case .continuousScroll = profile.defaultAxes.xy {
            // Expected
        } else {
            Issue.record("Expected macOS Productivity X/Y default axes to use continuousScroll")
        }

        if case let .discreteDirections(ccw, cw) = profile.defaultAxes.rz {
            #expect(ccw != nil && cw != nil)
        } else {
            Issue.record("Expected macOS Productivity Rz default axes to use discreteDirections")
        }

        let switch2 = try #require(profile.layers[LayerKey(position: .position2, shiftMask: .base)])
        #expect(switch2.axesOverride != nil)
    }

    @Test("Creative / Timeline maps timeline scroll, frame nudge twist, and canvas drag layer")
    func creativeTimelineCoverage() throws {
        let profile = BuiltInProfileTemplate.creativeTimeline.makeProfile()
        try profile.validate()

        if case .continuousScroll = profile.defaultAxes.xy {
            // Expected
        } else {
            Issue.record("Expected Creative / Timeline X/Y default axes to use continuousScroll")
        }

        if case let .discreteDirections(ccw, cw) = profile.defaultAxes.rz {
            #expect(ccw != nil && cw != nil)
        } else {
            Issue.record("Expected Creative / Timeline Rz default axes to use discreteDirections")
        }

        let canvasLayer = try #require(profile.layers[LayerKey(position: .position2, shiftMask: .base)])
        if case let .continuousMouse(_, _, _, _, holdMouseButton) = canvasLayer.axesOverride?.xy {
            #expect(holdMouseButton == .middle)
        } else {
            Issue.record("Expected Creative / Timeline Switch 2 X/Y to pan canvas with middle mouse drag")
        }
    }

    @Test("No built-in template leaves REC pre-bound so Stage 6 recording works cleanly")
    func noTemplatePreBindsRec() {
        for template in BuiltInProfiles.allTemplates {
            let profile = template.makeProfile()
            for layer in profile.layers.values {
                #expect(layer.buttons[.rec] == nil)
            }
        }
    }

    @Test("uniqueName increments suffixes case-insensitively without collisions")
    func uniqueNameDeduplication() {
        #expect(BuiltInProfiles.uniqueName(base: "RTS Generic", existingNames: []) == "RTS Generic")
        #expect(BuiltInProfiles.uniqueName(base: "RTS Generic", existingNames: ["rts generic"]) == "RTS Generic 2")
        #expect(
            BuiltInProfiles.uniqueName(
                base: "RTS Generic",
                existingNames: ["RTS Generic", "RTS Generic 2", "  rts generic 3 "]
            ) == "RTS Generic 4"
        )
        #expect(BuiltInProfiles.uniqueName(base: "   ", existingNames: ["Profile"]) == "Profile 2")
    }
}
