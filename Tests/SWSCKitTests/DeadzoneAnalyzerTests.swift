import Testing

@testable import SWSCKit

@Suite("DeadzoneAnalyzer")
struct DeadzoneAnalyzerTests {
    @Test func emptyAnalyzerHasNoSummary() {
        let analyzer = DeadzoneAnalyzer()
        #expect(analyzer.sampleCount == 0)
        #expect(analyzer.summary() == nil)
    }

    @Test func noiseAroundZero() throws {
        var analyzer = DeadzoneAnalyzer()
        for x: Int16 in [-1, 0, 1, 0] {
            analyzer.add(x: x, y: 0, rz: 0)
        }
        let summary = try #require(analyzer.summary())
        #expect(summary.sampleCount == 4)

        let x = summary.x
        #expect(x.sampleCount == 4)
        #expect(x.min == -1 && x.max == 1)
        #expect(x.mean == 0)
        #expect(x.peakToPeak == 2)
        #expect(x.maxAbsFromZero == 1)
        #expect(x.maxAbsFromMean == 1)
        #expect(x.suggestedDeadzone == 3)  // 1 + max(2, 2)

        // A perfectly still axis still gets the minimum margin.
        let y = summary.y
        #expect(y.min == 0 && y.max == 0 && y.peakToPeak == 0)
        #expect(y.suggestedDeadzone == 2)
        #expect(summary.statistics(for: .rz) == summary.rz)
    }

    @Test func nonZeroRestingOffset() throws {
        var analyzer = DeadzoneAnalyzer()
        for (x, rz): (Int16, Int16) in [(5, -10), (6, -12), (7, -11), (6, -11)] {
            analyzer.add(x: x, y: 3, rz: rz)
        }
        let summary = try #require(analyzer.summary())

        #expect(summary.x.mean == 6)
        #expect(summary.x.peakToPeak == 2)
        #expect(summary.x.maxAbsFromZero == 7)
        #expect(summary.x.maxAbsFromMean == 1)
        #expect(summary.x.suggestedDeadzone == 9)  // 7 + max(2, 2)

        #expect(summary.y.mean == 3)
        #expect(summary.y.suggestedDeadzone == 5)  // 3 + max(2, 0)

        #expect(summary.rz.min == -12 && summary.rz.max == -10)
        #expect(summary.rz.mean == -11)
        #expect(summary.rz.maxAbsFromZero == 12)
        #expect(summary.rz.maxAbsFromMean == 1)
        #expect(summary.rz.suggestedDeadzone == 14)  // 12 + max(2, 2)
    }

    @Test func largeNoiseBandDominatesMargin() throws {
        var analyzer = DeadzoneAnalyzer(minimumMargin: 2)
        for x: Int16 in [-4, 4] {
            analyzer.add(x: x, y: 0, rz: 0)
        }
        let x = try #require(analyzer.summary()).x
        #expect(x.peakToPeak == 8)
        #expect(x.suggestedDeadzone == 12)  // 4 + max(2, 8)
    }

    @Test func suggestionIsClampedToAxisMaximum() throws {
        var analyzer = DeadzoneAnalyzer()
        analyzer.add(x: -512, y: 511, rz: 0)
        analyzer.add(x: 511, y: 511, rz: 0)
        let summary = try #require(analyzer.summary())
        #expect(summary.x.suggestedDeadzone == 511)
        #expect(summary.y.suggestedDeadzone == 511)
    }

    @Test func customAndNegativeMargins() throws {
        var custom = DeadzoneAnalyzer(minimumMargin: 10)
        custom.add(x: 1, y: 0, rz: 0)
        #expect(try #require(custom.summary()).x.suggestedDeadzone == 11)

        var negative = DeadzoneAnalyzer(minimumMargin: -5)
        #expect(negative.minimumMargin == 0)
        negative.add(x: 0, y: 0, rz: 0)
        #expect(try #require(negative.summary()).x.suggestedDeadzone == 0)
    }

    @Test func addsDecodedReports() throws {
        var analyzer = DeadzoneAnalyzer()
        analyzer.add(try InputReport(bytes: InputReportFixture.bytes(x: -3, y: 2, rz: 1)))
        analyzer.add(try InputReport(bytes: InputReportFixture.bytes(x: -1, y: 2, rz: 1)))
        let summary = try #require(analyzer.summary())
        #expect(summary.sampleCount == 2)
        #expect(summary.x.mean == -2)
        #expect(summary.x.maxAbsFromZero == 3)
    }
}
