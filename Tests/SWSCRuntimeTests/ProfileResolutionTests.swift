// Stage 4.3 ProfileResolver: every precedence rule and edge case, offline.

import Foundation
import SWSCKit
import Testing

@testable import SWSCRuntime

private enum ResolutionFixtures {
    static let selfBundleID = "io.github.txhiago.open-swsc"

    static let games = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-000000000001"),
        name: "Games",
        associatedBundleIDs: ["com.example.Game", "com.example.shared"]
    )
    static let editor = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-000000000002"),
        name: "Editor",
        associatedBundleIDs: ["com.example.editor", "com.example.shared"]
    )
    static let fallback = Profile(
        id: UUID.fixture("00000000-0000-4000-8000-000000000003"),
        name: "Fallback"
    )
    static let deletedID = UUID.fixture("00000000-0000-4000-8000-0000000000FF")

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
    private typealias Fixtures = ResolutionFixtures

    @Test("A manual pin wins over an app match, the self app, and the default")
    func manualPin() {
        let collection = Fixtures.collection()
        let pinned = Fixtures.resolver.resolve(
            collection: collection, activeBundleID: "com.example.game", manualProfileID: Fixtures.editor.id
        )
        #expect(pinned == ProfileResolution(profile: Fixtures.editor, reason: .manualPin))
        #expect(pinned.profileID == Fixtures.editor.id)

        let pinnedInSelfApp = Fixtures.resolver.resolve(
            collection: collection, activeBundleID: Fixtures.selfBundleID,
            manualProfileID: Fixtures.fallback.id, previousProfileID: Fixtures.games.id
        )
        #expect(pinnedInSelfApp == ProfileResolution(profile: Fixtures.fallback, reason: .manualPin))
    }

    @Test("A pin to a deleted profile falls through to the next rule")
    func stalePin() {
        let resolution = Fixtures.resolver.resolve(
            collection: Fixtures.collection(), activeBundleID: "com.example.game", manualProfileID: Fixtures.deletedID
        )
        #expect(
            resolution == ProfileResolution(profile: Fixtures.games, reason: .appMatch(bundleID: "com.example.game")))
    }

    @Test(
        "Bundle IDs match trimmed and case-insensitively on both sides",
        arguments: ["com.example.game", "COM.EXAMPLE.GAME", "  com.Example.Game\n"])
    func caseInsensitiveMatch(_ activeBundleID: String) {
        let resolution = Fixtures.resolver.resolve(collection: Fixtures.collection(), activeBundleID: activeBundleID)
        #expect(
            resolution == ProfileResolution(profile: Fixtures.games, reason: .appMatch(bundleID: "com.example.game")))
    }

    @Test("Profiles edited in memory with unnormalized bundle IDs still match")
    func unnormalizedStoredBundleIDs() {
        var editor = Fixtures.editor
        editor.associatedBundleIDs = ["  Com.Example.EDITOR "]
        let resolution = Fixtures.resolver.resolve(
            collection: Fixtures.collection([Fixtures.games, editor]), activeBundleID: "com.example.editor")
        #expect(resolution == ProfileResolution(profile: editor, reason: .appMatch(bundleID: "com.example.editor")))
    }

    @Test("Several profiles listing one bundle ID: the first in collection order wins")
    func tieBreaksByCollectionOrder() {
        let forward = Fixtures.resolver.resolve(
            collection: Fixtures.collection([Fixtures.games, Fixtures.editor]), activeBundleID: "com.example.shared")
        #expect(forward.profile == Fixtures.games)
        let reversed = Fixtures.resolver.resolve(
            collection: Fixtures.collection([Fixtures.editor, Fixtures.games]), activeBundleID: "com.example.shared")
        #expect(reversed.profile == Fixtures.editor)
        #expect(reversed.reason == .appMatch(bundleID: "com.example.shared"))
    }

    @Test(
        "An unmatched, missing, or blank bundle ID falls back to the default profile",
        arguments: ["com.example.unknown", nil, "", "   "] as [String?])
    func defaultProfile(_ activeBundleID: String?) {
        let resolution = Fixtures.resolver.resolve(collection: Fixtures.collection(), activeBundleID: activeBundleID)
        #expect(resolution == ProfileResolution(profile: Fixtures.fallback, reason: .defaultProfile))
    }

    @Test(
        "Without a default, or with a default pointing to a deleted profile, the first profile wins",
        arguments: [nil, ResolutionFixtures.deletedID] as [UUID?])
    func firstProfile(_ defaultProfileID: UUID?) {
        let collection = Fixtures.collection([Fixtures.editor, Fixtures.games], defaultProfileID: defaultProfileID)
        let resolution = Fixtures.resolver.resolve(collection: collection, activeBundleID: "com.example.unknown")
        #expect(resolution == ProfileResolution(profile: Fixtures.editor, reason: .firstProfile))
    }

    @Test("An empty collection resolves to no profile, even with a pin, previous profile, or default")
    func emptyCollection() {
        let collection = Fixtures.collection([], defaultProfileID: Fixtures.fallback.id)
        let resolution = Fixtures.resolver.resolve(
            collection: collection, activeBundleID: Fixtures.selfBundleID,
            manualProfileID: Fixtures.games.id, previousProfileID: Fixtures.editor.id
        )
        #expect(resolution == ProfileResolution(profile: nil, reason: .noProfiles))
        #expect(resolution.profileID == nil)
    }
}

