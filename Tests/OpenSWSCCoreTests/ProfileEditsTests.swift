// `ProfileEdits`: the pure profile mutations behind the editor, including sparse-JSON pruning, Base-layer
// fallback queries, axis overrides, app associations, and export file names.

import Foundation
import OpenSWSCCore
import SWSCKit
import Testing

private enum EditFixtures {
    static let id = UUID.fixture("00000000-0000-4000-8000-00000000D005")
    static let tapA = Action.keyTap(CoreFixtures.keyA)
    static let tapS = Action.keyTap(CoreFixtures.keyS)
    static let scrollAxes = AxisConfig(
        xy: .continuousScroll(speed: 2, invertX: false, invertY: true, curve: .quadratic),
        rz: .disabled
    )
    static let mouseAxes = AxisConfig(
        xy: .continuousMouse(speed: 1, invertX: false, invertY: false, curve: .linear, holdMouseButton: nil)
    )

    /// Base: `Button 1` taps `A`, `Button 2` is disabled, `Button 3` taps `S`, with a scroll axis override.
    /// Shift 1: `Button 3` is disabled, `Button 4` taps `A`.
    static func profile(fallback: Bool = true) -> Profile {
        Profile(
            id: id,
            name: "Edits",
            fallbackToBaseLayer: fallback,
            defaultAxes: mouseAxes,
            layers: [
                CoreFixtures.p1Base: Layer(
                    buttons: [
                        .button1: ButtonBinding(action: tapA),
                        .button2: ButtonBinding(action: .disabled),
                        .button3: ButtonBinding(action: tapS),
                    ],
                    axesOverride: scrollAxes
                ),
                CoreFixtures.p1Shift1: Layer(
                    buttons: [.button3: ButtonBinding(action: .disabled), .button4: ButtonBinding(action: tapA)]
                ),
            ]
        )
    }
}

@Suite("ProfileEdits: button bindings")
struct ProfileEditsBindingTests {
    private let profile = EditFixtures.profile()
    private let base = CoreFixtures.p1Base
    private let shift = CoreFixtures.p1Shift1

