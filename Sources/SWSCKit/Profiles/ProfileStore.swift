// Atomic JSON persistence for profiles and settings.
// Source of truth: `docs/profile-schema.md` (Section 1).

import Foundation

/// Upgrades raw JSON from one schema version to the next.
public struct ProfileSchemaMigration: Sendable {
    /// The version this migration reads; it must produce JSON with `schemaVersion == sourceVersion + 1`.
    public let sourceVersion: Int
    public let migrate: @Sendable (Data) throws -> Data

    public init(sourceVersion: Int, migrate: @escaping @Sendable (Data) throws -> Data) {
        self.sourceVersion = sourceVersion
        self.migrate = migrate
    }
}

/// Runs registered migrations so older JSON files reach `ProfileSchema.currentVersion` before decoding.
///
/// Schema v1 ships with no migrations, so any version other than `1` is rejected with
/// `ProfileStoreError.unsupportedSchemaVersion`. Future schema versions register a
/// `ProfileSchemaMigration` per step (`n -> n + 1`).
public struct ProfileSchemaMigrator: Sendable {
    public let migrations: [Int: ProfileSchemaMigration]

    public init(migrations: [ProfileSchemaMigration] = []) {
        var table: [Int: ProfileSchemaMigration] = [:]
        for migration in migrations {
            table[migration.sourceVersion] = migration
        }
        self.migrations = table
    }

    /// Returns `data` upgraded to `ProfileSchema.currentVersion`.
    public func migrateToCurrent(_ data: Data) throws(ProfileStoreError) -> Data {
        var data = data
        var version = try Self.schemaVersion(of: data)
        while version != ProfileSchema.currentVersion {
            guard version < ProfileSchema.currentVersion, let migration = migrations[version] else {
                throw .unsupportedSchemaVersion(found: version, supported: ProfileSchema.currentVersion)
            }
            do {
                data = try migration.migrate(data)
            } catch let error as ProfileStoreError {
                throw error
            } catch {
                throw .malformedJSON("Migration from schemaVersion \(version) failed: \(error)")
            }
            let migratedVersion = try Self.schemaVersion(of: data)
            guard migratedVersion == version + 1 else {
                throw .malformedJSON(
                    "Migration from schemaVersion \(version) produced schemaVersion \(migratedVersion)."
                )
            }
            version = migratedVersion
        }
        return data
    }

    /// Reads only the top-level `schemaVersion` of a JSON object.
    public static func schemaVersion(of data: Data) throws(ProfileStoreError) -> Int {
        struct Probe: Decodable {
            let schemaVersion: Int
        }
        do {
            return try JSONDecoder().decode(Probe.self, from: data).schemaVersion
        } catch {
            throw .malformedJSON(ProfileJSON.describe(error))
        }
    }
}

/// JSON encoding and decoding shared by `ProfileStore` and import/export.
public enum ProfileJSON {
    /// Pretty-printed UTF-8 JSON with sorted keys (stable, diffable output).
    public static func encode<T: Encodable>(_ value: T) throws(ProfileStoreError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            var data = try encoder.encode(value)
            data.append(0x0A)
            return data
        } catch {
            throw .malformedJSON(describe(error))
        }
    }

    /// Decodes a validated `Profile`, running `migrator` first.
    public static func decodeProfile(
        from data: Data,
        migrator: ProfileSchemaMigrator = ProfileSchemaMigrator()
    ) throws(ProfileStoreError) -> Profile {
        try decode(Profile.self, from: migrator.migrateToCurrent(data))
    }

    /// Decodes validated `AppSettings`, running `migrator` first.
    public static func decodeSettings(
        from data: Data,
        migrator: ProfileSchemaMigrator = ProfileSchemaMigrator()
    ) throws(ProfileStoreError) -> AppSettings {
        try decode(AppSettings.self, from: migrator.migrateToCurrent(data))
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws(ProfileStoreError) -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as ProfileStoreError {
            throw error
        } catch {
            throw .malformedJSON(describe(error))
        }
    }

    static func describe(_ error: any Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return String(describing: error)
        }
        func path(_ context: DecodingError.Context) -> String {
            let text = ValidationPath(context.codingPath).description
            return text.isEmpty ? "(root)" : text
        }
        switch decodingError {
        case let .keyNotFound(key, context):
            return "Missing key \"\(key.stringValue)\" at \(path(context))."
        case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
            return "\(context.debugDescription) (at \(path(context)))"
        @unknown default:
            return String(describing: decodingError)
        }
    }
}

