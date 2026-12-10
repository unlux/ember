import Foundation
import Testing

@testable import EmberCore

@Suite struct GammaTableTests {
    @Test func fullRednessKeepsRedAndRemovesGreenAndBlue() {
        let linear = GammaTable.linear(count: 256)
        let red = linear.tinted(by: .redness(1))
        #expect(red.red == linear.red)
        #expect(red.green.allSatisfy { $0 == 0 })
        #expect(red.blue.allSatisfy { $0 == 0 })
        #expect(red.count == 256)
    }

    @Test func tintStartsFromTheDisplaysOwnCurve() throws {
        // A calibrated display's curve is not a straight line.
        let curve: [Float] = (0..<64).map { pow(Float($0) / 63, 2.2) }
        let calibrated = try #require(GammaTable(red: curve, green: curve, blue: curve))
        #expect(calibrated.tinted(by: .redness(1)).red == curve)
    }

    @Test func tintedValuesStayInRange() throws {
        let table = try #require(GammaTable(red: [-0.5, 0.5, 1.5], green: [0, 1, 2], blue: [0, 1, 1]))
        let tinted = table.tinted(by: Tint(red: 1, green: 0.5, blue: 1))
        #expect(tinted.red == [0, 0.5, 1])
        #expect(tinted.green == [0, 0.5, 1])
    }

    @Test func mismatchedChannelLengthsAreRejected() {
        #expect(GammaTable(red: [0, 1], green: [0], blue: [0, 1]) == nil)
        #expect(GammaTable(red: [], green: [], blue: []) == nil)
    }

    @Test func tablesWithinToleranceMatch() throws {
        let a = GammaTable.linear(count: 8)
        let b = try #require(GammaTable(red: a.red.map { $0 + 0.0005 }, green: a.green, blue: a.blue))
        #expect(a.matches(b))
    }

    @Test(arguments: ["red", "green", "blue"])
    func aChangeInAnyChannelIsAMismatch(channel: String) throws {
        let a = GammaTable.linear(count: 8)
        func bumped(_ c: [Float], _ name: String) -> [Float] {
            name == channel ? c.enumerated().map { $0.offset == 7 ? $0.element - 0.01 : $0.element } : c
        }
        let b = try #require(
            GammaTable(red: bumped(a.red, "red"), green: bumped(a.green, "green"), blue: bumped(a.blue, "blue")))
        #expect(!a.matches(b))
    }

    @Test func differentLengthsNeverMatch() {
        #expect(!GammaTable.linear(count: 8).matches(GammaTable.linear(count: 9)))
    }

    // A brightness app dimming a monitor without DDC writes the table scaled
    // by its level. Ember has to recognise that and keep red at that level.

    @Test func scaleFindsAUniformDim() throws {
        let curve: [Float] = (0..<256).map { pow(Float($0) / 255, 2.2) }
        let baseline = try #require(GammaTable(red: curve, green: curve, blue: curve))
        let level = try #require(baseline.scale(of: baseline.scaled(by: 0.4375)))
        #expect(abs(level - 0.4375) < 0.0001)
    }

    @Test func scaleOfTheSameTableIsFull() {
        let baseline = GammaTable.linear(count: 256)
        #expect(baseline.scale(of: baseline) == 1)
    }

    @Test func scaleRejectsAChangeThatIsNotUniform() throws {
        let baseline = GammaTable.linear(count: 256)
        let warmer = baseline.tinted(by: Tint(red: 1, green: 0.8, blue: 0.5))
        #expect(baseline.scale(of: warmer) == nil)
        // Ember's own red is not a dim of the normal table.
        #expect(baseline.scale(of: baseline.tinted(by: .redness(1))) == nil)
    }

    @Test func scaleRejectsBrighterTablesAndOtherLengths() throws {
        let half = GammaTable.linear(count: 8).scaled(by: 0.5)
        #expect(half.scale(of: GammaTable.linear(count: 8)) == nil)
        #expect(GammaTable.linear(count: 8).scale(of: GammaTable.linear(count: 9)) == nil)
    }

    @Test(arguments: [0.25, 0.5, 0.9375])
    func dimLevelReadsAnotherAppsDimOfTheRedTable(level: Double) throws {
        let baseline = GammaTable.linear(count: 256)
        let dimmedRed = baseline.tinted(by: .redness(1)).scaled(by: Float(level))
        let found = try #require(baseline.dimLevel(of: dimmedRed, tint: .redness(1)))
        #expect(abs(found - Float(level)) < 0.0001)
    }

    @Test func dimLevelReadsADimOfTheNormalTableWhileRedIsOn() throws {
        // The app scales its own copy of the normal table, wiping the red.
        let baseline = GammaTable.linear(count: 256)
        let found = try #require(baseline.dimLevel(of: baseline.scaled(by: 0.5), tint: .redness(0.7)))
        #expect(abs(found - 0.5) < 0.0001)
    }

    @Test func dimLevelIgnoresUnrelatedTablesAndNearBlack() {
        let baseline = GammaTable.linear(count: 256)
        let other = baseline.tinted(by: Tint(red: 0.3, green: 1, blue: 1))
        #expect(baseline.dimLevel(of: other, tint: .redness(1)) == nil)
        #expect(baseline.dimLevel(of: baseline.scaled(by: 0), tint: nil) == nil)
    }
}
