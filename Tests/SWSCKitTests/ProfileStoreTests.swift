import Foundation
import Testing

@testable import SWSCKit

/// A `ProfileStore` rooted in a fresh temporary directory.
struct TemporaryStore: ~Copyable {
    let directory: URL
    let store: ProfileStore

    init(migrator: ProfileSchemaMigrator = ProfileSchemaMigrator()) throws {
        directory = try ProfileFixtures.makeTemporaryDirectory()
        store = ProfileStore(rootDirectory: directory, migrator: migrator)
    }

    deinit {
        ProfileFixtures.cleanUp(directory)
    }

    /// Every entry in `profiles/`, including hidden files.
    func profileDirectoryEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.profilesDirectory.path).sorted()
    }

    func rootEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }
}

@Suite("ProfileStore: layout & settings")
struct ProfileStoreLayoutTests {
    @Test func defaultRootDirectory() {
        let path = ProfileStore.defaultRootDirectory.path
        #expect(path.hasSuffix("/Library/Application Support/open-swsc"))
        #expect(ProfileStore().rootDirectory == ProfileStore.defaultRootDirectory)
    }

    @Test func layout() throws {
        let root = URL(fileURLWithPath: "/tmp/swsc-layout", isDirectory: true)
        let store = ProfileStore(rootDirectory: root)
        let id = ProfileFixtures.goldenProfileID
        #expect(store.settingsURL.path == "/tmp/swsc-layout/settings.json")
        #expect(store.profilesDirectory.path == "/tmp/swsc-layout/profiles")
        #expect(store.profileURL(for: id).path == "/tmp/swsc-layout/profiles/8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0.json")
    }

    @Test func emptyStoreLoadsDefaults() throws {
        let temp = try TemporaryStore()
        let snapshot = try temp.store.load()
        #expect(snapshot.collection == ProfileCollection(profiles: [], settings: .default))
        #expect(snapshot.failures.isEmpty)
        // Loading never creates files.
        #expect(try temp.rootEntries().isEmpty)
    }

    @Test func settingsRoundTripOnDisk() throws {
        let temp = try TemporaryStore()
        var settings = AppSettings.default
        settings.hidOpenMode = .seize
        settings.defaultProfileID = ProfileFixtures.goldenProfileID
        settings.ledSettings.blinkOnMilliseconds = 1360
        try temp.store.saveSettings(settings)
        #expect(try temp.store.loadSettings() == settings)

        let data = try Data(contentsOf: temp.store.settingsURL)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.hasPrefix("{\n  \"defaultProfileID\" : \"8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0\",\n"))
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(text.hasSuffix("}\n"))
        #expect(try temp.rootEntries() == ["settings.json"])
    }

    @Test func futureSettingsFileIsRejected() throws {
        let temp = try TemporaryStore()
        try Data(#"{"schemaVersion": 2}"#.utf8).write(to: temp.store.settingsURL)
        #expect(
            ProfileFixtures.storeError { _ = try temp.store.loadSettings() }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
        #expect(
            ProfileFixtures.storeError { _ = try temp.store.load() }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
    }

    @Test func corruptSettingsFileIsMalformed() throws {
        let temp = try TemporaryStore()
        try Data("{ not json".utf8).write(to: temp.store.settingsURL)
        let error = ProfileFixtures.storeError { _ = try temp.store.loadSettings() }
        guard case .malformedJSON = error else {
            Issue.record("Expected malformedJSON, got \(String(describing: error))")
            return
        }
    }
}

@Suite("ProfileStore: profile persistence")
struct ProfileStorePersistenceTests {
    @Test func saveAndLoadProfile() throws {
        let temp = try TemporaryStore()
        let saved = try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        #expect(saved == ProfileFixtures.goldenProfile)
        #expect(try temp.profileDirectoryEntries() == ["8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0.json"])
        #expect(try temp.store.loadProfile(id: saved.id) == saved)

        // The stored file is exactly the pretty-printed, sorted-key encoding.
        let data = try Data(contentsOf: temp.store.profileURL(for: saved.id))
        #expect(data == (try ProfileJSON.encode(saved)))
        #expect(try ProfileFixtures.jsonObject(data) == ProfileFixtures.jsonObject(ProfileFixtures.goldenProfileJSON))
    }

