import Foundation
import SWSCKit

/// Hand-written profiles shared by the `OpenSWSCCore` suites.
enum CoreFixtures {
    static let alphaID = UUID.fixture("00000000-0000-4000-8000-00000000A001")
    static let betaID = UUID.fixture("00000000-0000-4000-8000-00000000B002")
    static let missingID = UUID.fixture("00000000-0000-4000-8000-00000000FFFF")

    static let p1Base = LayerKey(position: .position1)
    static let p1Shift1 = LayerKey(position: .position1, shiftMask: .shift1)
    static let p2Base = LayerKey(position: .position2)

    static let keyA = KeyCombo(keyCode: 0x00)
    static let keyS = KeyCombo(keyCode: 0x01)

    /// `Button 1` taps `A` in position 1 base.
    static let alpha = Profile(
        id: alphaID,
        name: "Alpha",
        layers: [p1Base: Layer(buttons: [.button1: ButtonBinding(action: .keyTap(keyA))])]
    )

    /// `Button 2` holds `S` in position 1 base; associated with a game bundle ID.
    static let beta = Profile(
        id: betaID,
        name: "Beta",
        associatedBundleIDs: ["com.example.game"],
        layers: [p1Base: Layer(buttons: [.button2: ButtonBinding(action: .keyHold(keyS))])]
    )

    static let recordedMacro = MacroDefinition(
        name: "Recorded",
        steps: [.keyTap(KeyCombo(keyCode: 0x0C)), .delay(milliseconds: 50), .keyTap(KeyCombo(keyCode: 0x0E))]
    )
}
