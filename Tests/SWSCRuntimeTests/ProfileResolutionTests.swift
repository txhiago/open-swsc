// Stage 4.3 ProfileResolver: every precedence rule and edge case, offline.

import Foundation
import SWSCKit
import Testing

@testable import SWSCRuntime

private enum ResolutionFixtures {
    static let selfBundleID = "io.github.txhiago.open-swsc"

    static let games = Profile(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        name: "Games",
        associatedBundleIDs: ["com.example.Game", "com.example.shared"]
    )
    static let editor = Profile(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
        name: "Editor",
        associatedBundleIDs: ["com.example.editor", "com.example.shared"]
    )
    static let fallback = Profile(
        id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!,
        name: "Fallback"
    )
    static let deletedID = UUID(uuidString: "00000000-0000-4000-8000-0000000000FF")!

    static func collection(
        _ profiles: [Profile] = [games, editor, fallback],
        defaultProfileID: UUID? = fallback.id,
        ignoreSelfApp: Bool = true
    ) -> ProfileCollection {
        ProfileCollection(
            profiles: profiles,
            settings: AppSettings(defaultProfileID: defaultProfileID, ignoreSelfAppForAutoSwitch: ignoreSelfApp)
        )
    }

    static let resolver = ProfileResolver(selfBundleID: selfBundleID)
}

@Suite("ProfileResolver: precedence")
struct ProfileResolverPrecedenceTests {
    private typealias F = ResolutionFixtures

    @Test("A manual pin wins over an app match, the self app, and the default")
    func manualPin() {
        let collection = F.collection()
        let pinned = F.resolver.resolve(
            collection: collection, activeBundleID: "com.example.game", manualProfileID: F.editor.id
        )
        #expect(pinned == ProfileResolution(profile: F.editor, reason: .manualPin))
        #expect(pinned.profileID == F.editor.id)

        let pinnedInSelfApp = F.resolver.resolve(
            collection: collection, activeBundleID: F.selfBundleID,
            manualProfileID: F.fallback.id, previousProfileID: F.games.id
        )
        #expect(pinnedInSelfApp == ProfileResolution(profile: F.fallback, reason: .manualPin))
    }

    @Test("A pin to a deleted profile falls through to the next rule")
    func stalePin() {
        let resolution = F.resolver.resolve(
            collection: F.collection(), activeBundleID: "com.example.game", manualProfileID: F.deletedID
        )
        #expect(resolution == ProfileResolution(profile: F.games, reason: .appMatch(bundleID: "com.example.game")))
    }

    @Test(
        "Bundle IDs match trimmed and case-insensitively on both sides",
        arguments: ["com.example.game", "COM.EXAMPLE.GAME", "  com.Example.Game\n"])
    func caseInsensitiveMatch(_ activeBundleID: String) {
        let resolution = F.resolver.resolve(collection: F.collection(), activeBundleID: activeBundleID)
        #expect(resolution == ProfileResolution(profile: F.games, reason: .appMatch(bundleID: "com.example.game")))
    }

    @Test("Profiles edited in memory with unnormalized bundle IDs still match")
    func unnormalizedStoredBundleIDs() {
        var editor = F.editor
        editor.associatedBundleIDs = ["  Com.Example.EDITOR "]
        let resolution = F.resolver.resolve(
            collection: F.collection([F.games, editor]), activeBundleID: "com.example.editor")
        #expect(resolution == ProfileResolution(profile: editor, reason: .appMatch(bundleID: "com.example.editor")))
    }

    @Test("Several profiles listing one bundle ID: the first in collection order wins")
    func tieBreaksByCollectionOrder() {
        let forward = F.resolver.resolve(
            collection: F.collection([F.games, F.editor]), activeBundleID: "com.example.shared")
        #expect(forward.profile == F.games)
        let reversed = F.resolver.resolve(
            collection: F.collection([F.editor, F.games]), activeBundleID: "com.example.shared")
        #expect(reversed.profile == F.editor)
        #expect(reversed.reason == .appMatch(bundleID: "com.example.shared"))
    }

    @Test(
        "An unmatched, missing, or blank bundle ID falls back to the default profile",
        arguments: ["com.example.unknown", nil, "", "   "] as [String?])
    func defaultProfile(_ activeBundleID: String?) {
        let resolution = F.resolver.resolve(collection: F.collection(), activeBundleID: activeBundleID)
        #expect(resolution == ProfileResolution(profile: F.fallback, reason: .defaultProfile))
    }

    @Test(
        "Without a default, or with a default pointing to a deleted profile, the first profile wins",
        arguments: [nil, ResolutionFixtures.deletedID] as [UUID?])
    func firstProfile(_ defaultProfileID: UUID?) {
        let collection = F.collection([F.editor, F.games], defaultProfileID: defaultProfileID)
        let resolution = F.resolver.resolve(collection: collection, activeBundleID: "com.example.unknown")
        #expect(resolution == ProfileResolution(profile: F.editor, reason: .firstProfile))
    }

