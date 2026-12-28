import Foundation

/// The right edge's slide, frame by frame (made-up frames: nothing's read off a trackpad, nor is the
/// light changed).
@MainActor
enum TrackpadEdgesTest {
    /// Each frame: how many fingers, where (with one), and when; everything that came of them.
    static func feed(_ frames: [(Int, Double, Double, Double)], gap: Double = 0.5) -> (events: [EdgeSlide.Event], slide: EdgeSlide) {
        var slide = EdgeSlide(gap: gap)
        var events: [EdgeSlide.Event] = []
        for (touching, x, y, time) in frames { events += slide.frame(touching: touching, x: x, y: y, at: time) }
        return (events, slide)
    }

    /// A tap on the edge at 0 s, up at 0.1 s; the second down at `second`.
    static func tapped(second: Double = 0.25, x: Double = 0.95) -> [(Int, Double, Double, Double)] {
        [(1, 0.95, 0.4, 0), (1, 0.951, 0.401, 0.05), (0, 0, 0, 0.1), (1, x, 0.4, second)]
    }

    static func run() {
        let check = Harness.check

        let up = feed(tapped() + [(1, 0.95, 0.43, 0.3), (1, 0.95, 0.5, 0.35), (1, 0.95, 0.3, 0.4)])
        check(up.events == [.began, .step(2), .step(-4)], "tap, then the second slides: begun, two up, then four down: \(up.events)")
        check(up.slide.isSliding, "still sliding while the finger's down")

        let plain = feed([(1, 0.95, 0.4, 0), (1, 0.95, 0.5, 0.1), (1, 0.95, 0.7, 0.2)])
        check(plain.events.isEmpty && !plain.slide.isSliding, "a slide on the edge with no tap first: nothing")

        let late = feed(tapped(second: 0.8) + [(1, 0.95, 0.5, 0.85), (1, 0.95, 0.6, 0.9)])
        check(late.events.isEmpty, "the second too long after the tap: nothing")
        let justPast = feed(tapped(second: 0.65) + [(1, 0.95, 0.5, 0.7)], gap: 0.5)
        check(justPast.events.isEmpty, "0.55 s after the tap lifted, past the 0.5 s gap: nothing")
        let inTime = feed([(1, 0.95, 0.4, 0), (0, 0, 0, 0.1), (1, 0.95, 0.4, 0.55), (1, 0.95, 0.5, 0.6)], gap: 0.5)
        check(inTime.events == [.began, .step(2)], "0.45 s after the tap lifted: in time: \(inTime.events)")

        let offEdge = feed([(1, 0.5, 0.4, 0), (0, 0, 0, 0.1), (1, 0.95, 0.4, 0.25), (1, 0.95, 0.5, 0.3)])
        check(offEdge.events.isEmpty, "the tap off the edge: nothing")
        let secondOff = feed(tapped(x: 0.6) + [(1, 0.6, 0.5, 0.3)])
        check(secondOff.events.isEmpty, "the second off the edge: nothing")

        let held = feed([(1, 0.95, 0.4, 0), (1, 0.95, 0.4, 0.5), (0, 0, 0, 0.55), (1, 0.95, 0.4, 0.6), (1, 0.95, 0.5, 0.65)])
        check(held.events.isEmpty, "a first touch held too long isn't a tap: nothing")
        let wandered = feed([(1, 0.95, 0.4, 0), (1, 0.95, 0.45, 0.05), (0, 0, 0, 0.1), (1, 0.95, 0.4, 0.2), (1, 0.95, 0.5, 0.25)])
        check(wandered.events.isEmpty, "a first touch that moved isn't a tap: nothing")
        let sideways = feed(tapped() + [(1, 0.92, 0.41, 0.3), (1, 0.85, 0.42, 0.35), (1, 0.85, 0.6, 0.4)])
        check(sideways.events.isEmpty, "the second moving across, not up or down: nothing")

        let two = feed(tapped() + [(1, 0.95, 0.5, 0.3), (2, 0.9, 0.5, 0.35), (1, 0.95, 0.8, 0.4)])
        check(two.events == [.began, .step(2)] && !two.slide.isSliding, "a second finger ends it, and nothing more till they're all up: \(two.events)")
        let twoAfter = feed(tapped() + [(1, 0.95, 0.5, 0.3), (2, 0.9, 0.5, 0.35), (0, 0, 0, 0.4), (1, 0.95, 0.4, 0.45), (1, 0.95, 0.6, 0.5)])
        check(twoAfter.events == [.began, .step(2)], "and after they're up, a slide needs its tap again: \(twoAfter.events)")

        let dropped = feed(tapped() + [(1, 0.95, 0.5, 0.3), (0, 0, 0, 0.32), (1, 0.95, 0.52, 0.36), (1, 0.95, 0.62, 0.4)])
        check(dropped.events == [.began, .step(2), .step(2)] && dropped.slide.isSliding,
              "a finger lost for a frame: the slide goes on, from where it came back: \(dropped.events)")
        let gone = feed(tapped() + [(1, 0.95, 0.5, 0.3), (0, 0, 0, 0.32), (1, 0.95, 0.52, 0.6), (1, 0.95, 0.7, 0.65)])
        check(gone.events == [.began, .step(2)] && !gone.slide.isSliding, "lost longer than its grace: over: \(gone.events)")
        let lifted = feed(tapped() + [(1, 0.95, 0.5, 0.3), (0, 0, 0, 0.32), (0, 0, 0, 0.6)])
        check(!lifted.slide.isSliding, "lifted, and frames go on with none: over")

        check(TrackpadEdges.next(15, 3) == 16 && TrackpadEdges.next(1, -4) == 0 && TrackpadEdges.next(8, 2) == 10,
              "the light's steps kept to its range")
    }
}