    @Test func saveNormalizes() throws {
        let temp = try TemporaryStore()
        var profile = ProfileFixtures.goldenProfile
        profile.name = "  Spaced  "
        profile.associatedBundleIDs = ["COM.Example.App", "com.example.app", " "]
        let saved = try temp.store.saveProfile(profile)
        #expect(saved.name == "Spaced")
        #expect(saved.associatedBundleIDs == ["com.example.app"])
        #expect(try temp.store.loadProfile(id: profile.id) == saved)
    }

    @Test func overwriteReplacesContentAtomically() throws {
        let temp = try TemporaryStore()
        var profile = ProfileFixtures.goldenProfile
        try temp.store.saveProfile(profile)
        profile.name = "Renamed"
        profile.layers[LayerKey(position: .position2, shiftMask: .shift2)] = Layer(buttons: [
            .rec: ButtonBinding(action: .disabled)
        ])
        try temp.store.saveProfile(profile)
        #expect(try temp.store.loadProfile(id: profile.id) == profile)
        // No temporary siblings are left behind.
        #expect(try temp.profileDirectoryEntries() == ["8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0.json"])
    }

    @Test func invalidSaveKeepsPreviousFileIntact() throws {
        let temp = try TemporaryStore()
        let profile = ProfileFixtures.goldenProfile
        try temp.store.saveProfile(profile)
        let url = temp.store.profileURL(for: profile.id)
        let before = try Data(contentsOf: url)

        var invalid = profile
        invalid.tuningOverride = HardwareTuning(xyDiscreteEngage: 600)
        #expect(
            ProfileFixtures.storeError { try temp.store.saveProfile(invalid) }
                == .invalidValue(field: "tuningOverride.xyDiscreteEngage", value: "600", expected: "20...500"))
        #expect(try Data(contentsOf: url) == before)
        #expect(try temp.profileDirectoryEntries() == [url.lastPathComponent])
    }

    @Test func atomicWriteReplacesExistingFileAndCleansUp() throws {
        let temp = try TemporaryStore()
        let destination = temp.directory.appendingPathComponent("nested/dir/file.json")
        try temp.store.writeAtomically(Data("one".utf8), to: destination)
        try temp.store.writeAtomically(Data("two".utf8), to: destination)
        #expect(try Data(contentsOf: destination) == Data("two".utf8))
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path) == [
                "file.json"
            ])
    }

    @Test func failedAtomicWriteLeavesNoTemporaryFile() throws {
        let temp = try TemporaryStore()
        // The destination is an existing non-empty directory, so the final rename fails.
        let destination = temp.directory.appendingPathComponent("occupied", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: destination.appendingPathComponent("inner.txt"))
        let error = ProfileFixtures.storeError { try temp.store.writeAtomically(Data("x".utf8), to: destination) }
        guard case let .fileSystem(operation, path, _) = error else {
            Issue.record("Expected fileSystem error, got \(String(describing: error))")
            return
        }
        #expect(operation == "replace")
        #expect(path == destination.path)
        #expect(try temp.rootEntries() == ["occupied"])
    }

    @Test func loadProfilesIgnoresHiddenAndNonJSONFiles() throws {
        let temp = try TemporaryStore()
        try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        let profiles = temp.store.profilesDirectory
        // A temporary file left behind by a crash mid-write, plus unrelated files.
        try Data("{ partial".utf8).write(
            to: profiles.appendingPathComponent(".8F3C6E7B-9A1D-4F24-9C52-1C942F6E11A0.json.ABC.tmp"))
        try Data("notes".utf8).write(to: profiles.appendingPathComponent("README.txt"))
        let (loaded, failures) = try temp.store.loadProfiles()
        #expect(loaded == [ProfileFixtures.goldenProfile])
        #expect(failures.isEmpty)
    }

    @Test func invalidFilesAreReportedWithoutBlockingValidOnes() throws {
        let temp = try TemporaryStore()
        try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        try temp.store.saveProfile(ProfileFixtures.kitchenSinkProfile)
        let profiles = temp.store.profilesDirectory

        let corruptURL = profiles.appendingPathComponent("11111111-1111-4111-8111-111111111111.json")
        try Data("{ not json".utf8).write(to: corruptURL)

        // A valid profile stored under the wrong file name.
        let mismatchURL = profiles.appendingPathComponent("22222222-2222-4222-8222-222222222222.json")
        try ProfileJSON.encode(Profile(id: UUID.fixture("33333333-3333-4333-8333-333333333333"), name: "Moved"))
            .write(to: mismatchURL)

        let futureURL = profiles.appendingPathComponent("44444444-4444-4444-8444-444444444444.json")
        try Data(#"{"schemaVersion": 7}"#.utf8).write(to: futureURL)

        let snapshot = try temp.store.load()
        #expect(snapshot.collection.profiles.map(\.name) == ["Kitchen Sink", "RTS Generic"])
        #expect(snapshot.failures.count == 3)
        #expect(
            snapshot.failures.map(\.fileURL.lastPathComponent) == [
                corruptURL.lastPathComponent, mismatchURL.lastPathComponent, futureURL.lastPathComponent,
            ])
        guard case .malformedJSON = snapshot.failures[0].error else {
            Issue.record("Expected malformedJSON, got \(snapshot.failures[0].error)")
            return
        }
        #expect(
            snapshot.failures[1].error
                == .profileIDMismatch(
                    fileName: mismatchURL.lastPathComponent,
                    profileID: UUID.fixture("33333333-3333-4333-8333-333333333333")
                ))
        #expect(snapshot.failures[2].error == .unsupportedSchemaVersion(found: 7, supported: 1))
    }

    @Test func profilesAreSortedByName() throws {
        let temp = try TemporaryStore()
        for name in ["zeta", "Alpha", "beta"] {
            try temp.store.saveProfile(Profile(name: name))
        }
        #expect(try temp.store.loadProfiles().profiles.map(\.name) == ["Alpha", "beta", "zeta"])
    }

    @Test func deleteProfile() throws {
        let temp = try TemporaryStore()
        let profile = try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        #expect(temp.store.containsProfile(id: profile.id))
        try temp.store.deleteProfile(id: profile.id)
        #expect(!temp.store.containsProfile(id: profile.id))
        #expect(
            ProfileFixtures.storeError { try temp.store.deleteProfile(id: profile.id) } == .profileNotFound(profile.id))
        #expect(
            ProfileFixtures.storeError { _ = try temp.store.loadProfile(id: profile.id) }
                == .profileNotFound(profile.id))
    }
}

