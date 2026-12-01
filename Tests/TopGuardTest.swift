import AppKit

/// Where `TopGuard` holds the pointer: only in the strip along the top over the notch's span,
/// down to its margin, across unchanged. (No event's posted or pointer moved.)
@MainActor
enum TopGuardTest {
    static func run() {
        let zone = TopGuard.Zone(minX: 750, maxX: 960, top: 0, display: nil)
        let margin = TopGuard.margin
        Harness.check(TopGuard.held(CGPoint(x: 855, y: 0), in: zone) == CGPoint(x: 855, y: margin), "at the very top over the notch: held down to the margin")
        Harness.check(TopGuard.held(CGPoint(x: 800, y: margin - 1), in: zone) == CGPoint(x: 800, y: margin), "a little under the top still is (macOS reacts within the top few pixels)")
        Harness.check(TopGuard.held(CGPoint(x: 855, y: margin), in: zone) == nil, "at the margin, or under it, left be")
        Harness.check(TopGuard.held(CGPoint(x: 700, y: 0), in: zone) == nil && TopGuard.held(CGPoint(x: 1000, y: 0), in: zone) == nil,
                      "beside the notch, where the bar's menus are, left be")
        let lower = TopGuard.Zone(minX: 750, maxX: 960, top: 300, display: nil)
        Harness.check(TopGuard.held(CGPoint(x: 855, y: 301), in: lower) == CGPoint(x: 855, y: 300 + margin), "on a screen under the main one, from its own top")
        Harness.check(margin < 16, "still in the notch's top half (which opens it)")
    }
}
