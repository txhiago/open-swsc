// Puck axis bindings (schema v1).
// Source of truth: `docs/profile-schema.md` (Section 2.6) and ADR-0003.

/// Axis configuration for the `X`/`Y` puck pair and the independent `Rz` twist axis.
///
/// JSON: `{ "xy": PuckXYBinding, "rz": TwistBinding }`.
public struct AxisConfig: Codable, Hashable, Sendable {
    public var xy: PuckXYBinding
    public var rz: TwistBinding

    public init(xy: PuckXYBinding = .disabled, rz: TwistBinding = .disabled) {
        self.xy = xy
        self.rz = rz
    }

    /// Both axes disabled.
    public static let disabled = AxisConfig()

    /// Validates both bindings.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        try xy.validate(at: path.appending("xy"))
        try rz.validate(at: path.appending("rz"))
    }
}

/// Binding of the `X`/`Y` puck pair.
///
/// Sign convention (verified in Stage 2): left = `X < 0`, right = `X > 0`, forward = `Y < 0`, back = `Y > 0`.
/// JSON: discriminated union with a flat `"type"` field.
public enum PuckXYBinding: Codable, Hashable, Sendable {
    case disabled
    /// Triggers an action per direction when deflection crosses the engage threshold.
    case discreteDirections(left: Action?, right: Action?, forward: Action?, back: Action?)
    /// Maps deflection outside the deadzone to smooth 2D scrolling.
    case continuousScroll(speed: Double, invertX: Bool, invertY: Bool, curve: ResponseCurve)
    /// Maps deflection to relative cursor movement, optionally holding `holdMouseButton` while deflected.
    case continuousMouse(
        speed: Double, invertX: Bool, invertY: Bool, curve: ResponseCurve, holdMouseButton: MouseButton?)

    /// The JSON `"type"` discriminator.
    public var typeName: String {
        switch self {
        case .disabled: return "disabled"
        case .discreteDirections: return "discreteDirections"
        case .continuousScroll: return "continuousScroll"
        case .continuousMouse: return "continuousMouse"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, left, right, forward, back, speed, invertX, invertY, curve, holdMouseButton
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "disabled":
            self = .disabled
        case "discreteDirections":
            self = .discreteDirections(
                left: try container.decodeIfPresent(Action.self, forKey: .left),
                right: try container.decodeIfPresent(Action.self, forKey: .right),
                forward: try container.decodeIfPresent(Action.self, forKey: .forward),
                back: try container.decodeIfPresent(Action.self, forKey: .back)
            )
        case "continuousScroll":
            self = .continuousScroll(
                speed: try container.decode(Double.self, forKey: .speed),
                invertX: try container.decode(Bool.self, forKey: .invertX),
                invertY: try container.decode(Bool.self, forKey: .invertY),
                curve: try container.decode(ResponseCurve.self, forKey: .curve)
            )
        case "continuousMouse":
            self = .continuousMouse(
                speed: try container.decode(Double.self, forKey: .speed),
                invertX: try container.decode(Bool.self, forKey: .invertX),
                invertY: try container.decode(Bool.self, forKey: .invertY),
                curve: try container.decode(ResponseCurve.self, forKey: .curve),
                holdMouseButton: try container.decodeIfPresent(MouseButton.self, forKey: .holdMouseButton)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown X/Y binding type \"\(type)\"."
            )
        }
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeName, forKey: .type)
        switch self {
        case .disabled:
            break
        case let .discreteDirections(left, right, forward, back):
            try container.encode(left, forKey: .left)
            try container.encode(right, forKey: .right)
            try container.encode(forward, forKey: .forward)
            try container.encode(back, forKey: .back)
        case let .continuousScroll(speed, invertX, invertY, curve):
            try container.encode(speed, forKey: .speed)
            try container.encode(invertX, forKey: .invertX)
            try container.encode(invertY, forKey: .invertY)
            try container.encode(curve, forKey: .curve)
        case let .continuousMouse(speed, invertX, invertY, curve, holdMouseButton):
            try container.encode(speed, forKey: .speed)
            try container.encode(invertX, forKey: .invertX)
            try container.encode(invertY, forKey: .invertY)
            try container.encode(curve, forKey: .curve)
            try container.encode(holdMouseButton, forKey: .holdMouseButton)
        }
    }

    /// Validates continuous speeds (finite, `> 0`) and nested direction actions.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        switch self {
        case .disabled:
            break
        case let .discreteDirections(left, right, forward, back):
            try left?.validate(at: path.appending("left"))
            try right?.validate(at: path.appending("right"))
            try forward?.validate(at: path.appending("forward"))
            try back?.validate(at: path.appending("back"))
        case let .continuousScroll(speed, _, _, _), let .continuousMouse(speed, _, _, _, _):
            try Validate.positiveFinite(speed, path.appending("speed"))
        }
    }
}

