import Foundation

/// Per-channel multipliers applied to a display's colour table.
public struct Tint: Equatable, Sendable {
    public let red: Float
    public let green: Float
    public let blue: Float

    /// Multipliers are clamped to 0...1; NaN becomes 0.
    public init(red: Float, green: Float, blue: Float) {
        func clamp(_ value: Float) -> Float { value.isNaN ? 0 : min(max(value, 0), 1) }
        self.red = clamp(red)
        self.green = clamp(green)
        self.blue = clamp(blue)
    }

    /// No change: every channel at full strength.
    public static let neutral = Tint(red: 1, green: 1, blue: 1)

    /// Colour steps from normal to pure red, as (amount, green, blue). Red
    /// stays at 1 throughout. The middle steps are Dimit's calibrated warmth
    /// anchors (4000K, 2700K, 1900K and 1000K; MIT, see
    /// THIRD_PARTY_NOTICES.md), spaced evenly along the ramp: normal, warm
    /// white, amber, orange, deep orange, red. `redness(_:)` maps the
    /// slider onto this ramp through a curve.
    private static let rednessSteps: [(amount: Double, green: Double, blue: Double)] = [
        (0.0, 1.000, 1.000),
        (0.2, 0.850, 0.700),
        (0.4, 0.750, 0.500),
        (0.6, 0.585, 0.250),
        (0.8, 0.450, 0.080),
        (1.0, 0.000, 0.000),
    ]

    /// How the slider spreads over the colour steps: `1 - (1 - x)^1.5`.
    /// Along the steps, colours only turn from orange to red after 88%, so
    /// a straight mapping left red the top eighth of the slider. This curve
    /// starts red at about 75% and leaves both ends where they were.
    static let curveExponent = 1.5

    /// The tint for a redness from 0 (normal colours) to 1 (pure red: no
    /// green or blue light at all). Out-of-range and NaN are clamped.
    public static func redness(_ amount: Double) -> Tint {
        let a = amount.isNaN ? 0 : min(max(amount, 0), 1)
        return ramp(1 - pow(1 - a, curveExponent))
    }

    /// The colour at a position along `rednessSteps`, linear between
    /// steps, so green and blue only ever fall as the position rises.
    static func ramp(_ position: Double) -> Tint {
        let a = position.isNaN ? 0 : min(max(position, 0), 1)
        let steps = rednessSteps
        var upper = 1
        while upper < steps.count - 1 && steps[upper].amount < a { upper += 1 }
        let lo = steps[upper - 1]
        let hi = steps[upper]
        let t = (a - lo.amount) / (hi.amount - lo.amount)
        return Tint(
            red: 1,
            green: Float(lo.green + (hi.green - lo.green) * t),
            blue: Float(lo.blue + (hi.blue - lo.blue) * t)
        )
    }

    /// Straight-line blend: 0 gives `self`, 1 gives `other`.
    public func blended(with other: Tint, by fraction: Double) -> Tint {
        let f = Float(min(max(fraction, 0), 1))
        return Tint(
            red: red + (other.red - red) * f,
            green: green + (other.green - green) * f,
            blue: blue + (other.blue - blue) * f
        )
    }
}

/// Timing curve for fades.
public enum Easing {
    /// Slow start, slow end (smoothstep). Maps 0 to 0 and 1 to 1.
    public static func easeInOut(_ progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        return p * p * (3 - 2 * p)
    }
}
