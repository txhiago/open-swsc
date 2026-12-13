// AppModel profile and settings writes against a temp-dir `ProfileStore`. Store failures are induced with
// real file-system conditions (an invalid value, a missing file, or a folder where a file must be written).

import Foundation
import OpenSWSCCore
import SWSCKit
import SWSCRuntime
import Testing

/// Builds a harness over a store that already holds `Alpha` and `Beta`.
@MainActor
private func makeHarness(in dir: TemporaryDirectory, settings: AppSettings? = nil) throws -> AppModelHarness {
    try dir.store.saveProfile(CoreFixtures.alpha)
    try dir.store.saveProfile(CoreFixtures.beta)
    if let settings {
        try dir.store.saveSettings(settings)
    }
    return AppModelHarness(store: dir.store)
}

@Suite("AppModel: creating and saving profiles")
@MainActor
struct AppModelProfileWriteTests {
    @Test("createProfile(name:) saves, sorts, selects, and hands the profile to the runtime")
    func createProfileByName() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeHarness(in: dir)
        let model = harness.model
        model.lastStoreError = "stale"

        let created = try #require(model.createProfile(name: "  Middle  "))

        #expect(created.name == "Middle")
        #expect(model.profiles.map(\.name) == ["Alpha", "Beta", "Middle"])
        #expect(model.selectedProfileID == created.id)
        #expect(model.lastStoreError == nil)
        #expect(try dir.store.loadProfile(id: created.id) == created)
        #expect(model.setManualProfilePin(created.id))
    }

    @Test("createProfile(name:) with a blank name fails without changing state")
    func createProfileWithBlankNameFails() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        #expect(model.createProfile(name: "   ") == nil)
        #expect(model.lastStoreError?.hasPrefix("Could not save \"\": ") == true)
        #expect(model.profiles.count == 2)
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
    }

    @Test("createProfile(from:) instantiates a template under a unique name")
    func createProfileFromTemplateUsesUniqueNames() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        let first = try #require(model.createProfile(from: .rtsGeneric))
        let second = try #require(model.createProfile(from: .rtsGeneric))

        #expect(first.name == "RTS Generic")
        #expect(second.name == "RTS Generic 2")
        #expect(first.id != second.id)
        #expect(model.selectedProfileID == second.id)
        #expect(dir.store.containsProfile(id: first.id))
        #expect(dir.store.containsProfile(id: second.id))
    }

    @Test("createProfile(from:) reports a store error when the profiles folder cannot be written")
    func createProfileFromTemplateFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        try FileManager.default.removeItem(at: dir.store.profilesDirectory)
        try StoreSeed.write("not a folder", to: dir.store.profilesDirectory)

        #expect(model.createProfile(from: .creativeTimeline) == nil)
        #expect(model.lastStoreError?.hasPrefix("Could not save \"Creative / Timeline\": ") == true)
        #expect(model.profiles.count == 2)
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
    }

    @Test("saveProfile stores an edit, re-sorts the list, and clears the last error")
    func saveProfileSuccess() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        model.lastStoreError = "stale"
        var edited = CoreFixtures.alpha
        edited.name = "Zulu"

        #expect(model.saveProfile(edited))

        #expect(model.profiles.map(\.name) == ["Beta", "Zulu"])
        #expect(model.lastStoreError == nil)
        #expect(try dir.store.loadProfile(id: CoreFixtures.alphaID).name == "Zulu")
    }

    @Test("saveProfile rejects an invalid profile and keeps the previous state")
    func saveProfileValidationFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        var invalid = CoreFixtures.alpha
        invalid.tuningOverride = HardwareTuning(xyDiscreteEngage: 5)

        #expect(!model.saveProfile(invalid))

        #expect(model.lastStoreError?.hasPrefix("Could not save \"Alpha\": ") == true)
        #expect(model.profiles.first { $0.id == CoreFixtures.alphaID } == CoreFixtures.alpha)
        #expect(try dir.store.loadProfile(id: CoreFixtures.alphaID) == CoreFixtures.alpha)
    }

    @Test("saveProfile reports a disk error and keeps the previous state")
    func saveProfileDiskFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        try StoreSeed.blockWrites(at: dir.store.profileURL(for: CoreFixtures.alphaID))
        var edited = CoreFixtures.alpha
        edited.name = "Renamed"

        #expect(!model.saveProfile(edited))

        #expect(model.lastStoreError?.hasPrefix("Could not save \"Renamed\": ") == true)
        #expect(model.profiles.map(\.name) == ["Alpha", "Beta"])
    }

    @Test("duplicateProfile saves and selects a copy under a new ID")
    func duplicateProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        let copy = try #require(model.duplicateProfile(id: CoreFixtures.alphaID))

        #expect(copy.name == "Alpha Copy")
        #expect(copy.id != CoreFixtures.alphaID)
        #expect(copy.layers == CoreFixtures.alpha.layers)
        #expect(model.selectedProfileID == copy.id)
        #expect(model.profiles.map(\.name) == ["Alpha", "Alpha Copy", "Beta"])
        #expect(dir.store.containsProfile(id: copy.id))
    }

    @Test("duplicateProfile with a missing ID reports an error")
    func duplicateMissingProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        #expect(model.duplicateProfile(id: CoreFixtures.missingID) == nil)
        #expect(model.lastStoreError == "The profile to duplicate no longer exists.")
        #expect(model.profiles.count == 2)
    }

    @Test("duplicateProfile reports a store error when the copy cannot be saved")
    func duplicateProfileStoreFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        try FileManager.default.removeItem(at: dir.store.profilesDirectory)
        try StoreSeed.write("not a folder", to: dir.store.profilesDirectory)

        #expect(model.duplicateProfile(id: CoreFixtures.betaID) == nil)
        #expect(model.lastStoreError?.hasPrefix("Could not save \"Beta Copy\": ") == true)
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
    }
}

