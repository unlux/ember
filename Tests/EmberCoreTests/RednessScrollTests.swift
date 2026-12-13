import Testing

@testable import EmberCore

@Suite struct RednessScrollTests {
    @Test func wheelNotchIsOneStepWhateverItsLineCount() {
        #expect(RednessScroll.change(deltaY: 1, precise: false, inverted: false) == RednessScroll.notchStep)
        #expect(RednessScroll.change(deltaY: 7, precise: false, inverted: false) == RednessScroll.notchStep)
        #expect(RednessScroll.change(deltaY: -3, precise: false, inverted: false) == -RednessScroll.notchStep)
    }

    @Test func trackpadSwipeScalesWithDistance() {
        let full = RednessScroll.swipeForFullRange
        #expect(RednessScroll.change(deltaY: full, precise: true, inverted: false) == 1)
        #expect(RednessScroll.change(deltaY: -full / 4, precise: true, inverted: false) == -0.25)
    }

    @Test func naturalScrollingStillMeansUpIsMoreRed() {
        // With natural scrolling, pushing up reports a negative delta.
        #expect(RednessScroll.change(deltaY: -1, precise: false, inverted: true) == RednessScroll.notchStep)
        #expect(RednessScroll.change(deltaY: 50, precise: true, inverted: true) < 0)
    }

    @Test func noMovementOrBadInputChangesNothing() {
        #expect(RednessScroll.change(deltaY: 0, precise: true, inverted: false) == 0)
        #expect(RednessScroll.change(deltaY: .nan, precise: false, inverted: false) == 0)
        #expect(RednessScroll.change(deltaY: .infinity, precise: true, inverted: true) == 0)
    }
}
