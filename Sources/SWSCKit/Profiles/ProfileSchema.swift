// Schema version, validation limits, and errors for profile & settings JSON (schema v1).
// Source of truth: `docs/profile-schema.md` (Sections 3 and 4).

import Foundation

/// Schema version and validation limits of the profile & settings JSON format.
public enum ProfileSchema {
    /// The only schema version this build reads and writes.
    public static let currentVersion = 1

    /// Valid discrete engage thresholds for `X`/`Y` and `Rz`.
    public static let discreteEngageRange: ClosedRange<Int> = 20...500
    /// Smallest valid discrete release threshold. The upper bound is `engage - 1`.
    public static let minimumDiscreteRelease = 10
    /// Valid continuous-mode deadzones for `X`/`Y` and `Rz`.
    public static let continuousDeadzoneRange: ClosedRange<Int> = 10...450
    /// Valid `DebounceConfig.pressMs` / `releaseMs` values.
    public static let debounceMillisecondsRange: ClosedRange<Int> = 0...150
    /// Valid `HardwareTuning.shiftTransitionPuckSuppressionMs` values.
    public static let shiftTransitionSuppressionRange: ClosedRange<Int> = 0...300
    /// Valid blink On/Off phase durations (quantized to `HardwareConstants.blinkTimingRange`).
    public static let blinkMillisecondsRange: ClosedRange<Int> = 14...3468
    /// Valid `MacroStep.delay` durations.
    public static let macroDelayMillisecondsRange: ClosedRange<Int> = 0...60_000
    /// Valid `MacroRecordingSettings.fixedDelayMilliseconds` values.
    public static let macroRecordingFixedDelayRange: ClosedRange<Int> = 0...5_000
    /// Valid `MacroRecordingSettings.timeoutSeconds` values.
    public static let macroRecordingTimeoutSecondsRange: ClosedRange<Int> = 5...300
    /// Valid `mouseClick` click counts (single, double, triple).
    public static let clickCountRange: ClosedRange<Int> = 1...3

    /// Valid discrete release thresholds for a given engage threshold.
    public static func discreteReleaseRange(engage: Int) -> ClosedRange<Int> {
        minimumDiscreteRelease...max(minimumDiscreteRelease, engage - 1)
    }
}

/// Errors raised while decoding, validating, migrating, or persisting profiles and settings.
public enum ProfileStoreError: Error, Equatable, Sendable {
    /// The file's `schemaVersion` is not supported (`0`, or newer than `supported`, or no migration exists).
    case unsupportedSchemaVersion(found: Int, supported: Int)
    /// A field violates a Section 4 invariant. `field` is a dotted path such as
    /// `"tuningOverride.xyDiscreteEngage"` or `"layers.p1-s0.buttons.button1.action.clickCount"`.
    case invalidValue(field: String, value: String, expected: String)
    /// A layer key is not of the form `"p<1..3>-s<0..7>"`.
    case invalidLayerKey(String)
    /// A JSON object key is not a known button name.
    case unknownButton(String)
    /// `Profile.name` is empty after trimming whitespace.
    case emptyProfileName
    /// The data is not valid JSON or does not match the schema shape.
    case malformedJSON(String)
    /// No stored profile has this ID.
    case profileNotFound(UUID)
    /// A profile file's name (`<uuid>.json`) does not match the `id` stored inside it.
    case profileIDMismatch(fileName: String, profileID: UUID)
    /// A file system operation failed.
    case fileSystem(operation: String, path: String, reason: String)
}

extension ProfileStoreError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .unsupportedSchemaVersion(found, supported):
            return "Unsupported schemaVersion \(found) (this build supports \(supported))."
        case let .invalidValue(field, value, expected):
            return "Invalid value \(value) for \(field): expected \(expected)."
        case let .invalidLayerKey(key):
            return "Invalid layer key \"\(key)\": expected \"p<1..3>-s<0..7>\"."
        case let .unknownButton(name):
            return "Unknown button \"\(name)\"."
        case .emptyProfileName:
            return "Profile name must not be empty."
        case let .malformedJSON(reason):
            return "Malformed profile JSON: \(reason)"
        case let .profileNotFound(id):
            return "No profile with ID \(id.uuidString)."
        case let .profileIDMismatch(fileName, profileID):
            return "Profile file \(fileName) contains a different ID (\(profileID.uuidString))."
        case let .fileSystem(operation, path, reason):
            return "Could not \(operation) \(path): \(reason)"
        }
    }
}

/// A dotted field path used in validation errors (e.g. `"layers.p1-s0.buttons.button1.action"`).
public struct ValidationPath: Hashable, Sendable, CustomStringConvertible {
    public private(set) var components: [String]

    public init(_ components: [String] = []) {
        self.components = components
    }

    init(_ codingPath: [any CodingKey]) {
        components = codingPath.map { key in
            if let index = key.intValue { return "[\(index)]" }
            return key.stringValue
        }
    }

    /// A copy with `component` appended.
    public func appending(_ component: String) -> ValidationPath {
        ValidationPath(components + [component])
    }

    /// A copy with an array index appended (rendered as `[index]`).
    public func appending(index: Int) -> ValidationPath {
        appending("[\(index)]")
    }

    public var description: String {
        var text = ""
        for component in components {
            if component.hasPrefix("[") || text.isEmpty {
                text += component
            } else {
                text += "." + component
            }
        }
        return text
    }
}

// MARK: - Validation helpers

enum Validate {
    static func range(
        _ value: Int,
        _ range: ClosedRange<Int>,
        _ path: ValidationPath
    ) throws(ProfileStoreError) {
        guard range.contains(value) else {
            throw .invalidValue(
                field: path.description,
                value: String(value),
                expected: "\(range.lowerBound)...\(range.upperBound)"
            )
        }
    }

    static func positiveFinite(_ value: Double, _ path: ValidationPath) throws(ProfileStoreError) {
        guard value.isFinite, value > 0 else {
            throw .invalidValue(field: path.description, value: String(value), expected: "a finite value > 0")
        }
    }
}

extension Decoder {
    /// The current coding path as a validation path.
    var validationPath: ValidationPath { ValidationPath(codingPath) }
}