    @Test("An empty collection resolves to no profile, even with a pin, previous profile, or default")
    func emptyCollection() {
        let collection = F.collection([], defaultProfileID: F.fallback.id)
        let resolution = F.resolver.resolve(
            collection: collection, activeBundleID: F.selfBundleID,
            manualProfileID: F.games.id, previousProfileID: F.editor.id
        )
        #expect(resolution == ProfileResolution(profile: nil, reason: .noProfiles))
        #expect(resolution.profileID == nil)
    }
}

@Suite("ProfileResolver: OpenSWSC in front")
struct ProfileResolverSelfAppTests {
    private typealias F = ResolutionFixtures

    @Test(
        "ignoreSelfAppForAutoSwitch keeps the previous profile while OpenSWSC is frontmost",
        arguments: ["io.github.txhiago.open-swsc", " IO.GitHub.TXhiago.Open-SWSC "])
    func preservesPreviousProfile(_ activeBundleID: String) {
        let resolution = F.resolver.resolve(
            collection: F.collection(), activeBundleID: activeBundleID, previousProfileID: F.editor.id
        )
        #expect(resolution == ProfileResolution(profile: F.editor, reason: .preservedForSelfApp))
    }

    @Test("Self-app preservation beats a profile that lists OpenSWSC itself")
    func preservationBeatsSelfAppMatch() {
        let selfMapped = Profile(name: "Self", associatedBundleIDs: [F.selfBundleID])
        let collection = F.collection([selfMapped, F.games])
        let preserved = F.resolver.resolve(
            collection: collection, activeBundleID: F.selfBundleID, previousProfileID: F.games.id)
        #expect(preserved == ProfileResolution(profile: F.games, reason: .preservedForSelfApp))
        let off = F.resolver.resolve(
            collection: F.collection([selfMapped, F.games], ignoreSelfApp: false),
            activeBundleID: F.selfBundleID, previousProfileID: F.games.id
        )
        #expect(off == ProfileResolution(profile: selfMapped, reason: .appMatch(bundleID: F.selfBundleID)))
    }

    @Test("With ignoreSelfAppForAutoSwitch off, OpenSWSC is treated like any other app")
    func disabled() {
        let resolution = F.resolver.resolve(
            collection: F.collection(ignoreSelfApp: false), activeBundleID: F.selfBundleID,
            previousProfileID: F.editor.id
        )
        #expect(resolution == ProfileResolution(profile: F.fallback, reason: .defaultProfile))
    }

    @Test("A deleted or missing previous profile falls through to the default")
    func noPreviousProfile() {
        for previous in [nil, F.deletedID] as [UUID?] {
            let resolution = F.resolver.resolve(
                collection: F.collection(), activeBundleID: F.selfBundleID, previousProfileID: previous
            )
            #expect(resolution == ProfileResolution(profile: F.fallback, reason: .defaultProfile))
        }
    }

    @Test("Other apps ignore previousProfileID")
    func otherAppsIgnorePrevious() {
        let matched = F.resolver.resolve(
            collection: F.collection(), activeBundleID: "com.example.game", previousProfileID: F.editor.id
        )
        #expect(matched.profile == F.games)
        let unmatched = F.resolver.resolve(
            collection: F.collection(), activeBundleID: "com.example.unknown", previousProfileID: F.editor.id
        )
        #expect(unmatched == ProfileResolution(profile: F.fallback, reason: .defaultProfile))
    }

    @Test("A resolver without a self bundle ID never preserves")
    func noSelfBundleID() {
        let resolver = ProfileResolver(selfBundleID: "  ")
        #expect(resolver.selfBundleID == nil)
        let resolution = resolver.resolve(
            collection: F.collection(), activeBundleID: F.selfBundleID, previousProfileID: F.editor.id
        )
        #expect(resolution.reason == .defaultProfile)
    }

    @Test("The default self bundle ID is the app's own ID inside an .app, else the shipped OpenSWSC ID")
    func defaultSelfBundleID() {
        #expect(ProfileResolver.openSWSCBundleIdentifier == F.selfBundleID)
        let app = URL(fileURLWithPath: "/Applications/OpenSWSC.app")
        let tool = URL(fileURLWithPath: "/usr/local/bin")
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(
                mainBundleIdentifier: "Dev.Example.OpenSWSC", mainBundleURL: app)
                == "dev.example.openswsc")
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(mainBundleIdentifier: nil, mainBundleURL: app) == F.selfBundleID
        )
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(mainBundleIdentifier: "com.apple.xctest", mainBundleURL: tool)
                == F.selfBundleID)
        #expect(ProfileResolver(selfBundleID: " IO.github.txhiago.OPEN-swsc ").selfBundleID == F.selfBundleID)
    }
}