/// What `ProfileStore.importProfile` does when the imported ID already exists.
public enum ProfileImportConflictPolicy: Sendable {
    /// Keep the existing profile and store the import under a fresh UUID (default).
    case assignNewID
    /// Overwrite the existing profile with the import.
    case replaceExisting
}

/// A profile file that could not be loaded.
public struct ProfileLoadFailure: Equatable, Sendable {
    public let fileURL: URL
    public let error: ProfileStoreError
}

/// The result of loading the whole store.
public struct ProfileStoreSnapshot: Equatable, Sendable {
    public var collection: ProfileCollection
    /// Profile files skipped because they are invalid; valid profiles still load.
    public var failures: [ProfileLoadFailure]
}

/// Atomic JSON persistence of `AppSettings` and `Profile`s.
///
/// Layout (`docs/profile-schema.md` Section 1):
/// ```text
/// <rootDirectory>/
/// ├── settings.json
/// └── profiles/<profile-uuid>.json
/// ```
/// Every write goes to a hidden temporary sibling file that is flushed and then atomically
/// renamed over the destination, so a crash never leaves a half-written file. Every value is
/// normalized and validated before it is written.
public struct ProfileStore: Sendable {
    public static let settingsFileName = "settings.json"
    public static let profilesDirectoryName = "profiles"
    public static let profileFileExtension = "json"

    public let rootDirectory: URL
    public let migrator: ProfileSchemaMigrator

    /// - Parameter rootDirectory: Storage root; defaults to `~/Library/Application Support/open-swsc/`.
    public init(
        rootDirectory: URL = ProfileStore.defaultRootDirectory,
        migrator: ProfileSchemaMigrator = ProfileSchemaMigrator()
    ) {
        self.rootDirectory = rootDirectory
        self.migrator = migrator
    }

    /// `~/Library/Application Support/open-swsc/`.
    public static var defaultRootDirectory: URL {
        let applicationSupport =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return applicationSupport.appendingPathComponent("open-swsc", isDirectory: true)
    }

    public var settingsURL: URL {
        rootDirectory.appendingPathComponent(Self.settingsFileName)
    }

    public var profilesDirectory: URL {
        rootDirectory.appendingPathComponent(Self.profilesDirectoryName, isDirectory: true)
    }

    public func profileURL(for id: UUID) -> URL {
        profilesDirectory.appendingPathComponent(id.uuidString).appendingPathExtension(Self.profileFileExtension)
    }

    // MARK: Settings

    /// Loads `settings.json`, or returns `AppSettings.default` when the file does not exist yet.
    public func loadSettings() throws(ProfileStoreError) -> AppSettings {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else {
            return .default
        }
        return try ProfileJSON.decodeSettings(from: read(settingsURL), migrator: migrator)
    }

    /// Validates and atomically writes `settings.json`.
    public func saveSettings(_ settings: AppSettings) throws(ProfileStoreError) {
        try settings.validate()
        try writeAtomically(ProfileJSON.encode(settings), to: settingsURL)
    }

    // MARK: Profiles