/// Scroll direction driven by the `Rz` twist axis in continuous mode.
public enum ScrollAxis: String, CaseIterable, Codable, Hashable, Sendable {
    case vertical
    case horizontal
}

/// Binding of the `Rz` twist axis.
///
/// Sign convention (verified in Stage 2): counter-clockwise = `Rz < 0`, clockwise = `Rz > 0`.
/// JSON: discriminated union with a flat `"type"` field.
public enum TwistBinding: Codable, Hashable, Sendable {
    case disabled
    /// Triggers an action per twist direction when deflection crosses the engage threshold.
    case discreteDirections(counterClockwise: Action?, clockwise: Action?)
    /// Maps twist outside the deadzone to smooth scrolling along `axis`.
    case continuousScroll(axis: ScrollAxis, speed: Double, invert: Bool, curve: ResponseCurve)

    /// The JSON `"type"` discriminator.
    public var typeName: String {
        switch self {
        case .disabled: return "disabled"
        case .discreteDirections: return "discreteDirections"
        case .continuousScroll: return "continuousScroll"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, counterClockwise, clockwise, axis, speed, invert, curve
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "disabled":
            self = .disabled
        case "discreteDirections":
            self = .discreteDirections(
                counterClockwise: try container.decodeIfPresent(Action.self, forKey: .counterClockwise),
                clockwise: try container.decodeIfPresent(Action.self, forKey: .clockwise)
            )
        case "continuousScroll":
            self = .continuousScroll(
                axis: try container.decode(ScrollAxis.self, forKey: .axis),
                speed: try container.decode(Double.self, forKey: .speed),
                invert: try container.decode(Bool.self, forKey: .invert),
                curve: try container.decode(ResponseCurve.self, forKey: .curve)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown Rz binding type \"\(type)\"."
            )
        }
        try validate(at: decoder.validationPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeName, forKey: .type)
        switch self {
        case .disabled:
            break
        case let .discreteDirections(counterClockwise, clockwise):
            try container.encode(counterClockwise, forKey: .counterClockwise)
            try container.encode(clockwise, forKey: .clockwise)
        case let .continuousScroll(axis, speed, invert, curve):
            try container.encode(axis, forKey: .axis)
            try container.encode(speed, forKey: .speed)
            try container.encode(invert, forKey: .invert)
            try container.encode(curve, forKey: .curve)
        }
    }

    /// Validates the continuous speed (finite, `> 0`) and nested direction actions.
    public func validate(at path: ValidationPath = ValidationPath()) throws(ProfileStoreError) {
        switch self {
        case .disabled:
            break
        case let .discreteDirections(counterClockwise, clockwise):
            try counterClockwise?.validate(at: path.appending("counterClockwise"))
            try clockwise?.validate(at: path.appending("clockwise"))
        case let .continuousScroll(_, speed, _, _):
            try Validate.positiveFinite(speed, path.appending("speed"))
        }
    }
}
