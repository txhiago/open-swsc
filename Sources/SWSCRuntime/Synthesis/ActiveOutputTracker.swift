// Pure bookkeeping of every virtual key, modifier, and mouse button the runtime holds, so the
// runtime never leaves macOS with a stuck key. See `docs/architecture.md` Section 5.1.

import SWSCKit

/// One edge of a held output that must reach macOS.
///
/// `ActiveOutputTracker` returns these in the exact order they must be posted.
public enum OutputTransition: Hashable, Sendable {
    case keyDown(UInt16)
    case keyUp(UInt16)
    case modifierDown(KeyModifier)
    case modifierUp(KeyModifier)
    case mouseDown(MouseButton)
    case mouseUp(MouseButton)
}

extension KeyModifier {
    /// The macOS virtual key code posted for this modifier (the left-hand key).
    public var virtualKeyCode: UInt16 {
        switch self {
        case .command: return 0x37
        case .shift: return 0x38
        case .option: return 0x3A
        case .control: return 0x3B
        case .function: return 0x3F
        }
    }

    /// The modifier produced by a modifier key's virtual key code (left or right hand), if any.
    public init?(virtualKeyCode: UInt16) {
        switch virtualKeyCode {
        case 0x37, 0x36: self = .command
        case 0x38, 0x3C: self = .shift
        case 0x3A, 0x3D: self = .option
        case 0x3B, 0x3E: self = .control
        case 0x3F: self = .function
        default: return nil
        }
    }
}

/// A pure, deterministic record of every key, modifier, and mouse button currently held.
///
/// - Keys, modifiers, and mouse buttons are reference counted: a duplicate press never produces a
///   second down transition, and only the last matching release produces the up transition.
/// - Each key hold remembers the modifiers it pressed, so overlapping holds that share a modifier
///   (`Cmd+A` and `Cmd+B`) keep it held until the last holder releases, and a release can never
///   drop a modifier that another hold still needs.
/// - Releases without a matching press are ignored; counts never underflow.
/// - Holding a modifier key's virtual key code (for example `0x38` Shift) holds that modifier.
/// - `releaseAll()` releases keys (ascending key code), then mouse buttons, then modifiers (both in
///   declaration order), clears everything, and returns nothing when called again.
public struct ActiveOutputTracker: Hashable, Sendable {
    /// Active holds per key code; each entry is the set of modifiers that hold pressed.
    private var keyHolds: [UInt16: [Set<KeyModifier>]] = [:]
    private var modifierCounts: [KeyModifier: Int] = [:]
    private var mouseButtonCounts: [MouseButton: Int] = [:]

    public init() {}

    // MARK: - State

    /// Held non-modifier key codes, ascending.
    public var activeKeys: [UInt16] {
        keyHolds.keys.filter { KeyModifier(virtualKeyCode: $0) == nil }.sorted()
    }

    /// Held modifiers.
    public var activeModifiers: Set<KeyModifier> {
        Set(modifierCounts.keys)
    }

    /// Held mouse buttons, in `MouseButton.allCases` order.
    public var activeMouseButtons: [MouseButton] {
        MouseButton.allCases.filter { mouseButtonCounts[$0] != nil }
    }

    /// The button whose drag event relative motion must post, or `nil` for a plain move.
    ///
    /// With several buttons held, the first in `MouseButton.allCases` order wins
    /// (`left`, `right`, `middle`, `button4`, `button5`).
    public var dragButton: MouseButton? {
        activeMouseButtons.first
    }

    /// `true` when nothing is held.
    public var isIdle: Bool {
        keyHolds.isEmpty && modifierCounts.isEmpty && mouseButtonCounts.isEmpty
    }

    /// The number of active holds of `keyCode` (including modifier key codes).
    public func holdCount(ofKey keyCode: UInt16) -> Int {
        keyHolds[keyCode]?.count ?? 0
    }

    /// The number of active holds that need `modifier`.
    public func holdCount(of modifier: KeyModifier) -> Int {
        modifierCounts[modifier] ?? 0
    }

    /// The number of active holds of `button`.
    public func holdCount(of button: MouseButton) -> Int {
        mouseButtonCounts[button] ?? 0
    }

    /// `true` while `keyCode` is held (a modifier key code counts while any hold of it is active).
    public func isHeld(key keyCode: UInt16) -> Bool {
        keyHolds[keyCode] != nil
    }

    /// `true` while `button` is held.
    public func isHeld(_ button: MouseButton) -> Bool {
        mouseButtonCounts[button] != nil
    }

    // MARK: - Keys

    /// Records one hold of `keyCode` with `modifiers` and returns the transitions to post.
    public mutating func pressKey(_ keyCode: UInt16, modifiers: [KeyModifier]) -> [OutputTransition] {
        let attached = Self.attachedModifiers(keyCode, modifiers)
        var transitions: [OutputTransition] = []
        for modifier in KeyModifier.allCases where attached.contains(modifier) {
            if retainModifier(modifier) {
                transitions.append(.modifierDown(modifier))
            }
        }
        let isFirstHold = keyHolds[keyCode] == nil
        keyHolds[keyCode, default: []].append(attached)
        if isFirstHold, KeyModifier(virtualKeyCode: keyCode) == nil {
            transitions.append(.keyDown(keyCode))
        }
        return transitions
    }