@Suite("ProfileResolver: OpenSWSC in front")
struct ProfileResolverSelfAppTests {
    private typealias Fixtures = ResolutionFixtures

    @Test(
        "ignoreSelfAppForAutoSwitch keeps the previous profile while OpenSWSC is frontmost",
        arguments: ["io.github.txhiago.open-swsc", " IO.GitHub.TXhiago.Open-SWSC "])
    func preservesPreviousProfile(_ activeBundleID: String) {
        let resolution = Fixtures.resolver.resolve(
            collection: Fixtures.collection(), activeBundleID: activeBundleID, previousProfileID: Fixtures.editor.id
        )
        #expect(resolution == ProfileResolution(profile: Fixtures.editor, reason: .preservedForSelfApp))
    }

    @Test("Self-app preservation beats a profile that lists OpenSWSC itself")
    func preservationBeatsSelfAppMatch() {
        let selfMapped = Profile(name: "Self", associatedBundleIDs: [Fixtures.selfBundleID])
        let collection = Fixtures.collection([selfMapped, Fixtures.games])
        let preserved = Fixtures.resolver.resolve(
            collection: collection, activeBundleID: Fixtures.selfBundleID, previousProfileID: Fixtures.games.id)
        #expect(preserved == ProfileResolution(profile: Fixtures.games, reason: .preservedForSelfApp))
        let off = Fixtures.resolver.resolve(
            collection: Fixtures.collection([selfMapped, Fixtures.games], ignoreSelfApp: false),
            activeBundleID: Fixtures.selfBundleID, previousProfileID: Fixtures.games.id
        )
        #expect(off == ProfileResolution(profile: selfMapped, reason: .appMatch(bundleID: Fixtures.selfBundleID)))
    }

    @Test("With ignoreSelfAppForAutoSwitch off, OpenSWSC is treated like any other app")
    func disabled() {
        let resolution = Fixtures.resolver.resolve(
            collection: Fixtures.collection(ignoreSelfApp: false), activeBundleID: Fixtures.selfBundleID,
            previousProfileID: Fixtures.editor.id
        )
        #expect(resolution == ProfileResolution(profile: Fixtures.fallback, reason: .defaultProfile))
    }

    @Test("A deleted or missing previous profile falls through to the default")
    func noPreviousProfile() {
        for previous in [nil, Fixtures.deletedID] as [UUID?] {
            let resolution = Fixtures.resolver.resolve(
                collection: Fixtures.collection(), activeBundleID: Fixtures.selfBundleID, previousProfileID: previous
            )
            #expect(resolution == ProfileResolution(profile: Fixtures.fallback, reason: .defaultProfile))
        }
    }

    @Test("Other apps ignore previousProfileID")
    func otherAppsIgnorePrevious() {
        let matched = Fixtures.resolver.resolve(
            collection: Fixtures.collection(), activeBundleID: "com.example.game", previousProfileID: Fixtures.editor.id
        )
        #expect(matched.profile == Fixtures.games)
        let unmatched = Fixtures.resolver.resolve(
            collection: Fixtures.collection(), activeBundleID: "com.example.unknown",
            previousProfileID: Fixtures.editor.id
        )
        #expect(unmatched == ProfileResolution(profile: Fixtures.fallback, reason: .defaultProfile))
    }

    @Test("A resolver without a self bundle ID never preserves")
    func noSelfBundleID() {
        let resolver = ProfileResolver(selfBundleID: "  ")
        #expect(resolver.selfBundleID == nil)
        let resolution = resolver.resolve(
            collection: Fixtures.collection(), activeBundleID: Fixtures.selfBundleID,
            previousProfileID: Fixtures.editor.id
        )
        #expect(resolution.reason == .defaultProfile)
    }

    @Test("The default self bundle ID is the app's own ID inside an .app, else the shipped OpenSWSC ID")
    func defaultSelfBundleID() {
        #expect(ProfileResolver.openSWSCBundleIdentifier == Fixtures.selfBundleID)
        let app = URL(fileURLWithPath: "/Applications/OpenSWSC.app")
        let tool = URL(fileURLWithPath: "/usr/local/bin")
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(
                mainBundleIdentifier: "Dev.Example.OpenSWSC", mainBundleURL: app)
                == "dev.example.openswsc")
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(mainBundleIdentifier: nil, mainBundleURL: app)
                == Fixtures.selfBundleID
        )
        #expect(
            ProfileResolver.defaultSelfBundleIdentifier(mainBundleIdentifier: "com.apple.xctest", mainBundleURL: tool)
                == Fixtures.selfBundleID)
        #expect(ProfileResolver(selfBundleID: " IO.github.txhiago.OPEN-swsc ").selfBundleID == Fixtures.selfBundleID)
    }
}
