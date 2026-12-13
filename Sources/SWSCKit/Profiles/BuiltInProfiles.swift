// Curated built-in starter profiles (Stage 6.2, Issue #17).
// Pure Swift + Foundation only; all profiles satisfy `ProfileStore` schema v1 validation.
// Source of truth: `docs/profile-schema.md` and `docs/roadmap.md` (Issue #17).

import Foundation

/// Curated starter templates that users can instantiate via "New from Template" or on first launch.
public enum BuiltInProfileTemplate: String, CaseIterable, Identifiable, Hashable, Sendable {
    case rtsGeneric
    case macOSProductivity
    case creativeTimeline

    public var id: String { rawValue }

    /// Default display name for a profile created from this template.
    public var displayName: String {
        switch self {
        case .rtsGeneric:
            return "RTS Generic"
        case .macOSProductivity:
            return "macOS Productivity"
        case .creativeTimeline:
            return "Creative / Timeline"
        }
    }

    /// Short description shown in template pickers.
    public var summary: String {
        switch self {
        case .rtsGeneric:
            return "Arrow-key camera pan, group cycling twist, control groups, and unit orders."
        case .macOSProductivity:
            return "Smooth 2D scrolling, tab switching, Spaces navigation, and clipboard shortcuts."
        case .creativeTimeline:
            return "Timeline scroll & frame nudge, JKL transport, markers, and canvas pan."
        }
    }

    /// Creates a fresh `Profile` instance with a new `UUID` (or the supplied `id` / `name`).
    public func makeProfile(id: UUID = UUID(), name: String? = nil) -> Profile {
        BuiltInProfiles.profile(for: self, id: id, name: name)
    }
}

/// Factory for curated built-in starter profiles.
///
/// Every profile uses `tuningOverride: nil` so it inherits the verified Stage 2 ergonomic defaults from
/// `AppSettings.globalTuning` (`HardwareTuning.default`), and passes `Profile.validate()` and
/// `ProfileStore` JSON round-trips.
public enum BuiltInProfiles {
    /// All built-in templates in presentation order.
    public static let allTemplates: [BuiltInProfileTemplate] = BuiltInProfileTemplate.allCases

    /// The template seeded automatically when the store contains no profiles on first launch.
    public static let defaultStarterTemplate: BuiltInProfileTemplate = .macOSProductivity

    /// Creates the non-destructive starter profile seeded on first launch when no profiles exist.
    public static func firstLaunchDefaultProfile(id: UUID = UUID()) -> Profile {
        profile(for: defaultStarterTemplate, id: id)
    }