    @Test("ownBinding reads the layer itself without fallback")
    func ownBinding() {
        #expect(
            ProfileEdits.ownBinding(of: .button1, in: base, profile: profile)
                == ButtonBinding(action: EditFixtures.tapA))
        #expect(ProfileEdits.ownBinding(of: .button1, in: shift, profile: profile) == nil)
        #expect(ProfileEdits.ownBinding(of: .button1, in: CoreFixtures.p2Base, profile: profile) == nil)
    }

    @Test("inheritedAction returns an active Base action only for an unbound button in a shifted layer")
    func inheritedAction() {
        #expect(ProfileEdits.inheritedAction(of: .button1, in: shift, profile: profile) == EditFixtures.tapA)
        #expect(ProfileEdits.inheritedAction(of: .button1, in: base, profile: profile) == nil)
        #expect(ProfileEdits.inheritedAction(of: .button2, in: shift, profile: profile) == nil)
        #expect(ProfileEdits.inheritedAction(of: .button3, in: shift, profile: profile) == nil)
        #expect(ProfileEdits.inheritedAction(of: .button4, in: shift, profile: profile) == nil)
        #expect(ProfileEdits.inheritedAction(of: .button6, in: shift, profile: profile) == nil)
        let noFallback = EditFixtures.profile(fallback: false)
        #expect(ProfileEdits.inheritedAction(of: .button1, in: shift, profile: noFallback) == nil)
    }

    @Test("inheritsBaseDisabled is true only when the Base layer disables an unbound shifted button")
    func inheritsBaseDisabled() {
        #expect(ProfileEdits.inheritsBaseDisabled(of: .button2, in: shift, profile: profile))
        #expect(!ProfileEdits.inheritsBaseDisabled(of: .button2, in: base, profile: profile))
        #expect(!ProfileEdits.inheritsBaseDisabled(of: .button1, in: shift, profile: profile))
        #expect(!ProfileEdits.inheritsBaseDisabled(of: .button3, in: shift, profile: profile))
        #expect(
            !ProfileEdits.inheritsBaseDisabled(of: .button2, in: shift, profile: EditFixtures.profile(fallback: false)))
    }

    @Test("inheritedButtonCount counts buttons using a Base binding")
    func inheritedButtonCount() {
        #expect(ProfileEdits.inheritedButtonCount(in: shift, profile: profile) == 1)
        #expect(ProfileEdits.inheritedButtonCount(in: base, profile: profile) == 0)
        #expect(ProfileEdits.inheritedButtonCount(in: shift, profile: EditFixtures.profile(fallback: false)) == 0)
    }

    @Test("normalizedLabel trims and drops empty labels")
    func normalizedLabel() {
        #expect(ProfileEdits.normalizedLabel(nil) == nil)
        #expect(ProfileEdits.normalizedLabel(" \n ") == nil)
        #expect(ProfileEdits.normalizedLabel("  Build  ") == "Build")
    }

    @Test("setting stores bindings with a normalized label")
    func settingStores() {
        let edited = ProfileEdits.setting(
            ButtonBinding(label: "  Go  ", action: EditFixtures.tapS), for: .button5, in: CoreFixtures.p2Base,
            of: profile)
        #expect(
            edited.layers[CoreFixtures.p2Base]?.buttons[.button5]
                == ButtonBinding(label: "Go", action: EditFixtures.tapS))

        let blankLabel = ProfileEdits.setting(
            ButtonBinding(label: "  ", action: EditFixtures.tapS), for: .button1, in: base, of: profile)
        #expect(blankLabel.layers[base]?.buttons[.button1] == ButtonBinding(action: EditFixtures.tapS))

        let labelOnly = ProfileEdits.setting(
            ButtonBinding(label: "Note", action: .none), for: .button6, in: base, of: profile)
        #expect(labelOnly.layers[base]?.buttons[.button6] == ButtonBinding(label: "Note", action: .none))

        let disabled = ProfileEdits.setting(ButtonBinding(action: .disabled), for: .button6, in: shift, of: profile)
        #expect(disabled.layers[shift]?.buttons[.button6] == ButtonBinding(action: .disabled))
    }

    @Test("setting with nil or an unlabelled .none removes the entry and prunes an empty layer")
    func settingRemoves() {
        let cleared = ProfileEdits.setting(nil, for: .button3, in: shift, of: profile)
        #expect(cleared.layers[shift]?.buttons[.button3] == nil)
        #expect(cleared.layers[shift]?.buttons[.button4] != nil)

        let empty = ProfileEdits.setting(ButtonBinding(action: .none), for: .button4, in: shift, of: cleared)
        #expect(empty.layers[shift] == nil)

        let untouchedLayer = ProfileEdits.setting(nil, for: .button1, in: CoreFixtures.p2Base, of: profile)
        #expect(untouchedLayer.layers[CoreFixtures.p2Base] == nil)
        #expect(untouchedLayer == profile)
    }

    @Test("pruned keeps layers with buttons or an axis override")
    func pruned() {
        var profile = profile
        profile.layers[CoreFixtures.p2Base] = Layer()
        profile.layers[CoreFixtures.p1Shift1] = Layer(axesOverride: EditFixtures.scrollAxes)

        #expect(ProfileEdits.pruned(profile, layer: CoreFixtures.p2Base).layers[CoreFixtures.p2Base] == nil)
        #expect(ProfileEdits.pruned(profile, layer: CoreFixtures.p1Shift1) == profile)
        #expect(ProfileEdits.pruned(profile, layer: base) == profile)
        #expect(ProfileEdits.pruned(profile, layer: LayerKey(position: .position3)) == profile)
    }
}

@Suite("ProfileEdits: axes")
struct ProfileEditsAxesTests {
    private let profile = EditFixtures.profile()
    private let base = CoreFixtures.p1Base
    private let shift = CoreFixtures.p1Shift1
    private let other = CoreFixtures.p2Base

    @Test("hasAxesOverride and editedAxes read the layer override, else the profile default")
    func readAxes() {
        #expect(ProfileEdits.hasAxesOverride(in: base, profile: profile))
        #expect(!ProfileEdits.hasAxesOverride(in: shift, profile: profile))
        #expect(ProfileEdits.editedAxes(in: base, profile: profile) == EditFixtures.scrollAxes)
        #expect(ProfileEdits.editedAxes(in: other, profile: profile) == EditFixtures.mouseAxes)
    }