@Suite("AppModel: deleting profiles and the default profile")
@MainActor
struct AppModelProfileDeleteTests {
    @Test("Deleting the selected default profile clears the default and selects another profile")
    func deleteSelectedDefault() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir, settings: AppSettings(defaultProfileID: CoreFixtures.alphaID)).model
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
        model.lastStoreError = "stale"

        #expect(model.deleteProfile(id: CoreFixtures.alphaID))

        #expect(model.profiles.map(\.id) == [CoreFixtures.betaID])
        #expect(model.settings.defaultProfileID == nil)
        #expect(try dir.store.loadSettings().defaultProfileID == nil)
        #expect(model.selectedProfileID == CoreFixtures.betaID)
        #expect(!dir.store.containsProfile(id: CoreFixtures.alphaID))
        #expect(model.lastStoreError == nil)
        #expect(!model.setManualProfilePin(CoreFixtures.alphaID))
    }

    @Test("Deleting another profile keeps the selection and the default")
    func deleteUnselectedProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir, settings: AppSettings(defaultProfileID: CoreFixtures.alphaID)).model

        #expect(model.deleteProfile(id: CoreFixtures.betaID))

        #expect(model.selectedProfileID == CoreFixtures.alphaID)
        #expect(model.settings.defaultProfileID == CoreFixtures.alphaID)
    }

    @Test("Deleting the last profile leaves an empty list and no selection")
    func deleteLastProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.store.saveProfile(CoreFixtures.alpha)
        let model = AppModelHarness(store: dir.store).model

        #expect(model.deleteProfile(id: CoreFixtures.alphaID))

        #expect(model.profiles.isEmpty)
        #expect(model.selectedProfileID == nil)
    }

    @Test("Deleting a profile that is not on disk reports a store error")
    func deleteMissingProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        #expect(!model.deleteProfile(id: CoreFixtures.missingID))

        #expect(model.lastStoreError?.hasPrefix("Could not delete the profile: ") == true)
        #expect(model.profiles.count == 2)
    }

    @Test("setDefaultProfile accepts a known ID and nil, and rejects a missing ID")
    func setDefaultProfile() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        #expect(model.setDefaultProfile(CoreFixtures.betaID))
        #expect(model.settings.defaultProfileID == CoreFixtures.betaID)
        #expect(try dir.store.loadSettings().defaultProfileID == CoreFixtures.betaID)

        #expect(model.setDefaultProfile(nil))
        #expect(model.settings.defaultProfileID == nil)

        #expect(!model.setDefaultProfile(CoreFixtures.missingID))
        #expect(model.lastStoreError == "The selected default profile no longer exists.")
        #expect(model.settings.defaultProfileID == nil)
    }
}