    /// Returns a unique profile name derived from `base` given `existingNames` (case-insensitive).
    ///
    /// If `base` is not in `existingNames`, returns the trimmed `base`; otherwise appends `" 2"`, `" 3"`, ...
    public static func uniqueName(base: String, existingNames: [String]) -> String {
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = trimmedBase.isEmpty ? "Profile" : trimmedBase
        let taken = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        guard taken.contains(effectiveBase.lowercased()) else { return effectiveBase }
        var suffix = 2
        while taken.contains("\(effectiveBase) \(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(effectiveBase) \(suffix)"
    }

    /// Builds a fresh starter `Profile` for `template`.
    public static func profile(
        for template: BuiltInProfileTemplate,
        id: UUID = UUID(),
        name: String? = nil
    ) -> Profile {
        let resolvedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName: String
        if let resolvedName, !resolvedName.isEmpty {
            finalName = resolvedName
        } else {
            finalName = template.displayName
        }
        switch template {
        case .rtsGeneric:
            return makeRTSGeneric(id: id, name: finalName)
        case .macOSProductivity:
            return makeMacOSProductivity(id: id, name: finalName)
        case .creativeTimeline:
            return makeCreativeTimeline(id: id, name: finalName)
        }
    }

    // MARK: - Templates

    private static func makeRTSGeneric(id: UUID, name: String) -> Profile {
        let defaultAxes = AxisConfig(
            xy: .discreteDirections(
                left: .keyHold(combo(Key.leftArrow, hint: "←")),
                right: .keyHold(combo(Key.rightArrow, hint: "→")),
                forward: .keyHold(combo(Key.upArrow, hint: "↑")),
                back: .keyHold(combo(Key.downArrow, hint: "↓"))
            ),
            rz: .discreteDirections(
                counterClockwise: .keyTap(combo(Key.tab, modifiers: [.shift], hint: "⇧Tab")),
                clockwise: .keyTap(combo(Key.tab, hint: "Tab"))
            )
        )

        let zoomBindings: [MappableButton: ButtonBinding] = [
            .zoomIn: ButtonBinding(label: "Zoom In", action: .scrollStep(deltaX: 0, deltaY: 3)),
            .zoomOut: ButtonBinding(label: "Zoom Out", action: .scrollStep(deltaX: 0, deltaY: -3)),
        ]

        let layers: [LayerKey: Layer] = [
            // Switch 1: Control groups & combat orders
            layer(.position1, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Group 1", Key.num1, hint: "1"),
                    .button2: tap("Group 2", Key.num2, hint: "2"),
                    .button3: tap("Group 3", Key.num3, hint: "3"),
                    .button4: tap("Group 4", Key.num4, hint: "4"),
                    .button5: tap("Group 5", Key.num5, hint: "5"),
                    .button6: tap("Group 6", Key.num6, hint: "6"),
                ]) { _, rhs in rhs }),
            layer(.position1, .shift1): Layer(buttons: [
                .button1: tap("Set 1", Key.num1, modifiers: [.control], hint: "⌃1"),
                .button2: tap("Set 2", Key.num2, modifiers: [.control], hint: "⌃2"),
                .button3: tap("Set 3", Key.num3, modifiers: [.control], hint: "⌃3"),
                .button4: tap("Set 4", Key.num4, modifiers: [.control], hint: "⌃4"),
                .button5: tap("Set 5", Key.num5, modifiers: [.control], hint: "⌃5"),
                .button6: tap("Set 6", Key.num6, modifiers: [.control], hint: "⌃6"),
            ]),
            layer(.position1, .shift2): Layer(buttons: [
                .button1: tap("Add 1", Key.num1, modifiers: [.shift], hint: "⇧1"),
                .button2: tap("Add 2", Key.num2, modifiers: [.shift], hint: "⇧2"),
                .button3: tap("Add 3", Key.num3, modifiers: [.shift], hint: "⇧3"),
                .button4: tap("Add 4", Key.num4, modifiers: [.shift], hint: "⇧4"),
                .button5: tap("Add 5", Key.num5, modifiers: [.shift], hint: "⇧5"),
                .button6: tap("Add 6", Key.num6, modifiers: [.shift], hint: "⇧6"),
            ]),
            layer(.position1, .shift3): Layer(buttons: [
                .button1: tap("Attack", Key.a, hint: "A"),
                .button2: tap("Stop", Key.s, hint: "S"),
                .button3: tap("Patrol", Key.p, hint: "P"),
                .button4: tap("Hold Pos", Key.h, hint: "H"),
                .button5: tap("Move", Key.m, hint: "M"),
                .button6: tap("Cancel", Key.escape, hint: "Esc"),
            ]),

            // Switch 2: Economy & production
            layer(.position2, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Build", Key.b, hint: "B"),
                    .button2: tap("Adv Build", Key.v, hint: "V"),
                    .button3: tap("Idle Worker", Key.f1, hint: "F1"),
                    .button4: tap("Base", Key.h, hint: "H"),
                    .button5: tap("Rally", Key.r, hint: "R"),
                    .button6: tap("Tech", Key.t, hint: "T"),
                ]) { _, rhs in rhs }),
            layer(.position2, .shift1): Layer(buttons: [
                .button1: tap("Train Q", Key.q, hint: "Q"),
                .button2: tap("Train W", Key.w, hint: "W"),
                .button3: tap("Train E", Key.e, hint: "E"),
                .button4: tap("Train R", Key.r, hint: "R"),
                .button5: tap("Upgrade", Key.u, hint: "U"),
                .button6: tap("Cancel", Key.escape, hint: "Esc"),
            ]),

            // Switch 3: Camera bookmarks & alerts
            layer(.position3, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Cam 1", Key.f1, hint: "F1"),
                    .button2: tap("Cam 2", Key.f2, hint: "F2"),
                    .button3: tap("Cam 3", Key.f3, hint: "F3"),
                    .button4: tap("Cam 4", Key.f4, hint: "F4"),
                    .button5: tap("Last Event", Key.space, hint: "Space"),
                    .button6: tap("Menu", Key.f10, hint: "F10"),
                ]) { _, rhs in rhs }),
            layer(.position3, .shift1): Layer(buttons: [
                .button1: tap("Set Cam 1", Key.f1, modifiers: [.control], hint: "⌃F1"),
                .button2: tap("Set Cam 2", Key.f2, modifiers: [.control], hint: "⌃F2"),
                .button3: tap("Set Cam 3", Key.f3, modifiers: [.control], hint: "⌃F3"),
                .button4: tap("Set Cam 4", Key.f4, modifiers: [.control], hint: "⌃F4"),
            ]),
        ]

        return Profile(
            id: id,
            name: name,
            associatedBundleIDs: [],
            fallbackToBaseLayer: true,
            tuningOverride: nil,
            defaultAxes: defaultAxes,
            layers: layers
        )
    }

    private static func makeMacOSProductivity(id: UUID, name: String) -> Profile {
        let defaultAxes = AxisConfig(
            xy: .continuousScroll(speed: 1.0, invertX: false, invertY: false, curve: .quadratic),
            rz: .discreteDirections(
                counterClockwise: .keyTap(combo(Key.leftBracket, modifiers: [.command, .shift], hint: "⇧⌘[")),
                clockwise: .keyTap(combo(Key.rightBracket, modifiers: [.command, .shift], hint: "⇧⌘]"))
            )
        )

        let zoomBindings: [MappableButton: ButtonBinding] = [
            .zoomIn: tap("Zoom In", Key.equal, modifiers: [.command], hint: "⌘+"),
            .zoomOut: tap("Zoom Out", Key.minus, modifiers: [.command], hint: "⌘-"),
        ]

        let spacesAxes = AxisConfig(
            xy: .discreteDirections(
                left: .keyTap(combo(Key.leftArrow, modifiers: [.control], hint: "⌃←")),
                right: .keyTap(combo(Key.rightArrow, modifiers: [.control], hint: "⌃→")),
                forward: .keyTap(combo(Key.upArrow, modifiers: [.control], hint: "⌃↑")),
                back: .keyTap(combo(Key.downArrow, modifiers: [.control], hint: "⌃↓"))
            ),
            rz: .discreteDirections(
                counterClockwise: .keyTap(combo(Key.leftBracket, modifiers: [.command], hint: "⌘[")),
                clockwise: .keyTap(combo(Key.rightBracket, modifiers: [.command], hint: "⌘]"))
            )
        )

        let layers: [LayerKey: Layer] = [
            // Switch 1: Everyday editing & window switching
            layer(.position1, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Copy", Key.c, modifiers: [.command], hint: "⌘C"),
                    .button2: tap("Paste", Key.v, modifiers: [.command], hint: "⌘V"),
                    .button3: tap("Undo", Key.z, modifiers: [.command], hint: "⌘Z"),
                    .button4: tap("Redo", Key.z, modifiers: [.command, .shift], hint: "⇧⌘Z"),
                    .button5: tap("Spotlight", Key.space, modifiers: [.command], hint: "⌘Space"),
                    .button6: tap("Switch App", Key.tab, modifiers: [.command], hint: "⌘Tab"),
                ]) { _, rhs in rhs }),
            layer(.position1, .shift1): Layer(buttons: [
                .button1: tap("Cut", Key.x, modifiers: [.command], hint: "⌘X"),
                .button2: tap("Select All", Key.a, modifiers: [.command], hint: "⌘A"),
                .button3: tap("Save", Key.s, modifiers: [.command], hint: "⌘S"),
                .button4: tap("Find", Key.f, modifiers: [.command], hint: "⌘F"),
                .button5: tap("New Tab", Key.t, modifiers: [.command], hint: "⌘T"),
                .button6: tap("Close Tab", Key.w, modifiers: [.command], hint: "⌘W"),
                .zoomIn: tap("Reset Zoom", Key.num0, modifiers: [.command], hint: "⌘0"),
                .zoomOut: tap("Hide App", Key.h, modifiers: [.command], hint: "⌘H"),
            ]),

            // Switch 2: Mission Control, Spaces & navigation
            layer(.position2, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Back", Key.leftBracket, modifiers: [.command], hint: "⌘["),
                    .button2: tap("Forward", Key.rightBracket, modifiers: [.command], hint: "⌘]"),
                    .button3: tap("Cycle Win", Key.grave, modifiers: [.command], hint: "⌘`"),
                    .button4: tap("Mission Ctrl", Key.upArrow, modifiers: [.control], hint: "⌃↑"),
                    .button5: tap("Spotlight", Key.space, modifiers: [.command], hint: "⌘Space"),
                    .button6: tap("Quick Look", Key.space, hint: "Space"),
                ]) { _, rhs in rhs },
                axesOverride: spacesAxes
            ),

            // Switch 3: Browser & reading
            layer(.position3, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Reload", Key.r, modifiers: [.command], hint: "⌘R"),
                    .button2: tap("Location", Key.l, modifiers: [.command], hint: "⌘L"),
                    .button3: tap("Prev Tab", Key.leftBracket, modifiers: [.command, .shift], hint: "⇧⌘["),
                    .button4: tap("Next Tab", Key.rightBracket, modifiers: [.command, .shift], hint: "⇧⌘]"),
                    .button5: tap("Reopen Tab", Key.t, modifiers: [.command, .shift], hint: "⇧⌘T"),
                    .button6: tap("Close Tab", Key.w, modifiers: [.command], hint: "⌘W"),
                ]) { _, rhs in rhs }),
        ]

        return Profile(
            id: id,
            name: name,
            associatedBundleIDs: [],
            fallbackToBaseLayer: true,
            tuningOverride: nil,
            defaultAxes: defaultAxes,
            layers: layers
        )
    }

    private static func makeCreativeTimeline(id: UUID, name: String) -> Profile {
        let defaultAxes = AxisConfig(
            xy: .continuousScroll(speed: 1.0, invertX: false, invertY: false, curve: .quadratic),
            rz: .discreteDirections(
                counterClockwise: .keyTap(combo(Key.leftArrow, hint: "←")),
                clockwise: .keyTap(combo(Key.rightArrow, hint: "→"))
            )
        )

        let canvasAxes = AxisConfig(
            xy: .continuousMouse(
                speed: 1.0,
                invertX: false,
                invertY: false,
                curve: .quadratic,
                holdMouseButton: .middle
            ),
            rz: .discreteDirections(
                counterClockwise: .keyTap(combo(Key.leftBracket, hint: "[")),
                clockwise: .keyTap(combo(Key.rightBracket, hint: "]"))
            )
        )

        let zoomBindings: [MappableButton: ButtonBinding] = [
            .zoomIn: tap("Zoom In", Key.equal, modifiers: [.command], hint: "⌘+"),
            .zoomOut: tap("Zoom Out", Key.minus, modifiers: [.command], hint: "⌘-"),
        ]

        let layers: [LayerKey: Layer] = [
            // Switch 1: Video / audio timeline editing
            layer(.position1, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Play/Pause", Key.space, hint: "Space"),
                    .button2: tap("Split", Key.b, modifiers: [.command], hint: "⌘B"),
                    .button3: tap("Undo", Key.z, modifiers: [.command], hint: "⌘Z"),
                    .button4: tap("Redo", Key.z, modifiers: [.command, .shift], hint: "⇧⌘Z"),
                    .button5: tap("Marker", Key.m, hint: "M"),
                    .button6: tap("Delete", Key.delete, hint: "Delete"),
                ]) { _, rhs in rhs }),
            layer(.position1, .shift1): Layer(buttons: [
                .button1: tap("Rewind (J)", Key.j, hint: "J"),
                .button2: tap("Stop (K)", Key.k, hint: "K"),
                .button3: tap("Fast Fwd (L)", Key.l, hint: "L"),
                .button4: tap("Mark In", Key.i, hint: "I"),
                .button5: tap("Mark Out", Key.o, hint: "O"),
                .button6: tap("Save", Key.s, modifiers: [.command], hint: "⌘S"),
            ]),

            // Switch 2: Canvas navigation & brush tools
            layer(.position2, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Brush", Key.b, hint: "B"),
                    .button2: tap("Eraser", Key.e, hint: "E"),
                    .button3: tap("Undo", Key.z, modifiers: [.command], hint: "⌘Z"),
                    .button4: tap("Redo", Key.z, modifiers: [.command, .shift], hint: "⇧⌘Z"),
                    .button5: tap("Eyedropper", Key.i, hint: "I"),
                    .button6: ButtonBinding(label: "Hand", action: .keyHold(combo(Key.space, hint: "Space"))),
                ]) { _, rhs in rhs },
                axesOverride: canvasAxes
            ),

            // Switch 3: Review & export shortcuts
            layer(.position3, .base): Layer(
                buttons: zoomBindings.merging([
                    .button1: tap("Play/Pause", Key.space, hint: "Space"),
                    .button2: tap("Prev Frame", Key.leftArrow, hint: "←"),
                    .button3: tap("Next Frame", Key.rightArrow, hint: "→"),
                    .button4: tap("Marker", Key.m, hint: "M"),
                    .button5: tap("Save", Key.s, modifiers: [.command], hint: "⌘S"),
                    .button6: tap("Export", Key.e, modifiers: [.command], hint: "⌘E"),
                ]) { _, rhs in rhs }),
        ]

        return Profile(
            id: id,
            name: name,
            associatedBundleIDs: [],
            fallbackToBaseLayer: true,
            tuningOverride: nil,
            defaultAxes: defaultAxes,
            layers: layers
        )
    }

    // MARK: - Helpers

    private static func layer(_ position: ProfileSwitchPosition, _ shiftMask: ShiftMask) -> LayerKey {
        LayerKey(position: position, shiftMask: shiftMask)
    }

    private static func combo(
        _ keyCode: UInt16,
        modifiers: [KeyModifier] = [],
        hint: String
    ) -> KeyCombo {
        let canonicalModifiers = KeyModifier.allCases.filter(modifiers.contains)
        return KeyCombo(keyCode: keyCode, modifiers: canonicalModifiers, displayHint: hint)
    }

    private static func tap(
        _ label: String,
        _ keyCode: UInt16,
        modifiers: [KeyModifier] = [],
        hint: String
    ) -> ButtonBinding {
        ButtonBinding(label: label, action: .keyTap(combo(keyCode, modifiers: modifiers, hint: hint)))
    }

    /// Hardware-layout-stable ANSI macOS virtual key codes (`CGKeyCode` values).
    private enum Key {
        static let a: UInt16 = 0
        static let s: UInt16 = 1
        static let f: UInt16 = 3
        static let h: UInt16 = 4
        static let z: UInt16 = 6
        static let x: UInt16 = 7
        static let c: UInt16 = 8
        static let v: UInt16 = 9
        static let b: UInt16 = 11
        static let q: UInt16 = 12
        static let w: UInt16 = 13
        static let e: UInt16 = 14
        static let r: UInt16 = 15
        static let t: UInt16 = 17
        static let num1: UInt16 = 18
        static let num2: UInt16 = 19
        static let num3: UInt16 = 20
        static let num4: UInt16 = 21
        static let num6: UInt16 = 22
        static let num5: UInt16 = 23
        static let equal: UInt16 = 24
        static let minus: UInt16 = 27
        static let num0: UInt16 = 29
        static let rightBracket: UInt16 = 30
        static let o: UInt16 = 31
        static let u: UInt16 = 32
        static let leftBracket: UInt16 = 33
        static let i: UInt16 = 34
        static let p: UInt16 = 35
        static let l: UInt16 = 37
        static let j: UInt16 = 38
        static let k: UInt16 = 40
        static let m: UInt16 = 46
        static let tab: UInt16 = 48
        static let space: UInt16 = 49
        static let grave: UInt16 = 50
        static let delete: UInt16 = 51
        static let escape: UInt16 = 53
        static let f1: UInt16 = 122
        static let f2: UInt16 = 120
        static let f3: UInt16 = 99
        static let f4: UInt16 = 118
        static let f10: UInt16 = 109
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
        static let downArrow: UInt16 = 125
        static let upArrow: UInt16 = 126
    }
}
