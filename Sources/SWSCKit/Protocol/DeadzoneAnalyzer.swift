/// Pure, streaming accumulator of resting-puck samples that derives per-axis statistics
/// and a suggested deadzone for `X`, `Y` and `Rz`.
///
/// Samples are not stored; only count, min, max and sum are kept per axis.
///
/// ## Suggested deadzone formula
///
/// The deadzone is a radius around the logical center `0`, so it must cover both the
/// resting offset and the sensor noise:
///
/// ```
/// suggestedDeadzone = min(511, maxAbsFromZero + max(minimumMargin, peakToPeak))
/// ```
///
/// - `maxAbsFromZero` covers the worst resting position observed (offset plus noise).
/// - Adding `peakToPeak` again leaves headroom for noise excursions up to twice the observed band.
/// - `minimumMargin` (default `2`) keeps a small deadzone even for a perfectly still sensor.
/// - The result is clamped to `511`, the largest positive axis value.
///
/// This is a heuristic starting point, not a guarantee; longer sampling gives better estimates.
public struct DeadzoneAnalyzer: Sendable {
    /// The three puck axes.
    public enum Axis: String, CaseIterable, Sendable {
        case x = "X"
        case y = "Y"
        case rz = "Rz"
    }

    /// Statistics for one axis.
    public struct AxisStatistics: Equatable, Sendable {
        public let sampleCount: Int
        public let min: Int
        public let max: Int
        public let mean: Double
        /// `max - min`.
        public let peakToPeak: Int
        /// `max(|min|, |max|)`: worst distance from the logical center `0`.
        public let maxAbsFromZero: Int
        /// `max(max - mean, mean - min)`: worst distance from the observed mean (pure jitter).
        public let maxAbsFromMean: Double
        /// See the type documentation for the formula.
        public let suggestedDeadzone: Int

        public init(
            sampleCount: Int,
            min: Int,
            max: Int,
            mean: Double,
            peakToPeak: Int,
            maxAbsFromZero: Int,
            maxAbsFromMean: Double,
            suggestedDeadzone: Int
        ) {
            self.sampleCount = sampleCount
            self.min = min
            self.max = max
            self.mean = mean
            self.peakToPeak = peakToPeak
            self.maxAbsFromZero = maxAbsFromZero
            self.maxAbsFromMean = maxAbsFromMean
            self.suggestedDeadzone = suggestedDeadzone
        }
    }

    /// Statistics for all three axes.
    public struct Summary: Equatable, Sendable {
        public let sampleCount: Int
        public let x: AxisStatistics
        public let y: AxisStatistics
        public let rz: AxisStatistics

        public func statistics(for axis: Axis) -> AxisStatistics {
            switch axis {
            case .x: return x
            case .y: return y
            case .rz: return rz
            }
        }
    }

    private struct Accumulator: Sendable {
        var count = 0
        var min = Int.max
        var max = Int.min
        var sum = 0

        mutating func add(_ value: Int) {
            count += 1
            min = Swift.min(min, value)
            max = Swift.max(max, value)
            sum += value
        }

        func statistics(minimumMargin: Int) -> AxisStatistics {
            let mean = Double(sum) / Double(count)
            let peakToPeak = max - min
            let maxAbsFromZero = Swift.max(abs(min), abs(max))
            return AxisStatistics(
                sampleCount: count,
                min: min,
                max: max,
                mean: mean,
                peakToPeak: peakToPeak,
                maxAbsFromZero: maxAbsFromZero,
                maxAbsFromMean: Swift.max(Double(max) - mean, mean - Double(min)),
                suggestedDeadzone: DeadzoneAnalyzer.suggestedDeadzone(
                    maxAbsFromZero: maxAbsFromZero,
                    peakToPeak: peakToPeak,
                    minimumMargin: minimumMargin
                )
            )
        }
    }

    /// Minimum extra margin added on top of the worst observed resting value.
    public let minimumMargin: Int
    private var x = Accumulator()
    private var y = Accumulator()
    private var rz = Accumulator()

    /// Number of samples added so far.
    public var sampleCount: Int { x.count }

    /// - Parameter minimumMargin: Minimum headroom (in axis units) added to the worst resting value.
    ///   Negative values are treated as `0`.
    public init(minimumMargin: Int = 2) {
        self.minimumMargin = Swift.max(0, minimumMargin)
    }

    /// Adds one sample.
    public mutating func add(x: Int16, y: Int16, rz: Int16) {
        self.x.add(Int(x))
        self.y.add(Int(y))
        self.rz.add(Int(rz))
    }

    /// Adds the axes of a decoded Input Report.
    public mutating func add(_ report: InputReport) {
        add(x: report.x, y: report.y, rz: report.rz)
    }

    /// Statistics for all axes, or `nil` when no samples were added.
    public func summary() -> Summary? {
        guard sampleCount > 0 else { return nil }
        return Summary(
            sampleCount: sampleCount,
            x: x.statistics(minimumMargin: minimumMargin),
            y: y.statistics(minimumMargin: minimumMargin),
            rz: rz.statistics(minimumMargin: minimumMargin)
        )
    }

    /// The suggested deadzone formula (see the type documentation).
    public static func suggestedDeadzone(maxAbsFromZero: Int, peakToPeak: Int, minimumMargin: Int) -> Int {
        let raw = maxAbsFromZero + Swift.max(minimumMargin, peakToPeak)
        return Swift.min(Int(HardwareConstants.axisRange.upperBound), raw)
    }
}