    /// Loads one profile by ID.
    public func loadProfile(id: UUID) throws(ProfileStoreError) -> Profile {
        let url = profileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw .profileNotFound(id)
        }
        return try loadProfile(at: url)
    }

    /// Loads every `profiles/*.json` file (hidden and temporary files are ignored).
    /// Invalid files are reported in `failures` instead of failing the whole load.
    public func loadProfiles() throws(ProfileStoreError) -> (profiles: [Profile], failures: [ProfileLoadFailure]) {
        var profiles: [Profile] = []
        var failures: [ProfileLoadFailure] = []
        for url in try profileFileURLs() {
            do {
                profiles.append(try loadProfile(at: url))
            } catch {
                failures.append(ProfileLoadFailure(fileURL: url, error: error))
            }
        }
        profiles.sort { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        return (profiles, failures)
    }

    /// Loads settings and every profile.
    public func load() throws(ProfileStoreError) -> ProfileStoreSnapshot {
        let settings = try loadSettings()
        let (profiles, failures) = try loadProfiles()
        return ProfileStoreSnapshot(
            collection: ProfileCollection(profiles: profiles, settings: settings), failures: failures)
    }

    /// Normalizes, validates, and atomically writes `profiles/<id>.json`.
    /// - Returns: The normalized profile that was written.
    @discardableResult
    public func saveProfile(_ profile: Profile) throws(ProfileStoreError) -> Profile {
        let normalized = profile.normalized()
        try normalized.validate()
        try writeAtomically(ProfileJSON.encode(normalized), to: profileURL(for: normalized.id))
        return normalized
    }

    /// Deletes `profiles/<id>.json`.
    public func deleteProfile(id: UUID) throws(ProfileStoreError) {
        let url = profileURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw .profileNotFound(id)
        }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .fileSystem(operation: "delete", path: url.path, reason: error.localizedDescription)
        }
    }

    /// `true` when `profiles/<id>.json` exists.
    public func containsProfile(id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: profileURL(for: id).path)
    }

    // MARK: Import / export

    /// The portable JSON of a normalized, validated profile (identical to its stored file).
    public func exportData(for profile: Profile) throws(ProfileStoreError) -> Data {
        let normalized = profile.normalized()
        try normalized.validate()
        return try ProfileJSON.encode(normalized)
    }

    /// Exports the stored profile `id` to `destination` atomically.
    public func exportProfile(id: UUID, to destination: URL) throws(ProfileStoreError) {
        try writeAtomically(exportData(for: loadProfile(id: id)), to: destination)
    }

    /// Validates and stores an exported profile.
    ///
    /// If a profile with the same ID already exists, `.assignNewID` stores the import under a
    /// fresh UUID and keeps the existing profile; `.replaceExisting` overwrites it.
    /// - Returns: The profile as stored.
    @discardableResult
    public func importProfile(
        from data: Data,
        conflictPolicy: ProfileImportConflictPolicy = .assignNewID
    ) throws(ProfileStoreError) -> Profile {
        var profile = try ProfileJSON.decodeProfile(from: data, migrator: migrator)
        if conflictPolicy == .assignNewID {
            while containsProfile(id: profile.id) {
                profile.id = UUID()
            }
        }
        return try saveProfile(profile)
    }

    /// Reads `source` and imports it (see `importProfile(from:conflictPolicy:)`).
    @discardableResult
    public func importProfile(
        contentsOf source: URL,
        conflictPolicy: ProfileImportConflictPolicy = .assignNewID
    ) throws(ProfileStoreError) -> Profile {
        try importProfile(from: read(source), conflictPolicy: conflictPolicy)
    }

    // MARK: File helpers

    private func loadProfile(at url: URL) throws(ProfileStoreError) -> Profile {
        let profile = try ProfileJSON.decodeProfile(from: read(url), migrator: migrator)
        let fileStem = url.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: fileStem) == profile.id else {
            throw .profileIDMismatch(fileName: url.lastPathComponent, profileID: profile.id)
        }
        return profile
    }

    private func profileFileURLs() throws(ProfileStoreError) -> [URL] {
        guard FileManager.default.fileExists(atPath: profilesDirectory.path) else {
            return []
        }
        do {
            return try FileManager.default
                .contentsOfDirectory(
                    at: profilesDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                )
                .filter { $0.pathExtension == Self.profileFileExtension }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            throw .fileSystem(operation: "list", path: profilesDirectory.path, reason: error.localizedDescription)
        }
    }

    private func read(_ url: URL) throws(ProfileStoreError) -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            throw .fileSystem(operation: "read", path: url.path, reason: error.localizedDescription)
        }
    }

    /// Writes `data` to a hidden temporary sibling of `destination`, flushes it to disk, and
    /// atomically renames it over `destination` (`rename(2)`). The temporary file is removed on failure.
    func writeAtomically(_ data: Data, to destination: URL) throws(ProfileStoreError) {
        let directory = destination.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent(
            ".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .fileSystem(operation: "create directory", path: directory.path, reason: error.localizedDescription)
        }
        do {
            try data.write(to: temporaryURL, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: temporaryURL)
            defer { try? handle.close() }
            try handle.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw .fileSystem(operation: "write", path: temporaryURL.path, reason: error.localizedDescription)
        }
        guard rename(temporaryURL.path, destination.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporaryURL)
            throw .fileSystem(operation: "replace", path: destination.path, reason: reason)
        }
    }
}