@Suite("ProfileStore: import & export")
struct ProfileStoreImportExportTests {
    @Test func exportMatchesStoredFile() throws {
        let temp = try TemporaryStore()
        let profile = try temp.store.saveProfile(ProfileFixtures.kitchenSinkProfile)
        let exported = try temp.store.exportData(for: profile)
        #expect(exported == (try Data(contentsOf: temp.store.profileURL(for: profile.id))))

        let destination = temp.directory.appendingPathComponent("exports/Kitchen Sink.json")
        try temp.store.exportProfile(id: profile.id, to: destination)
        #expect(try Data(contentsOf: destination) == exported)
    }

    @Test func exportRejectsInvalidProfile() throws {
        let temp = try TemporaryStore()
        var profile = ProfileFixtures.goldenProfile
        profile.name = "   "
        #expect(ProfileFixtures.storeError { _ = try temp.store.exportData(for: profile) } == .emptyProfileName)
        #expect(
            ProfileFixtures.storeError {
                try temp.store.exportProfile(
                    id: UUID.fixture("55555555-5555-4555-8555-555555555555"),
                    to: temp.directory.appendingPathComponent("x.json"))
            }
                == .profileNotFound(UUID.fixture("55555555-5555-4555-8555-555555555555")))
    }

    @Test func importGoldenIntoEmptyStoreKeepsID() throws {
        let temp = try TemporaryStore()
        let imported = try temp.store.importProfile(from: Data(ProfileFixtures.goldenProfileJSON.utf8))
        #expect(imported == ProfileFixtures.goldenProfile)
        #expect(try temp.store.loadProfile(id: ProfileFixtures.goldenProfileID) == imported)
    }

    @Test func importWithExistingIDAssignsFreshUUIDByDefault() throws {
        let temp = try TemporaryStore()
        let original = try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        var incoming = original
        incoming.name = "Imported Copy"
        let imported = try temp.store.importProfile(from: ProfileJSON.encode(incoming))
        #expect(imported.id != original.id)
        #expect(imported.name == "Imported Copy")
        #expect(try temp.store.loadProfile(id: original.id) == original)
        #expect(try temp.store.loadProfile(id: imported.id) == imported)
        #expect(try temp.store.loadProfiles().profiles.count == 2)

        // Everything except the ID survives the import.
        var expected = incoming
        expected.id = imported.id
        #expect(imported == expected)
    }

    @Test func importWithReplacePolicyOverwrites() throws {
        let temp = try TemporaryStore()
        let original = try temp.store.saveProfile(ProfileFixtures.goldenProfile)
        var incoming = original
        incoming.name = "Replacement"
        let imported = try temp.store.importProfile(
            from: ProfileJSON.encode(incoming), conflictPolicy: .replaceExisting)
        #expect(imported.id == original.id)
        #expect(try temp.store.loadProfiles().profiles == [incoming])
    }

    @Test func importFromFileURL() throws {
        let source = try TemporaryStore()
        let destination = try TemporaryStore()
        let profile = try source.store.saveProfile(ProfileFixtures.kitchenSinkProfile)
        let exportURL = source.directory.appendingPathComponent("export.json")
        try source.store.exportProfile(id: profile.id, to: exportURL)
        let imported = try destination.store.importProfile(contentsOf: exportURL)
        #expect(imported == profile)
        #expect(try destination.store.loadProfile(id: profile.id) == profile)
    }

    @Test func importRejectsInvalidData() throws {
        let temp = try TemporaryStore()
        let future = try ProfileFixtures.goldenJSON(replacing: #""schemaVersion": 1"#, with: #""schemaVersion": 2"#)
        #expect(
            ProfileFixtures.storeError { try temp.store.importProfile(from: future) }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
        let legacy = try ProfileFixtures.goldenJSON(replacing: #""schemaVersion": 1"#, with: #""schemaVersion": 0"#)
        #expect(
            ProfileFixtures.storeError { try temp.store.importProfile(from: legacy) }
                == .unsupportedSchemaVersion(found: 0, supported: 1))
        let badClick = try ProfileFixtures.goldenJSON(
            replacing: #"{ "type": "scrollStep", "deltaX": 0, "deltaY": 3 }"#,
            with: #"{ "type": "mouseClick", "button": "left", "clickCount": 9 }"#
        )
        #expect(
            ProfileFixtures.storeError { try temp.store.importProfile(from: badClick) }
                == .invalidValue(field: "layers.p1-s0.buttons.zoomIn.action.clickCount", value: "9", expected: "1...3"))
        let missing = temp.directory.appendingPathComponent("missing.json")
        let error = ProfileFixtures.storeError { try temp.store.importProfile(contentsOf: missing) }
        guard case .fileSystem(operation: "read", path: missing.path, reason: _) = error else {
            Issue.record("Expected fileSystem read error, got \(String(describing: error))")
            return
        }
        #expect(try temp.store.loadProfiles().profiles.isEmpty)
    }
}