    @Test("Turning an override on seeds it with the axes in use; turning it off removes it")
    func toggleOverride() {
        let seededFromBase = ProfileEdits.settingAxesOverride(true, in: shift, of: profile)
        #expect(seededFromBase.layers[shift]?.axesOverride == EditFixtures.scrollAxes)

        let seededFromDefault = ProfileEdits.settingAxesOverride(true, in: other, of: profile)
        #expect(seededFromDefault.layers[other]?.axesOverride == EditFixtures.mouseAxes)

        #expect(ProfileEdits.settingAxesOverride(true, in: base, of: profile) == profile)

        let removed = ProfileEdits.settingAxesOverride(false, in: other, of: seededFromDefault)
        #expect(removed.layers[other] == nil)

        let baseOff = ProfileEdits.settingAxesOverride(false, in: base, of: profile)
        #expect(baseOff.layers[base]?.axesOverride == nil)
        #expect(baseOff.layers[base]?.buttons.count == 3)
    }

    @Test("settingEditedAxes writes the layer override when present, else the profile default")
    func settingEditedAxes() {
        let config = AxisConfig(rz: .continuousScroll(axis: .horizontal, speed: 3, invert: false, curve: .cubic))

        let override = ProfileEdits.settingEditedAxes(config, in: base, of: profile)
        #expect(override.layers[base]?.axesOverride == config)
        #expect(override.defaultAxes == EditFixtures.mouseAxes)

        let defaults = ProfileEdits.settingEditedAxes(config, in: other, of: profile)
        #expect(defaults.defaultAxes == config)
        #expect(defaults.layers[other] == nil)
    }

    @Test("inheritsBaseAxesOverride needs a shifted layer without its own override and fallback on")
    func inheritsBaseAxesOverride() {
        #expect(ProfileEdits.inheritsBaseAxesOverride(in: shift, profile: profile))
        #expect(!ProfileEdits.inheritsBaseAxesOverride(in: base, profile: profile))
        #expect(!ProfileEdits.inheritsBaseAxesOverride(in: shift, profile: EditFixtures.profile(fallback: false)))
        #expect(
            !ProfileEdits.inheritsBaseAxesOverride(
                in: shift, profile: ProfileEdits.settingAxesOverride(true, in: shift, of: profile))
        )
        let p2Shift = LayerKey(position: .position2, shiftMask: .shift2)
        #expect(!ProfileEdits.inheritsBaseAxesOverride(in: p2Shift, profile: profile))
    }
}

@Suite("ProfileEdits: app associations and file names")
struct ProfileEditsAssociationTests {
    @Test("Bundle IDs are added normalized and deduplicated, and removed exactly")
    func bundleIDs() {
        let profile = EditFixtures.profile()
        let added = ProfileEdits.addingBundleIDs(
            ["  Com.Example.Game ", "com.example.game", "com.example.editor"], to: profile)
        #expect(Set(added.associatedBundleIDs) == ["com.example.game", "com.example.editor"])
        #expect(added.associatedBundleIDs.count == 2)

        let removed = ProfileEdits.removingBundleID("com.example.game", from: added)
        #expect(removed.associatedBundleIDs == ["com.example.editor"])
        #expect(ProfileEdits.removingBundleID("missing", from: removed) == removed)
    }

    @Test("Typed bundle IDs are trimmed and lowercased; empty or spaced text is rejected")
    func normalizedBundleID() {
        #expect(ProfileEdits.normalizedBundleID("  Com.Apple.Finder \n") == "com.apple.finder")
        #expect(ProfileEdits.normalizedBundleID("   ") == nil)
        #expect(ProfileEdits.normalizedBundleID("com.apple finder") == nil)
    }

    @Test("Export file names replace forbidden characters, trim dots and spaces, and cap the length")
    func exportFileName() {
        #expect(ProfileEdits.exportFileName(for: "RTS: Generic") == "RTS- Generic.json")
        #expect(ProfileEdits.exportFileName(for: "a/b\\c?d%e*f|g\"h<i>j") == "a-b-c-d-e-f-g-h-i-j.json")
        #expect(ProfileEdits.exportFileName(for: "Line\nBreak\tTab") == "Line-Break-Tab.json")
        #expect(ProfileEdits.exportFileName(for: "  ..Hidden..  ") == "Hidden.json")
        #expect(ProfileEdits.exportFileName(for: "") == "Profile.json")
        #expect(ProfileEdits.exportFileName(for: " . ") == "Profile.json")
        let long = String(repeating: "x", count: 200)
        #expect(ProfileEdits.exportFileName(for: long) == String(repeating: "x", count: 120) + ".json")
    }
}
