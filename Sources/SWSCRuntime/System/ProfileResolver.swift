// Pure profile selection: which profile is active for the frontmost app and the user's manual pin.
// No AppKit, no IOKit: the runtime passes plain values in, so every rule is tested offline.

import Foundation
import SWSCKit

/// Why `ProfileResolver` selected a profile, so the runtime and the UI can show it.
public enum ProfileResolutionReason: Hashable, Sendable {
    /// The user pinned this profile (Menu Bar lock), so automatic switching is off.
    case manualPin
    /// OpenSWSC itself is frontmost and `AppSettings.ignoreSelfAppForAutoSwitch` is on, so the
    /// previous profile stays active.
    case preservedForSelfApp
    /// The profile lists the frontmost app in `associatedBundleIDs` (normalized bundle ID).
    case appMatch(bundleID: String)
    /// `AppSettings.defaultProfileID`.
    case defaultProfile
    /// No pin, app match, or valid default: the first profile in collection order.
    case firstProfile
    /// The collection has no profiles.
    case noProfiles
}

/// The result of one resolution.
public struct ProfileResolution: Equatable, Sendable {
    /// The active profile, or `nil` only when the collection is empty.
    public var profile: Profile?
    public var reason: ProfileResolutionReason

    public init(profile: Profile?, reason: ProfileResolutionReason) {
        self.profile = profile
        self.reason = reason
    }

    /// The active profile's ID.
    public var profileID: UUID? { profile?.id }
}

/// Selects the active profile deterministically.
///
/// Precedence (`docs/architecture.md` Section 3):
/// 1. Manual pin (`manualProfileID`), if that profile still exists.
/// 2. Self-app preservation: OpenSWSC is frontmost, `ignoreSelfAppForAutoSwitch` is on, and the
///    previous profile still exists, so opening the configuration window keeps the target app's profile.
/// 3. The first profile (collection order) whose `associatedBundleIDs` contains the frontmost app.
/// 4. `AppSettings.defaultProfileID`, if that profile exists.
/// 5. The first profile, or `nil` for an empty collection.
///
/// Bundle IDs are compared trimmed and case-insensitively on both sides.
public struct ProfileResolver: Equatable, Sendable {
    /// The bundle identifier of `OpenSWSC.app` (`Packaging/OpenSWSC/Info.plist`).
    public static let openSWSCBundleIdentifier = "io.github.txhiago.open-swsc"

    /// The app's own bundle ID, normalized; `nil` turns self-app preservation off.
    public let selfBundleID: String?

    /// - Parameter selfBundleID: OpenSWSC's own bundle ID. Defaults to
    ///   `defaultSelfBundleIdentifier()`: the running app's ID, else `openSWSCBundleIdentifier`.
    public init(selfBundleID: String? = ProfileResolver.defaultSelfBundleIdentifier()) {
        self.selfBundleID = Self.normalizedBundleID(selfBundleID)
    }

    /// `Bundle.main`'s identifier when the process runs from an `.app` bundle; otherwise (the CLI,
    /// `swift test`) the shipped `openSWSCBundleIdentifier`.
    public static func defaultSelfBundleIdentifier(
        mainBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        mainBundleURL: URL = Bundle.main.bundleURL
    ) -> String {
        if mainBundleURL.pathExtension.lowercased() == "app",
            let identifier = normalizedBundleID(mainBundleIdentifier)
        {
            return identifier
        }
        return openSWSCBundleIdentifier
    }

    /// `bundleID` trimmed and lowercased; `nil` when missing or blank.
    public static func normalizedBundleID(_ bundleID: String?) -> String? {
        guard let trimmed = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }

    /// Resolves the active profile.
    ///
    /// - Parameters:
    ///   - collection: All profiles (in their stored order) and the global settings.
    ///   - activeBundleID: The frontmost app's bundle ID, if known.
    ///   - manualProfileID: The profile pinned by the user, if any. A pin to a deleted profile is ignored.
    ///   - previousProfileID: The profile active before this resolution, kept while OpenSWSC is frontmost.
    public func resolve(
        collection: ProfileCollection,
        activeBundleID: String?,
        manualProfileID: UUID? = nil,
        previousProfileID: UUID? = nil
    ) -> ProfileResolution {
        guard let firstProfile = collection.profiles.first else {
            return ProfileResolution(profile: nil, reason: .noProfiles)
        }

        if let manualProfileID, let pinned = collection.profile(withID: manualProfileID) {
            return ProfileResolution(profile: pinned, reason: .manualPin)
        }

        let activeBundleID = Self.normalizedBundleID(activeBundleID)

        if collection.settings.ignoreSelfAppForAutoSwitch,
            let activeBundleID, activeBundleID == selfBundleID,
            let previousProfileID, let previous = collection.profile(withID: previousProfileID)
        {
            return ProfileResolution(profile: previous, reason: .preservedForSelfApp)
        }

        if let activeBundleID,
            let match = collection.profiles.first(where: { Self.profile($0, matches: activeBundleID) })
        {
            return ProfileResolution(profile: match, reason: .appMatch(bundleID: activeBundleID))
        }

        if let defaultProfile = collection.defaultProfile {
            return ProfileResolution(profile: defaultProfile, reason: .defaultProfile)
        }

        return ProfileResolution(profile: firstProfile, reason: .firstProfile)
    }

    /// Whether `profile` lists `normalizedBundleID`. Stored IDs are normalized on decode, but a profile
    /// edited in memory may not be, so both sides are normalized here.
    private static func profile(_ profile: Profile, matches normalizedBundleID: String) -> Bool {
        profile.associatedBundleIDs.contains { Self.normalizedBundleID($0) == normalizedBundleID }
    }
}
