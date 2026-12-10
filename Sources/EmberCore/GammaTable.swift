/// One display's colour lookup table. For each channel, entry `i` is the
/// output level (0...1) for input level `i / (count - 1)`. This is the shape
/// `CGGetDisplayTransferByTable` returns and `CGSetDisplayTransferByTable`
/// takes.
public struct GammaTable: Equatable, Sendable {
    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]

    /// Returns nil unless all three channels are non-empty and the same length.
    public init?(red: [Float], green: [Float], blue: [Float]) {
        guard !red.isEmpty, red.count == green.count, red.count == blue.count else { return nil }
        self.red = red
        self.green = green
        self.blue = blue
    }

    public var count: Int { red.count }

    /// The table with each channel scaled by the tint's multiplier. Starting
    /// from the display's own table keeps any calibration in the red channel.
    public func tinted(by tint: Tint) -> GammaTable {
        func scale(_ channel: [Float], _ multiplier: Float) -> [Float] {
            channel.map { min(max($0 * multiplier, 0), 1) }
        }
        // Lengths are unchanged, so the failable init cannot fail here.
        return GammaTable(
            red: scale(red, tint.red),
            green: scale(green, tint.green),
            blue: scale(blue, tint.blue)
        )!
    }

    /// True when both tables have the same length and every entry in every
    /// channel is within `tolerance`. Comparing all three channels matters:
    /// a reset that restores only green and blue would otherwise go unnoticed.
    public func matches(_ other: GammaTable, tolerance: Float = 0.001) -> Bool {
        guard count == other.count else { return false }
        func same(_ a: [Float], _ b: [Float]) -> Bool {
            zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
        }
        return same(red, other.red) && same(green, other.green) && same(blue, other.blue)
    }

    /// The table with every entry in every channel multiplied by `level`
    /// (clamped to 0...1). This is how a brightness app dims a display it
    /// can't reach over DDC.
    public func scaled(by level: Float) -> GammaTable {
        tinted(by: Tint(red: level, green: level, blue: level))
    }

    /// If `other` is this table with every entry in every channel multiplied
    /// by one factor in 0...1, returns that factor; otherwise nil.
    public func scale(of other: GammaTable, tolerance: Float = 0.004) -> Float? {
        guard count == other.count else { return nil }
        let pairs = [(red, other.red), (green, other.green), (blue, other.blue)]
        var dot: Float = 0
        var norm: Float = 0
        for (mine, theirs) in pairs {
            for (a, b) in zip(mine, theirs) {
                dot += a * b
                norm += a * a
            }
        }
        guard norm > 0 else { return nil }
        let factor = dot / norm
        guard factor >= -tolerance, factor <= 1 + tolerance else { return nil }
        let level = min(max(factor, 0), 1)
        for (mine, theirs) in pairs where !zip(mine, theirs).allSatisfy({ abs($0 * level - $1) <= tolerance }) {
            return nil
        }
        return level
    }

    /// The brightness another app has set on this display (`self` is its
    /// baseline), when `shown` is the baseline or Ember's `tint` of it
    /// multiplied by a single factor. Returns nil when `shown` is some
    /// other table, and for near-black tables, which a display can report
    /// for a moment during sleep or wake.
    public func dimLevel(of shown: GammaTable, tint: Tint?) -> Float? {
        let level = tint.flatMap { tinted(by: $0).scale(of: shown) } ?? scale(of: shown)
        guard let level, level >= Self.minimumDimLevel else { return nil }
        return level
    }

    /// Below this, a scaled table is treated as a glitch, not a brightness.
    public static let minimumDimLevel: Float = 0.02

    /// A straight-line table, which is what a Mac without a custom profile
    /// reports. Used by tests.
    static func linear(count: Int) -> GammaTable {
        let ramp = (0..<count).map { Float($0) / Float(max(count - 1, 1)) }
        return GammaTable(red: ramp, green: ramp, blue: ramp)!
    }
}