    /// Ends one hold of `keyCode` and returns the transitions to post.
    ///
    /// The hold pressed with exactly `modifiers` is ended if there is one; otherwise the oldest hold
    /// of the key is. Only the modifiers that hold pressed are released. Without any hold of the key
    /// this does nothing.
    public mutating func releaseKey(_ keyCode: UInt16, modifiers: [KeyModifier]) -> [OutputTransition] {
        guard var holds = keyHolds[keyCode], !holds.isEmpty else { return [] }
        let requested = Self.attachedModifiers(keyCode, modifiers)
        let index = holds.firstIndex(of: requested) ?? holds.startIndex
        let attached = holds.remove(at: index)
        var transitions: [OutputTransition] = []
        if holds.isEmpty {
            keyHolds[keyCode] = nil
            if KeyModifier(virtualKeyCode: keyCode) == nil {
                transitions.append(.keyUp(keyCode))
            }
        } else {
            keyHolds[keyCode] = holds
        }
        for modifier in KeyModifier.allCases.reversed() where attached.contains(modifier) {
            if releaseModifier(modifier) {
                transitions.append(.modifierUp(modifier))
            }
        }
        return transitions
    }

    /// The transitions of one tap of `keyCode` with `modifiers`; the tracked state does not change.
    ///
    /// Already-held modifiers are not pressed again; the others are pressed before the key and
    /// released after it in reverse order. Returns `[]` when the key is held (so the hold survives).
    public func tapTransitions(_ keyCode: UInt16, modifiers: [KeyModifier]) -> [OutputTransition] {
        guard !isHeld(key: keyCode) else { return [] }
        let tapModifier = KeyModifier(virtualKeyCode: keyCode)
        if let tapModifier, activeModifiers.contains(tapModifier) {
            return []
        }
        let extra = KeyModifier.allCases.filter {
            Set(modifiers).contains($0) && !activeModifiers.contains($0) && $0 != tapModifier
        }
        var transitions = extra.map(OutputTransition.modifierDown)
        if let tapModifier {
            transitions += [.modifierDown(tapModifier), .modifierUp(tapModifier)]
        } else {
            transitions += [.keyDown(keyCode), .keyUp(keyCode)]
        }
        transitions += extra.reversed().map(OutputTransition.modifierUp)
        return transitions
    }

    // MARK: - Mouse buttons

    /// Records one hold of `button` and returns the transitions to post.
    public mutating func pressMouseButton(_ button: MouseButton) -> [OutputTransition] {
        let count = mouseButtonCounts[button, default: 0]
        mouseButtonCounts[button] = count + 1
        return count == 0 ? [.mouseDown(button)] : []
    }

    /// Ends one hold of `button` and returns the transitions to post (none without a hold).
    public mutating func releaseMouseButton(_ button: MouseButton) -> [OutputTransition] {
        guard let count = mouseButtonCounts[button] else { return [] }
        if count > 1 {
            mouseButtonCounts[button] = count - 1
            return []
        }
        mouseButtonCounts[button] = nil
        return [.mouseUp(button)]
    }

    // MARK: - Release all

    /// Releases everything: keys (ascending), then mouse buttons, then modifiers. Idempotent.
    public mutating func releaseAll() -> [OutputTransition] {
        var transitions = activeKeys.map(OutputTransition.keyUp)
        transitions += activeMouseButtons.map(OutputTransition.mouseUp)
        transitions += KeyModifier.allCases.filter { modifierCounts[$0] != nil }.map(OutputTransition.modifierUp)
        keyHolds.removeAll()
        modifierCounts.removeAll()
        mouseButtonCounts.removeAll()
        return transitions
    }

    // MARK: - Private

    /// The modifiers a hold of `keyCode` needs: `modifiers` plus the key's own modifier, if any.
    private static func attachedModifiers(_ keyCode: UInt16, _ modifiers: [KeyModifier]) -> Set<KeyModifier> {
        var attached = Set(modifiers)
        if let own = KeyModifier(virtualKeyCode: keyCode) {
            attached.insert(own)
        }
        return attached
    }

    /// Adds a holder of `modifier`; returns `true` when it was not held before.
    private mutating func retainModifier(_ modifier: KeyModifier) -> Bool {
        let count = modifierCounts[modifier, default: 0]
        modifierCounts[modifier] = count + 1
        return count == 0
    }

    /// Removes a holder of `modifier`; returns `true` when no holder is left.
    private mutating func releaseModifier(_ modifier: KeyModifier) -> Bool {
        guard let count = modifierCounts[modifier] else { return false }
        if count > 1 {
            modifierCounts[modifier] = count - 1
            return false
        }
        modifierCounts[modifier] = nil
        return true
    }
}
