/// Scrolling over the menu-bar icon changes the redness, like a dimmer
/// knob: up for more red, down for less.
public enum RednessScroll {
    /// One mouse-wheel notch moves the redness this much.
    public static let notchStep = 0.05
    /// Smooth scrolling this many points long moves the redness from 0 to 1.
    /// Smooth-scrolling apps such as Mac Mouse Fix send one wheel notch as
    /// a burst of 300 to 700 points (measured 2026-12-13), so a notch moves
    /// about 10%; a long trackpad swipe moves about 25%.
    public static let swipeForFullRange = 4000.0

    /// The redness change for one scroll event, positive for more red.
    ///
    /// - Parameters:
    ///   - deltaY: AppKit's `scrollingDeltaY`.
    ///   - precise: `hasPreciseScrollingDeltas`: true for trackpads, Magic
    ///     Mice and smooth-scrolling apps (`deltaY` in points), false for
    ///     plain wheels (in lines).
    ///   - inverted: `isDirectionInvertedFromDevice`, true with natural
    ///     scrolling. Undone here, so pushing up always adds red.
    public static func change(deltaY: Double, precise: Bool, inverted: Bool) -> Double {
        guard deltaY.isFinite, deltaY != 0 else { return 0 }
        let up = inverted ? -deltaY : deltaY
        // A wheel's line count grows with spin speed; a fixed step per
        // event keeps one notch at one step.
        if !precise { return up > 0 ? notchStep : -notchStep }
        return up / swipeForFullRange
    }
}