@Suite("AppModel: import and export")
@MainActor
struct AppModelImportExportTests {
    @Test("Export writes portable JSON; importing it again assigns a new ID and selects the import")
    func exportThenImport() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        let fileURL = dir.url.appendingPathComponent("exports/Alpha.json")
        model.lastStoreError = "stale"

        #expect(model.exportProfile(id: CoreFixtures.alphaID, to: fileURL))
        #expect(model.lastStoreError == nil)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        let imported = try #require(model.importProfile(from: fileURL))

        #expect(imported.id != CoreFixtures.alphaID)
        #expect(imported.name == "Alpha")
        #expect(model.selectedProfileID == imported.id)
        #expect(model.profiles.count == 3)
        #expect(model.lastStoreError == nil)
        #expect(dir.store.containsProfile(id: imported.id))
    }

    @Test("Importing with replaceExisting overwrites the profile in place")
    func importReplacingExisting() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        let fileURL = dir.url.appendingPathComponent("Alpha.json")
        #expect(model.exportProfile(id: CoreFixtures.alphaID, to: fileURL))

        let imported = try #require(model.importProfile(from: fileURL, conflictPolicy: .replaceExisting))

        #expect(imported.id == CoreFixtures.alphaID)
        #expect(model.profiles.count == 2)
    }

    @Test("Importing a missing or invalid file reports a store error")
    func importFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        let missing = dir.url.appendingPathComponent("missing.json")
        let invalid = dir.url.appendingPathComponent("invalid.json")
        try StoreSeed.write("[]", to: invalid)

        #expect(model.importProfile(from: missing) == nil)
        #expect(model.lastStoreError?.hasPrefix("Could not import missing.json: ") == true)

        #expect(model.importProfile(from: invalid) == nil)
        #expect(model.lastStoreError?.hasPrefix("Could not import invalid.json: ") == true)
        #expect(model.profiles.count == 2)
        #expect(model.selectedProfileID == CoreFixtures.alphaID)
    }

    @Test("Exporting an unknown profile reports a store error")
    func exportFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model

        #expect(!model.exportProfile(id: CoreFixtures.missingID, to: dir.url.appendingPathComponent("x.json")))
        #expect(model.lastStoreError?.hasPrefix("Could not export the profile: ") == true)
    }
}

@Suite("AppModel: settings")
@MainActor
struct AppModelSettingsTests {
    @Test("updateSettings saves, applies, and clears the last error")
    func updateSettingsSuccess() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let harness = try makeHarness(in: dir)
        let model = harness.model
        model.start()
        model.lastStoreError = "stale"
        var settings = model.settings
        settings.ledSettings.policy = .alwaysSolid
        settings.hidOpenMode = .seize

        #expect(model.updateSettings(settings))

        #expect(model.settings == settings)
        #expect(try dir.store.loadSettings() == settings)
        #expect(model.lastStoreError == nil)
        #expect(model.snapshot.openMode == .seize)
        #expect(harness.connection?.mode == .seize)
    }

    @Test("updateSettings rejects an out-of-range value and keeps the previous settings")
    func updateSettingsValidationFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        var settings = model.settings
        settings.globalTuning.xyDiscreteEngage = 5

        #expect(!model.updateSettings(settings))

        #expect(model.lastStoreError?.hasPrefix("Could not save the settings: ") == true)
        #expect(model.settings == .default)
    }

    @Test("updateSettings reports a disk error and keeps the previous settings")
    func updateSettingsDiskFailure() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let model = try makeHarness(in: dir).model
        try StoreSeed.blockWrites(at: dir.store.settingsURL)
        var settings = model.settings
        settings.recButtonMode = .regularButton

        #expect(!model.updateSettings(settings))

        #expect(model.lastStoreError?.hasPrefix("Could not save the settings: ") == true)
        #expect(model.settings.recButtonMode == .macroRecorder)
    }
}