@Suite("ProfileStore: schema migration hook")
struct ProfileSchemaMigrationTests {
    /// A hypothetical v0 format that called the profile name `title`.
    static let v0ToV1 = ProfileSchemaMigration(sourceVersion: 0) { data in
        struct NotAnObject: Error {}
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw NotAnObject() }
        object["name"] = object.removeValue(forKey: "title")
        object["schemaVersion"] = 1
        return try JSONSerialization.data(withJSONObject: object)
    }

    static func legacyProfileData() throws -> Data {
        try ProfileFixtures.goldenJSON(
            replacing: #""schemaVersion": 1,"#, with: #""schemaVersion": 0,"#
        )
        .replacingTitle()
    }

    @Test func noMigrationsByDefault() throws {
        #expect(ProfileSchemaMigrator().migrations.isEmpty)
        let current = Data(ProfileFixtures.goldenProfileJSON.utf8)
        #expect(try ProfileSchemaMigrator().migrateToCurrent(current) == current)
        #expect(try ProfileSchemaMigrator.schemaVersion(of: current) == 1)
    }

    @Test func registeredMigrationUpgradesLegacyFiles() throws {
        let temp = try TemporaryStore(migrator: ProfileSchemaMigrator(migrations: [Self.v0ToV1]))
        let legacy = try Self.legacyProfileData()
        try FileManager.default.createDirectory(at: temp.store.profilesDirectory, withIntermediateDirectories: true)
        try legacy.write(to: temp.store.profileURL(for: ProfileFixtures.goldenProfileID))
        #expect(try temp.store.loadProfile(id: ProfileFixtures.goldenProfileID) == ProfileFixtures.goldenProfile)

        // Without the migration, the same file is rejected.
        let plain = ProfileStore(rootDirectory: temp.directory)
        #expect(
            ProfileFixtures.storeError { _ = try plain.loadProfile(id: ProfileFixtures.goldenProfileID) }
                == .unsupportedSchemaVersion(found: 0, supported: 1))

        // Saving writes the current schema version.
        try temp.store.saveProfile(try temp.store.loadProfile(id: ProfileFixtures.goldenProfileID))
        #expect(try plain.loadProfile(id: ProfileFixtures.goldenProfileID) == ProfileFixtures.goldenProfile)
    }

    @Test func importRunsMigrations() throws {
        let temp = try TemporaryStore(migrator: ProfileSchemaMigrator(migrations: [Self.v0ToV1]))
        let imported = try temp.store.importProfile(from: Self.legacyProfileData())
        #expect(imported == ProfileFixtures.goldenProfile)
    }

    @Test func futureVersionsAreRejectedEvenWithMigrations() throws {
        let migrator = ProfileSchemaMigrator(migrations: [Self.v0ToV1])
        let future = Data(#"{"schemaVersion": 2}"#.utf8)
        #expect(
            ProfileFixtures.storeError { _ = try migrator.migrateToCurrent(future) }
                == .unsupportedSchemaVersion(found: 2, supported: 1))
        let negative = Data(#"{"schemaVersion": -1}"#.utf8)
        #expect(
            ProfileFixtures.storeError { _ = try migrator.migrateToCurrent(negative) }
                == .unsupportedSchemaVersion(found: -1, supported: 1))
    }

    @Test func migrationMustAdvanceExactlyOneVersion() throws {
        let broken = ProfileSchemaMigration(sourceVersion: 0) { data in data }
        let error = ProfileFixtures.storeError {
            _ = try ProfileSchemaMigrator(migrations: [broken]).migrateToCurrent(Data(#"{"schemaVersion": 0}"#.utf8))
        }
        #expect(error == .malformedJSON("Migration from schemaVersion 0 produced schemaVersion 0."))
    }

    @Test func throwingMigrationIsReported() throws {
        struct Boom: Error {}
        let failing = ProfileSchemaMigration(sourceVersion: 0) { _ in throw Boom() }
        let error = ProfileFixtures.storeError {
            _ = try ProfileSchemaMigrator(migrations: [failing]).migrateToCurrent(Data(#"{"schemaVersion": 0}"#.utf8))
        }
        guard case let .malformedJSON(reason) = error else {
            Issue.record("Expected malformedJSON, got \(String(describing: error))")
            return
        }
        #expect(reason.hasPrefix("Migration from schemaVersion 0 failed"))
    }

    @Test func missingSchemaVersionIsMalformed() {
        #expect(
            ProfileFixtures.storeError {
                _ = try ProfileSchemaMigrator().migrateToCurrent(Data(#"{"name": "x"}"#.utf8))
            }
                == .malformedJSON(#"Missing key "schemaVersion" at (root)."#))
    }
}

extension Data {
    /// Renames the golden profile's `name` key to the legacy `title` key.
    fileprivate func replacingTitle() throws -> Data {
        let json = try #require(String(bytes: self, encoding: .utf8))
        return Data(json.replacingOccurrences(of: #""name": "#, with: #""title": "#).utf8)
    }
}
