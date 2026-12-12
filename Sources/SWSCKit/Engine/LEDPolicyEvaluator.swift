// Desired hardware LED state from the active layer and `LEDSettings` (Stage 3.3).
// Source of truth: `docs/profile-schema.md` (Section 3.2) and `docs/architecture.md` (Section 5.3).
// This file must not import IOKit, CoreGraphics, ApplicationServices, AppKit, ServiceManagement, or SwiftUI.

/// Computes the desired `LEDStateReport` (Feature Report ID `1`) purely from `LEDMode` values.
///
/// - Slots `0...5` are the amber LEDs of `button1...button6`; slot `6` (`HardwareConstants.recLEDSlot`)
///   is the red `REC` LED.
/// - `policy`:
///   - `.mappedIndicators`: a button LED is `.solid` when the button resolves to an action in the active
///     layer (honoring `Profile.fallbackToBaseLayer`); `.none` and `.disabled` stay `.off`.
///   - `.alwaysSolid`: every button LED is `.solid`.
///   - `.alwaysOff`: every button LED is `.off`, even while a macro plays.
/// - `blinkOnActiveMacro` (under `.mappedIndicators` and `.alwaysSolid` only): a button in
///   `activeMacroButtons` is `.fastBlink`.
/// - Paused or no profile: every button LED is `.off`.
/// - The `REC` LED is always `recLEDMode` (`.off` in MVP v1.0; Stage 6 recording drives it).
///
/// Every slot comes from `LEDMode.wireValue`, so the firmware-rejected value `3` is unrepresentable.
public struct LEDPolicyEvaluator: Equatable, Sendable {
    public var settings: LEDSettings

    public init(settings: LEDSettings = .default) {
        self.settings = settings
    }

    /// The amber LED slot (`0...5`) of `button`, or `nil` for `zoomIn`, `zoomOut`, and `rec`.
    public static func slot(for button: MappableButton) -> Int? {
        switch button {
        case .button1: 0
        case .button2: 1
        case .button3: 2
        case .button4: 3
        case .button5: 4
        case .button6: 5
        case .zoomIn, .zoomOut, .rec: nil
        }
    }

    /// The buttons with an amber LED, in slot order.
    public static let ledButtons: [MappableButton] = [.button1, .button2, .button3, .button4, .button5, .button6]

    /// The desired mode of all 7 slots (index = slot).
    public func modes(
        profile: Profile?,
        layer: LayerKey,
        isPaused: Bool = false,
        activeMacroButtons: Set<MappableButton> = [],
        recLEDMode: LEDMode = .off
    ) -> [LEDMode] {
        var modes = Array(repeating: LEDMode.off, count: HardwareConstants.ledSlotCount)
        modes[HardwareConstants.recLEDSlot] = recLEDMode
        guard !isPaused, let profile else { return modes }
        for (slot, button) in Self.ledButtons.enumerated() {
            modes[slot] = buttonMode(button, profile: profile, layer: layer, activeMacroButtons: activeMacroButtons)
        }
        return modes
    }

    /// The desired LED report. Never contains a firmware-rejected value.
    public func evaluate(
        profile: Profile?,
        layer: LayerKey,
        isPaused: Bool = false,
        activeMacroButtons: Set<MappableButton> = [],
        recLEDMode: LEDMode = .off
    ) -> LEDStateReport {
        Self.report(
            from: modes(
                profile: profile,
                layer: layer,
                isPaused: isPaused,
                activeMacroButtons: activeMacroButtons,
                recLEDMode: recLEDMode
            )
        )
    }

    /// Encodes per-slot modes (missing trailing slots are `.off`, extra slots are ignored).
    public static func report(from modes: [LEDMode]) -> LEDStateReport {
        let payload = modes.prefix(HardwareConstants.ledSlotCount).enumerated().reduce(UInt16(0)) { partial, element in
            partial | UInt16(element.element.wireValue) << UInt16(element.offset * 2)
        }
        return LEDStateReport(payload: payload)
    }

    private func buttonMode(
        _ button: MappableButton,
        profile: Profile,
        layer: LayerKey,
        activeMacroButtons: Set<MappableButton>
    ) -> LEDMode {
        let base: LEDMode
        switch settings.policy {
        case .alwaysOff:
            return .off
        case .alwaysSolid:
            base = .solid
        case .mappedIndicators:
            base = LayerResolver.isBound(LayerResolver.action(for: button, in: layer, profile: profile)) ? .solid : .off
        }
        if settings.blinkOnActiveMacro, activeMacroButtons.contains(button) {
            return .fastBlink
        }
        return base
    }
}
