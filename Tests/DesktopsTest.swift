import AppKit
import SwiftUI

/// Four fingers up: the recognizer on made-up frames (up, down, across, a fifth finger, a sloppy
/// lift, three fingers left alone), which apps are on
/// which Space, the arrows and renaming, the Spaces listed in order, Mission Control's shortcuts read; and
/// pictures of the list in both looks, of made-up desktops, and of the Find My and Maps glyphs.
/// Nothing of the user's screen, and nothing posted or changed.
@MainActor
enum DesktopsTest {
    static let fingers = SwipeRecognizer.fingers

    /// A swipe: `frames` of four fingers from y `from` to `to` (x drifting by `across`), then lifted.
    static func swipe(_ r: inout SwipeRecognizer, from: Double, to: Double, across: Double = 0, frames: Int = 20,
                      lift: [Int] = [3, 0], touching: Int = fingers) -> [DesktopSwipe] {
        var out: [DesktopSwipe] = []
        for step in 0...frames {
            let t = Double(step) / Double(frames)
            out += r.frame(touching: touching, x: 0.5 + across * t, y: from + (to - from) * t, at: Double(step) * 0.01)
        }
        for (offset, count) in lift.enumerated() {
            out += r.frame(touching: count, x: 0.5, y: to, at: Double(frames + offset + 1) * 0.01)
        }
        return out
    }

    /// Groups: the list's lines, where a desktop let go lands, folding, picking, renaming, and
    /// how they're kept (in a scratch domain of the defaults, never Oyl's own).
    static func groups() {
        let check = Harness.check
        typealias Desk = DesktopsModel.Desk
        func desk(_ n: Int, _ group: String? = nil, current: Bool = false) -> Desk {
            Desk(id: "s\(n)", name: "desktop \(n)", standard: "desktop \(n)", isFullscreen: false, isCurrent: current, group: group)
        }
        func ids(_ items: [DesktopsModel.Item]) -> [String] { items.map(\.id) }
        let school = DesktopsModel.Group(id: "school", name: "school", folded: false)
        let play = DesktopsModel.Group(id: "play", name: "play", folded: true)
        let desks = [desk(1), desk(2, "school"), desk(3), desk(4, "school", current: true), desk(5, "play"), desk(6, "gone")]

        // The lines: a group where its first desktop comes, all of it together; folded, just its heading.
        var items = DesktopsModel.arrange(desks, groups: [school, play])
        check(ids(items) == ["s1", "group:school", "s2", "s4", "s3", "group:play", "s6"],
              "a group's together under its heading, where its first one comes; folded, the heading alone: \(ids(items))")
        if case .heading(_, let members) = items[5] { check(members.map(\.id) == ["s5"], "a folded heading still knows its desktops") }
        check(items.contains(.desk(desks[5], grouped: false)), "in a group that isn't there any more: on its own")
        check(DesktopsModel.arrange(desks, groups: []).map(\.id) == desks.map(\.id), "no groups: the Spaces' own order")

        // Where it's let go.
        let height: CGFloat = 30, width: CGFloat = 368
        func at(_ index: Int, x: CGFloat = 100) -> CGPoint { CGPoint(x: x, y: (CGFloat(index) + 0.5) * height) }
        func drop(_ d: Desk, _ point: CGPoint) -> DesktopsModel.Regroup? {
            DesktopsModel.drop(d, at: point, items: items, rowHeight: height, width: width)
        }
        check(drop(desks[0], at(4)) == .with(desk: "s1", other: "s3"), "on one on its own: a new group of the two")
        check(drop(desks[0], at(1)) == .into(desk: "s1", group: "school"), "on a heading: into its group")
        check(drop(desks[0], at(3)) == .into(desk: "s1", group: "school"), "on a desktop in a group: into it too")
        check(drop(desks[2], at(5)) == .into(desk: "s3", group: "play"), "onto a folded heading: into it")
        check(drop(desks[0], at(0)) == nil, "on itself: nothing")
        check(drop(desks[1], at(3)) == nil && drop(desks[1], at(1)) == nil, "where it already is: nothing")
        check(drop(desks[1], at(20)) == .out(desk: "s2"), "off the end of the list: out of its group")
        check(drop(desks[1], at(2, x: width + 80)) == .out(desk: "s2"), "off to the side: out of it too")
        check(drop(desks[0], at(20)) == nil, "one on its own let go off the list: nothing")
        check(drop(desks[1], at(6)) == .with(desk: "s2", other: "s6"), "on one on its own, from a group: a new group of the two")
        // Between lines, as if put in another place. Lines: s1, group:school, s2, s4, s3, group:play, s6.
        func between(_ gap: Int) -> CGPoint { CGPoint(x: 100, y: CGFloat(gap) * height + 2) }
        check(drop(desks[1], between(4)) == .out(desk: "s2"), "out past its group's last: out of it")
        check(drop(desks[1], between(0)) == .out(desk: "s2"), "over the first line: out of it")
        check(drop(desks[1], CGPoint(x: 100, y: 7 * height + 4)) == .out(desk: "s2"), "under the last: out of it")
        check(drop(desks[1], between(2)) == nil && drop(desks[1], between(3)) == nil, "between its own group's: where it is")
        check(drop(desks[0], between(3)) == .into(desk: "s1", group: "school"), "between another group's: into it")
        check(drop(desks[0], between(5)) == nil, "one on its own, between lines outside any group: where it is")
        check(DesktopsModel.gap(at: at(3), items: items, rowHeight: height) == nil, "on a line's middle: no gap (on it)")

        // The model: picking over headings, folding, the hints, renaming a group.
        let model = DesktopsModel()
        model.size = CGSize(width: 1512, height: 982)
        model.groups = [school, play]
        model.desks = desks
        model.select(by: 1)
        check(model.selected == "s4", "the arrows begin on the one you're on")
        model.select(by: 1)
        check(model.selected == "s3", "and go on past the group's end")
        model.select(by: 1)
        check(model.selected == "group:play", "onto a folded heading")
        var foldedAs: (String, Bool)?
        model.folded = { foldedAs = ($0, $1) }
        model.selected = "s4"
        check(model.selectedGroup?.id == "school", "a desktop in a group picks its group")
        model.fold("school", true)
        check(foldedAs.map { $0.0 == "school" && $0.1 } == true && model.groups[0].folded, "folded, and kept")
        check(model.selected == "group:school", "folded away under the heading, the heading's picked")
        check(ids(model.items) == ["s1", "group:school", "s3", "group:play", "s6"], "folded: \(ids(model.items))")
        let fresh = DesktopsModel()
        fresh.groups = [DesktopsModel.Group(id: "school", name: "school", folded: true)]
        fresh.desks = desks
        fresh.select(by: 1)
        check(fresh.selected == "group:school", "the one you're on folded away: its heading picked first")
        model.fold("school", false)
        check(!model.groups[0].folded && ids(model.items).contains("s4"), "opened out again")
        check(model.rowHeight == model.rowHeight(for: model.items.count), "rows sized for the lines there are")

        let loose = DesktopsModel()
        loose.desks = [desk(1), desk(2)]
        check(loose.dropHint == "drag one onto another, or shift-click two, to group them", "before there are groups: how to group them")
        model.dragging = "s1"
        model.dragAt = at(4)
        check(model.dropTarget == "s3" && model.dropHint == "let go to group it with “desktop 3”", "dragging over one: it's lit, and said")
        model.dragAt = at(1)
        check(model.dropTarget == "group:school" && model.dropHint == "let go to put it in “school”", "over a heading")
        model.dragging = "s2"
        model.dragAt = at(30)
        check(model.dropTarget == nil && model.dropHint == "let go to take it out of “school”", "off the list, from a group")
        model.dragAt = CGPoint(x: 100, y: 4 * height + 2)
        check(model.dropGap == 4 && model.dropping == .out(desk: "s2"), "between lines: the gap's line drawn, and out")
        model.dragAt = CGPoint(x: 100, y: 30 * height)
        var regrouped: DesktopsModel.Regroup?
        model.regroup = { regrouped = $0 }
        model.drop()
        check(regrouped == .out(desk: "s2") && model.dragging == nil && model.dragAt == nil, "let go: done, and dragging no more")
        check(model.dropHint == nil, "with groups, and nothing dragged: nothing said")

        var groupNamed: (String, String)?
        model.renamedGroup = { groupNamed = ($0, $1) }
        model.startRenaming(group: "school")
        check(model.renaming == "group:school" && model.draft == "school", "a group renamed in place")
        model.draft = "   "
        model.finishRenaming(keeping: true)
        check(groupNamed == nil && model.groups[0].name == "school", "nothing typed: its name kept")
        model.startRenaming(group: "school")
        model.draft = "  cs 106b "
        model.finishRenaming(keeping: true)
        check(groupNamed.map { $0 == ("school", "cs 106b") } == true && model.groups[0].name == "cs 106b", "renamed, trimmed")

        // Shift-clicking: from one to another, everything between made a group.
        let shifting = DesktopsModel()
        shifting.size = CGSize(width: 1512, height: 982)
        shifting.groups = [school, play]
        shifting.desks = desks
        // Lines: s1, group:school, s2, s4, s3, group:play (folded: s5), s6.
        check(DesktopsModel.span(from: "s1", to: "s3", in: shifting.items).map(\.id) == ["s1", "s2", "s4", "s3"],
              "everything between, in order (a heading's own once)")
        check(DesktopsModel.span(from: "s6", to: "s3", in: shifting.items).map(\.id) == ["s3", "s5", "s6"],
              "either way round; a folded heading brings its desktops")
        var gathered: DesktopsModel.Regroup?
        shifting.regroup = { gathered = $0 }
        shifting.shiftClicked("s1")
        check(shifting.anchor == "s1" && shifting.selected == "s1" && gathered == nil, "the first shift-click marks where it begins")
        check(shifting.spanned == ["s1"] && shifting.dropHint == "shift-click another to group everything between", "lit, and said what's next")
        shifting.hovered = "s3"
        check(shifting.spanned == ["s1", "group:school", "s2", "s4", "s3"] && shifting.dropHint == "shift-click to group these 4",
              "pointing at another: what'd be grouped lit, and counted")
        shifting.shiftClicked("s3")
        check(gathered == .gather(desks: ["s1", "s2", "s4", "s3"]) && shifting.anchor == nil, "the next makes a group of them all")
        gathered = nil
        shifting.shiftClicked("s2")
        shifting.shiftClicked("s2")
        check(gathered == nil && shifting.anchor == nil, "the same one twice: unmarked, nothing made")
        shifting.shiftClicked("s2")
        shifting.shiftClicked("s4")
        check(gathered == nil, "everything between a group already, just as it is: nothing made")
        shifting.shiftClicked("s2")
        shifting.shiftClicked("group:play")
        check(gathered == .gather(desks: ["s2", "s4", "s3", "s5"]), "to a folded heading: its desktops too")

        // Right-clicked: renamed in place.
        let renamer = DesktopsModel()
        renamer.groups = [school]
        renamer.desks = desks
        check(renamer.renameLine("s3") && renamer.renaming == "s3" && renamer.draft == "desktop 3", "a desktop right-clicked: its name to type over")
        var kept: (String, String)?
        renamer.renamed = { kept = ($0.id, $1) }
        renamer.draft = "notes"
        check(renamer.renameLine("group:school") && renamer.renaming == "group:school" && renamer.draft == "school",
              "a heading right-clicked: its name; the last one's kept")
        check(kept.map { $0 == ("s3", "notes") } == true, "what was typed for the first, kept")
        check(!renamer.renameLine(nil) && !renamer.renameLine("nowhere"), "nothing pointed at: nothing")
        renamer.lineFrames = ["s4": CGRect(x: 100, y: 200, width: 300, height: 30), "s1": CGRect(x: 100, y: 170, width: 300, height: 30),
                              "s9": CGRect(x: 100, y: 400, width: 300, height: 30)]
        check(renamer.line(at: CGPoint(x: 150, y: 215)) == "s4", "a right-click finds its line where it's laid out (the one you're on too)")
        check(renamer.line(at: CGPoint(x: 50, y: 215)) == nil, "off the list: none")
        check(renamer.line(at: CGPoint(x: 150, y: 410)) == nil, "not a line shown now: none")
        renamer.renaming = nil
        renamer.dragging = "s1"
        check(!renamer.renameLine("s2"), "not while dragging")

        // How they're kept.
        let suite = "local.scratch.oyl-desktop-groups"
        func removeFile() { try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(suite).plist") }
        removeFile()
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removeObject(forKey: SpaceGroups.key)
            CFPreferencesAppSynchronize(suite as CFString)
            removeFile()
        }
        let store = SpaceGroups(defaults: defaults)
        func space(_ n: Int, window: Int? = nil) -> CurrentSpace {
            CurrentSpace(key: "space:\(n)", window: window.map { "window:1-\($0)" }, standard: "desktop \(n)", isFullscreen: window != nil, id: n)
        }
        let one = space(1), two = space(2), three = space(3), safari = space(4, window: 40)
        let first = store.make(one, with: two)
        check(store.all.count == 1 && store.all[0].name == "group" && Set(store.all[0].members) == ["space:1", "space:2"], "a new group, called “group”")
        let second = store.make(three, with: safari)
        check(store.all.first { $0.id == second }?.name == "group 2", "the next, “group 2”")
        check(store.all.first { $0.id == second }?.members.contains("window:1-40") == true, "a fullscreen app's kept by its window too")
        let again = space(9, window: 40)
        check(SpaceGroups.group(of: again, in: store.all)?.id == second, "back in fullscreen (a new Space): still in its group")
        store.put(one, in: second)
        check(SpaceGroups.group(of: one, in: store.all)?.id == second, "put in another group")
        check(store.all.first { $0.id == first }?.members == ["space:2"], "and out of the one it was in")
        store.takeOut(two)
        check(store.all.first { $0.id == first } == nil, "a group left with none is gone")
        store.rename(second, to: "  reading  ")
        store.rename(second, to: "   ")
        store.fold(second, true)
        check(store.all.first { $0.id == second }.map { $0.name == "reading" && $0.folded } == true, "renamed (not to nothing), and folded")
        store.ungroup(second)
        check(store.all.isEmpty, "ungrouped: all on their own")
        let many = store.make([one, two, three, safari])
        check(store.all.count == 1 && store.all[0].id == many && store.all[0].members.count == 5, "a group of any number (shift-clicked)")
        store.ungroup(many)
    }

    static func run(render folder: String?) {
        let check = Harness.check

        // The Dock's swipes while the list's up: up and down held back, whole; across let through.
        var gate = DockSwipes.Gate()
        typealias G = DockSwipes.Gate
        func dock(_ motion: Int64, blocking: Bool, phases: [Int64] = [1, 2, 2, 4]) -> [Bool] {
            phases.map { gate.holds(kind: G.dockSwipe, motion: motion, phase: $0, blocking: blocking) }
        }
        check(dock(G.vertical, blocking: true) == [true, true, true, true] && !gate.holding, "three fingers up with the list up: held back, begin to end")
        check(dock(1, blocking: true) == [false, false, false, false], "across with the list up: let through")
        check(dock(G.vertical, blocking: false) == [false, false, false, false], "up with the list away: let through")
        check(dock(G.vertical, blocking: true, phases: [1, 2, 8]) == [true, true, true] && !gate.holding, "one called off: held back, then done")
        // Begun while the list was up, the list put away halfway: still held to its end, then let be.
        _ = gate.holds(kind: G.dockSwipe, motion: G.vertical, phase: 1, blocking: true)
        check(gate.holds(kind: G.dockSwipe, motion: G.vertical, phase: 2, blocking: false) && gate.holding, "a held one stays held as the list goes")
        check(gate.holds(kind: G.dockSwipe, motion: G.vertical, phase: 4, blocking: false) && !gate.holding, "to its end")
        check(dock(G.vertical, blocking: true, phases: [2, 4]) == [false, false], "half a swipe begun before the list came up: let through")
        check(!gate.holds(kind: 8, motion: G.vertical, phase: 1, blocking: true), "not a swipe (a pinch): let through")
        // One whose end went missing: the next decided afresh as it begins.
        _ = gate.holds(kind: G.dockSwipe, motion: G.vertical, phase: 1, blocking: true)
        check(!gate.holds(kind: G.dockSwipe, motion: 1, phase: 1, blocking: true) && !gate.holding, "a lost end: the next swipe decided as it begins")

        // The recognizer.
        check(fingers == 4, "four fingers")
        var r = SwipeRecognizer()
        var events = swipe(&r, from: 0.3, to: 0.3 + SwipeRecognizer.travel * 0.8)
        check(events.first == .began(up: true), "up: begun upward (\(events.first.map { "\($0)" } ?? "nothing"))")
        let moves = events.compactMap { if case .moved(let p) = $0 { return p } else { return nil } }
        check(moves.count > 5 && zip(moves, moves.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 }, "followed, further each frame")
        if case .ended(let p, let speed)? = events.last {
            check(abs(p - 0.8) < 0.05, "ended most of the way (\(p))")
            check(speed > 1, "going quickly up (\(speed))")
        } else {
            check(false, "ended")
        }
        events = swipe(&r, from: 0.6, to: 0.6 - SwipeRecognizer.travel)
        check(events.first == .began(up: false), "down: begun downward")
        if case .ended(let p, _)? = events.last { check(abs(p - 1) < 0.05, "the whole way down (\(p))") } else { check(false, "ended down") }
        events = swipe(&r, from: 0.4, to: 0.42, across: 0.2)
        check(events.isEmpty, "across is the system's, not these (\(events.count))")
        events = swipe(&r, from: 0.4, to: 0.405)
        check(events.isEmpty, "a twitch isn't a swipe")
        events = swipe(&r, from: 0.3, to: 0.3 + SwipeRecognizer.travel, lift: [2, 0], touching: 3)
        check(events.isEmpty, "three fingers up are left alone (Mission Control's): \(events.count)")
        // A fifth finger: called off, and nothing more till they're off.
        var five = SwipeRecognizer()
        events = []
        for step in 0...10 { events += five.frame(touching: fingers, x: 0.5, y: 0.3 + Double(step) * 0.01, at: Double(step) * 0.01) }
        events += five.frame(touching: fingers + 1, x: 0.5, y: 0.41, at: 0.11)
        check(events.last == .cancelled, "a fifth finger calls it off")
        events = []
        for step in 0...10 { events += five.frame(touching: fingers, x: 0.5, y: 0.41 + Double(step) * 0.01, at: 0.12 + Double(step) * 0.01) }
        check(events.isEmpty, "and nothing till they're all off")
        _ = five.frame(touching: 0, x: 0, y: 0, at: 0.3)
        events = swipe(&five, from: 0.3, to: 0.4)
        check(events.first == .began(up: true), "then a new swipe is one")
        // Fingers coming down one at a time: nothing till all four are.
        var landing = SwipeRecognizer()
        events = []
        for (step, count) in [1, 2, 3, 3, 3].enumerated() {
            events += landing.frame(touching: count, x: 0.5, y: 0.3 + Double(step) * 0.02, at: Double(step) * 0.01)
        }
        check(events.isEmpty, "three on the way to four isn't a swipe")
        events = swipe(&landing, from: 0.4, to: 0.5)
        check(events.first == .began(up: true), "four down, then up, is")
        // A sloppy lift: three, four, none: no second swipe.
        var sloppy = SwipeRecognizer()
        events = swipe(&sloppy, from: 0.3, to: 0.45, lift: [3, 4, 4, 4, 0])
        check(events.filter { if case .began = $0 { return true } else { return false } }.count == 1, "a sloppy lift isn't another swipe")
        // Back the way it came before lifting.
        var back = SwipeRecognizer()
        events = []
        for step in 0...10 { events += back.frame(touching: fingers, x: 0.5, y: 0.3 + Double(step) * 0.012, at: Double(step) * 0.01) }
        for step in 0...10 { events += back.frame(touching: fingers, x: 0.5, y: 0.42 - Double(step) * 0.01, at: 0.11 + Double(step) * 0.01) }
        events += back.frame(touching: 0, x: 0, y: 0, at: 0.3)
        if case .ended(_, let speed)? = events.last { check(speed < 0, "coming back as they lifted: going the other way (\(speed))") }
        // Three fingers down (the list put away by them, as by four).
        var three = SwipeRecognizer(fingers: 3)
        events = swipe(&three, from: 0.6, to: 0.6 - SwipeRecognizer.travel, lift: [2, 0], touching: 3)
        check(events.first == .began(up: false), "three down: begun downward")
        if case .ended(let p, _)? = events.last { check(abs(p - 1) < 0.05, "three: the whole way down (\(p))") } else { check(false, "three: ended") }
        events = swipe(&three, from: 0.3, to: 0.3 + SwipeRecognizer.travel, lift: [2, 0], touching: 3)
        check(events.first == .began(up: true), "three up: begun upward (Mission Control's, seen beginning)")
        // Four lifting unevenly, the three left sliding down: not a swipe of three.
        var uneven = SwipeRecognizer(fingers: 3)
        events = []
        for step in 0...10 { events += uneven.frame(touching: 4, x: 0.5, y: 0.3 + Double(step) * 0.015, at: Double(step) * 0.01) }
        for step in 0...10 { events += uneven.frame(touching: 3, x: 0.5, y: 0.45 - Double(step) * 0.01, at: 0.11 + Double(step) * 0.01) }
        events += uneven.frame(touching: 0, x: 0, y: 0, at: 0.3)
        check(events.isEmpty, "three left as four lift aren't a swipe of three (\(events.count))")
        events = swipe(&uneven, from: 0.6, to: 0.5, lift: [2, 0], touching: 3)
        check(events.first == .began(up: false), "then, all off, three down are")
        // Five resting, one lifted: four aren't a swipe till they're all off.
        var resting = SwipeRecognizer()
        events = []
        _ = resting.frame(touching: 5, x: 0.5, y: 0.3, at: 0)
        for step in 0...10 { events += resting.frame(touching: 4, x: 0.5, y: 0.3 + Double(step) * 0.015, at: 0.01 + Double(step) * 0.01) }
        check(events.isEmpty, "five, then four: not a swipe of four")

        // Which apps are on which Space.
        let grouped = SpaceApps.group([
            SpaceApps.Window(pid: 10, spaces: [1]), SpaceApps.Window(pid: 11, spaces: [1]), SpaceApps.Window(pid: 10, spaces: [1]),
            SpaceApps.Window(pid: 12, spaces: [2]), SpaceApps.Window(pid: 13, spaces: [1, 2, 3]), SpaceApps.Window(pid: 14, spaces: []),
        ])
        check(grouped[1] == [10, 11], "each app once, front first: \(grouped[1] ?? [])")
        check(grouped[2] == [12] && grouped[3] == nil, "one on every Space is no one's: \(grouped)")

        // The arrows, and renaming.
        let model = DesktopsModel()
        model.size = CGSize(width: 1512, height: 982)
        model.desks = (0..<5).map { DesktopsModel.Desk(id: "s\($0)", name: "desktop \($0 + 1)", standard: "desktop \($0 + 1)",
                                                       isFullscreen: false, isCurrent: $0 == 1) }
        model.select(by: 1)
        check(model.selected == "s1", "the arrows begin on the one you're on")
        model.select(by: 1)
        model.select(by: 1)
        check(model.selected == "s3", "and go down from there")
        model.select(by: -10)
        check(model.selected == "s0", "not past the top")
        var renamed: (String, String)?
        model.renamed = { desk, name in renamed = (desk.id, name) }
        model.startRenaming(model.desks[2])
        model.draft = "writing"
        model.finishRenaming(keeping: false)
        check(renamed == nil && model.renaming == nil, "Escape: not renamed")
        model.startRenaming(model.desks[2])
        model.draft = "writing"
        model.finishRenaming(keeping: true)
        check(renamed?.0 == "s2" && renamed?.1 == "writing", "Return: renamed")
        check(model.desks[0].namesApps == false, "no apps: nothing to name")
        var named = model.desks[0]
        named.apps = [DesktopsModel.App(id: 1, name: "Notes", icon: nil)]
        check(named.namesApps, "a desktop by its number names its apps")
        named.name = "writing"
        check(!named.namesApps, "named, it doesn't")
        groups()

        // The Spaces, in order.
        let display: [String: Any] = [
            "Current Space": ["ManagedSpaceID": 7, "uuid": "B", "type": 0],
            "Spaces": [["ManagedSpaceID": 1, "uuid": "", "type": 0], ["ManagedSpaceID": 7, "uuid": "B", "type": 0],
                       ["ManagedSpaceID": 9, "uuid": "C", "type": 4, "pid": 42, "fs_wid": 300]],
        ]
        let all = Spaces.all(in: display, boot: 100) { $0 == 42 ? "Safari" : nil }
        check(all.spaces.map(\.standard) == ["desktop 1", "desktop 2", "safari"], "named as the label names them: \(all.spaces.map(\.standard))")
        check(all.current == 1, "the one showing")
        check(all.spaces[2].isFullscreen && all.spaces[2].pid == 42 && all.spaces[0].key == "space:id1", "fullscreen app, and keys")
        check(Spaces.current(in: display, boot: 100, appName: { _ in nil })?.key == "space:B", "the current one as before")

        // Quitting an app from the list.
        check(DesktopsModel.quitSays("Safari", desktops: 1) == "quit Safari" && DesktopsModel.quitSays("Code", desktops: 3) == "quit Code (on 3 desktops)",
              "said: and how many desktops it's on")
        check(!DesktopsModel.canQuit(ProcessInfo.processInfo.processIdentifier, bundle: "local.nott") && !DesktopsModel.canQuit(500, bundle: "com.apple.finder")
              && DesktopsModel.canQuit(500, bundle: "com.apple.Safari"), "never Oyl itself or the Finder")

        // A fullscreen app's name, kept with the app while it's in just one fullscreen Space.
        check(all.spaces[2].app == "app:safari" && all.spaces[0].app == nil, "its only fullscreen Space: the app's")
        let twoChromes: [String: Any] = ["Spaces": [["ManagedSpaceID": 3, "uuid": "D", "type": 4, "pid": 50, "fs_wid": 10],
                                                    ["ManagedSpaceID": 4, "uuid": "E", "type": 4, "pid": 50, "fs_wid": 11]]]
        check(Spaces.all(in: twoChromes, boot: 100) { _ in "Google Chrome" }.spaces.allSatisfy { $0.app == nil }, "two of an app's: neither the app's")
        let suite = "local.scratch.oyl-space-names"
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        let spaceNames = SpaceNames(defaults: scratch)
        spaceNames.rename(all.spaces[2], to: "Reading")
        // Quit and opened again: another window, another Space, another pid.
        let reopened: [String: Any] = ["Spaces": [["ManagedSpaceID": 12, "uuid": "F", "type": 4, "pid": 77, "fs_wid": 900]]]
        let again = Spaces.all(in: reopened, boot: 100) { _ in "Safari" }.spaces[0]
        check(spaceNames.name(of: again) == "Reading", "opened again: its name back (\(spaceNames.name(of: again)))")
        let twice = Spaces.all(in: ["Spaces": (reopened["Spaces"] as! [[String: Any]]) + [["ManagedSpaceID": 13, "uuid": "G", "type": 4, "pid": 77, "fs_wid": 901]]],
                               boot: 100) { _ in "Safari" }.spaces
        check(twice.map { spaceNames.name(of: $0) } == ["safari", "safari"], "two of its windows: neither takes it")
        spaceNames.rename(again, to: "")
        let freshly = Spaces.all(in: ["Spaces": [["ManagedSpaceID": 14, "uuid": "H", "type": 4, "pid": 78, "fs_wid": 902]]], boot: 100) { _ in "Safari" }.spaces[0]
        check(spaceNames.name(of: freshly) == "safari", "its own name put back: opened once more, it's the app's own again")

        // Windows side by side, named: theirs only while they're together.
        let tile = { (window: Int) -> [String: Any] in ["appName": "Code", "fs_wid": window, "TileWindowID": window, "TileRect": ["X": window]] }
        let pair = { (uuid: String, id: Int) -> [String: Any] in
            ["ManagedSpaceID": id, "uuid": uuid, "type": 4, "pid": 60, "fs_wid": 500, "TileLayoutManager": ["TileSpaces": [tile(500), tile(501)]]]
        }
        let split = Spaces.all(in: ["Spaces": [pair("P", 20)]], boot: 100) { _ in "Code" }.spaces[0]
        check(split.together != nil && split.app == nil, "two of one app's side by side: together, and not the app's")
        spaceNames.rename(split, to: "split code")
        check(spaceNames.name(of: split) == "split code", "named together")
        let alone = Spaces.all(in: ["Spaces": [["ManagedSpaceID": 20, "uuid": "P", "type": 4, "pid": 60, "fs_wid": 500]]], boot: 100) { _ in "Code" }.spaces[0]
        check(spaceNames.name(of: alone) == "code", "one of them alone, in that Space and window: its own name (\(spaceNames.name(of: alone)))")
        let reopenedAlone = Spaces.all(in: ["Spaces": [["ManagedSpaceID": 21, "uuid": "Q", "type": 4, "pid": 61, "fs_wid": 600]]], boot: 100) { _ in "Code" }.spaces[0]
        check(spaceNames.name(of: reopenedAlone) == "code", "the app opened again: its own name (\(spaceNames.name(of: reopenedAlone)))")
        let again2 = Spaces.all(in: ["Spaces": [pair("R", 22)]], boot: 100) { _ in "Code" }.spaces[0]
        check(spaceNames.name(of: again2) == "split code", "the same two side by side again: its name back")
        spaceNames.rename(again2, to: "")
        check(spaceNames.name(of: split) == "code", "its own name put back")
        scratch.removePersistentDomain(forName: suite)

        // Mission Control's shortcuts.
        let usual = SpaceKeys.right
        check(SpaceKeys.shortcut("81", in: nil, usual: usual) == usual, "nothing said: the usual")
        check(SpaceKeys.shortcut("81", in: ["81": ["enabled": false]], usual: usual) == nil, "turned off: none")
        let custom = SpaceKeys.shortcut("81", in: ["81": ["enabled": true, "value": ["parameters": [65535, 2, 0x100000], "type": "standard"]]],
                                        usual: usual)
        check(custom == SpaceKeys.Shortcut(key: 2, flags: CGEventFlags(rawValue: 0x100000)), "changed: as it's set")

        // Control once, then pressed again and held: the other look. Not three taps, nor a tap and a slow press.
        let hold = TapWatcher.hold
        var control = ModifierTaps(.control, most: 3)
        _ = control.changed(.control, at: 0); _ = control.changed([], at: 0.1); _ = control.changed(.control, at: 0.3)
        check(!control.heldAfterTap(at: 0.3 + hold - 0.05, for: hold), "pressed again, not held long enough yet: nothing")
        check(control.heldAfterTap(at: 0.3 + hold + 0.01, for: hold), "pressed again and held: the other look")
        check(!control.heldAfterTap(at: 1.5, for: hold) && control.changed([], at: 1.6) == nil && control.count == 0,
              "told once, and letting go isn't a tap")
        var thrice = ModifierTaps(.control, most: 3)
        var said: [Int?] = []
        for (time, down) in [(0.0, true), (0.1, false), (0.25, true), (0.35, false), (0.5, true), (0.6, false)] {
            said.append(thrice.changed(down ? .control : [], at: time))
            check(!thrice.heldAfterTap(at: time + 0.05, for: hold), "three quick taps: never held")
        }
        check(said.last == 3, "three taps: still Oyl off")
        var late = ModifierTaps(.control, most: 3)
        _ = late.changed(.control, at: 0); _ = late.changed([], at: 0.1); _ = late.changed(.control, at: 1.2)
        check(!late.heldAfterTap(at: 2, for: hold), "a tap, then a press long after: not it")
        var withKey = ModifierTaps(.control, most: 3)
        _ = withKey.changed(.control, at: 0); _ = withKey.changed([], at: 0.1); _ = withKey.changed(.control, at: 0.3)
        withKey.interrupted()
        check(!withKey.heldAfterTap(at: 1, for: hold), "a tap, then control held for a shortcut (a key with it): not it")
        check(hold > ModifierTaps.press, "held longer than any tap")

        // The right Shift held on its own: the camera, while it's held. Not a capital typed, not with another key.
        let rightShift = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | ModifierTaps.rightShift.this)
        let leftShift = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | ModifierTaps.rightShift.other)
        var shiftHold = ModifierHold(.shift, side: ModifierTaps.rightShift)
        _ = shiftHold.changed(rightShift, at: 0)
        check(!shiftHold.check(at: 0.3, for: 0.5), "held 0.3 s: not yet")
        check(shiftHold.check(at: 0.55, for: 0.5) && !shiftHold.check(at: 0.9, for: 0.5), "held half a second: the camera, told once")
        check(shiftHold.changed([], at: 2), "let go: over")
        var capital = ModifierHold(.shift, side: ModifierTaps.rightShift)
        _ = capital.changed(rightShift, at: 0)
        check(!capital.interrupted() && !capital.check(at: 1, for: 0.5), "a capital typed with it: never held")
        var leftOne = ModifierHold(.shift, side: ModifierTaps.rightShift)
        _ = leftOne.changed(leftShift, at: 0)
        check(!leftOne.check(at: 1, for: 0.5), "the left Shift: not it")
        var withCommand = ModifierHold(.shift, side: ModifierTaps.rightShift)
        _ = withCommand.changed(rightShift, at: 0)
        _ = withCommand.changed(NSEvent.ModifierFlags(rawValue: rightShift.rawValue | NSEvent.ModifierFlags.command.rawValue), at: 0.2)
        check(!withCommand.check(at: 1, for: 0.5), "with Command too (a shortcut): not it")

        // Option, either one, held on its own: the latest Claude.
        for side in [UInt(0x40), UInt(0x20)] {
            var option = ModifierHold(.option)
            _ = option.changed(NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | side), at: 0)
            check(option.check(at: 0.55, for: 0.5), "Option (\(side == 0x40 ? "right" : "left")) held: the latest Claude")
        }
        var optionKey = ModifierHold(.option)
        _ = optionKey.changed(.option, at: 0)
        _ = optionKey.interrupted()
        check(!optionKey.check(at: 1, for: 0.5), "Option with a key (a special character typed): not it")
        // Agents at work, by desktop; a folded group's all told.
        let workModel = DesktopsModel()
        workModel.desks = [DesktopsModel.Desk(id: "a", name: "a", standard: "a", isFullscreen: false, isCurrent: true, group: "g"),
                           DesktopsModel.Desk(id: "b", name: "b", standard: "b", isFullscreen: false, isCurrent: false, group: "g"),
                           DesktopsModel.Desk(id: "c", name: "c", standard: "c", isFullscreen: false, isCurrent: false)]
        workModel.atWork = ["a": 1, "b": 2, "c": 1]
        check(workModel.atWork(inGroup: "g") == 3, "a folded group: its desktops' agents all told")
        // Agents at work only when they are: not waiting on you, done or idle, and (Claude Code's,
        // quiet a while) its transcript not saying its turn's over.
        for activity in [AgentActivity.thinking, .coding, .running, .reading, .browsing, .delegating, .writing] {
            check(AgentLife.isAtIt(activity), "\(activity.title): at work")
        }
        for activity in [AgentActivity.waiting, .done, .idle] { check(!AgentLife.isAtIt(activity), "\(activity.title): not at work") }
        let lifeNow = Date()
        func lifeSession(_ id: String, _ activity: AgentActivity, heard: TimeInterval, pid: Int32 = 1, transcript: String? = "/nowhere/\(UUID().uuidString).jsonl") -> AgentSession {
            var session = AgentSession(id: id, project: "p", cwd: nil, host: "VS Code", activity: activity, detail: nil,
                                       since: lifeNow.addingTimeInterval(-heard), lastEvent: lifeNow.addingTimeInterval(-heard), pid: pid)
            session.transcript = transcript
            return session
        }
        check(!AgentLife.isQuiet(lifeSession("q", .thinking, heard: 10), written: nil, now: lifeNow), "heard from 10 s ago: not quiet")

        // The folder a session began in, however far into it it's gone (its window's, its name's).
        check(SessionFolder.key(of: "/Users/a/Oyl") == "-Users-a-Oyl", "a folder's key: slashes made dashes")
        check(SessionFolder.key(of: "/Users/a/my.app_x y") == "-Users-a-my-app-x-y", "dots, underscores and spaces too")
        check(SessionFolder.key(of: "/Users/a/caf\u{E9}/\u{1F600}") == "-Users-a-caf----", "a letter past ASCII one dash, the slash one, an emoji two (as JavaScript counts)")
        let kept = "/Users/a/.claude/projects/-Users-a-Oyl/0d1e.jsonl"
        check(SessionFolder.starting("/Users/a/Oyl/Sources/deep", transcript: kept) == "/Users/a/Oyl", "gone two folders in: the one it began in")
        check(SessionFolder.starting("/Users/a/Oyl", transcript: kept) == "/Users/a/Oyl", "where it began: there")
        check(SessionFolder.starting("/Users/a/Oyl/", transcript: kept) == "/Users/a/Oyl", "a trailing slash: the same")
        check(SessionFolder.starting("/Users/a/Oyl/x", transcript: "/Users/a/.claude/projects/-Users-a-Oyl/0d1e/subagents/agent-1.jsonl") == "/Users/a/Oyl",
              "a subagent's transcript: its session's folder")
        check(SessionFolder.starting("/Users/a/Other", transcript: kept) == nil, "somewhere else altogether: not to be told")
        check(SessionFolder.starting("/Users/a/Oyl/x", transcript: nil) == nil, "no transcript: not to be told")
        check(SessionFolder.starting("/Users/a/my.app/src", transcript: "/c/projects/-Users-a-my-app/s.jsonl") == "/Users/a/my.app",
              "a name the key can't tell from another's: the one it's in")
        check(SessionFolder.folder("/Users/a/Oyl/Sources", transcript: kept, had: nil) == "/Users/a/Oyl", "told by its transcript")
        check(SessionFolder.folder("/Users/a/Oyl/Sources", transcript: nil, had: "/Users/a/Oyl") == "/Users/a/Oyl", "no transcript, gone further in: kept")
        check(SessionFolder.folder("/Users/a/Oylish", transcript: nil, had: "/Users/a/Oyl") == "/Users/a/Oylish", "a folder that only starts the same: not in it")
        check(SessionFolder.folder("/Users/a/Elsewhere", transcript: nil, had: "/Users/a/Oyl") == "/Users/a/Elsewhere", "gone elsewhere: there")
        check(SessionFolder.folder("/Users/a/Oyl", transcript: nil, had: nil) == "/Users/a/Oyl", "first heard of: where it is")

        // Holding Option: the latest Claude that's finished and still running.
        func ran(_ id: String, pid: Int32, _ activity: AgentActivity = .done) -> AgentSession {
            AgentSession(id: id, project: id, cwd: nil, host: "VS Code", activity: activity, detail: nil, since: lifeNow, lastEvent: lifeNow, pid: pid)
        }
        let running: (Int32) -> Bool = { $0 != 99 }
        check(AgentChimes.pick([ran("a", pid: 1), ran("b", pid: 2)], current: [ran("a", pid: 1), ran("b", pid: 2)], isRunning: running)?.id == "b",
              "the latest")
        check(AgentChimes.pick([ran("a", pid: 1), ran("b", pid: 99)], current: [ran("a", pid: 1)], isRunning: running)?.id == "a",
              "the latest quit: the one before it")
        check(AgentChimes.pick([ran("a", pid: 1)], current: [], isRunning: running)?.id == "a",
              "gone from the list (rested) but running still: it")
        check(AgentChimes.pick([ran("a", pid: 1)], current: [ran("a", pid: 1, .waiting)], isRunning: running)?.activity == .waiting,
              "as it is now, not as it was")
        check(AgentChimes.pick([ran("a", pid: 0)], current: [], isRunning: running) == nil, "no process known, and gone: not it")
        check(AgentChimes.pick([ran("a", pid: 0)], current: [ran("a", pid: 0)], isRunning: running)?.id == "a", "no process known, still here: it")
        check(AgentChimes.pick([ran("a", pid: 99)], current: [], isRunning: running) == nil, "every one quit: none")
        check(AgentChimes.pick([], current: [ran("a", pid: 1)], isRunning: running) == nil, "none finished yet: none")
        check(AgentLife.isQuiet(lifeSession("q", .thinking, heard: 120), written: nil, now: lifeNow), "nothing for 2 minutes: quiet")
        check(!AgentLife.isQuiet(lifeSession("q", .thinking, heard: 120), written: lifeNow.addingTimeInterval(-5), now: lifeNow),
              "its transcript written 5 s ago: not quiet")
        check(!AgentLife.isQuiet(lifeSession("q", .writing, heard: 600, transcript: nil), written: nil, now: lifeNow),
              "one that's looked at all the time (no transcript): never quiet")
        // The end of a transcript: whose turn's over.
        func entry(_ type: String, _ content: Any, stop: String? = nil, extra: [String: Any] = [:]) -> String {
            var message: [String: Any] = ["role": type, "content": content]
            if let stop { message["stop_reason"] = stop }
            var line: [String: Any] = ["type": type, "message": message, "timestamp": "2026-11-25T20:00:00Z"]
            line.merge(extra) { _, new in new }
            return String(decoding: try! JSONSerialization.data(withJSONObject: line), as: UTF8.self)
        }
        let bookkeeping = #"{"type":"system","subtype":"stop_hook_summary"}"# + "\n" + #"{"type":"api-request"}"# + "\n" + #"{"type":"last-prompt"}"#
        let prompt = entry("user", "make it so"), result = entry("user", [["type": "tool_result", "content": "ok"]])
        let toolCall = entry("assistant", [["type": "thinking", "thinking": ""], ["type": "tool_use", "name": "Bash", "input": [:]]], stop: "tool_use")
        let replied = entry("assistant", [["type": "text", "text": "Done."]], stop: "end_turn")
        let halfWritten = entry("assistant", [["type": "thinking", "thinking": ""]])
        let stopped = entry("user", [["type": "text", "text": "[Request interrupted by user]"]])
        let ownCommand = entry("user", "<local-command-stdout>Set model to opus</local-command-stdout>")
        let skill = entry("user", "<command-name>/code-review</command-name>\n<command-message>code-review</command-message>")
        let meta = entry("user", "<local-command-caveat>Caveat</local-command-caveat>", extra: ["isMeta": true])
        let sidechain = entry("assistant", [["type": "text", "text": "a subagent's"]], stop: "end_turn", extra: ["isSidechain": true])
        check(AgentLife.turnIsOver(tail: [prompt, toolCall, result, replied, bookkeeping].joined(separator: "\n")) == true,
              "Claude's reply ending its turn (the bookkeeping after it passed over): over")
        check(AgentLife.turnIsOver(tail: [prompt].joined(separator: "\n")) == false, "a prompt, waiting on Claude: not over")
        check(AgentLife.turnIsOver(tail: [prompt, toolCall].joined(separator: "\n")) == false, "a tool called (a command running): not over")
        check(AgentLife.turnIsOver(tail: [prompt, toolCall, result].joined(separator: "\n")) == false, "a tool's result, Claude to go on: not over")
        check(AgentLife.turnIsOver(tail: [prompt, halfWritten].joined(separator: "\n")) == false, "a reply half written: not over")
        check(AgentLife.turnIsOver(tail: [prompt, toolCall, stopped].joined(separator: "\n")) == true, "stopped with Esc: over")
        check(AgentLife.turnIsOver(tail: [replied, ownCommand, meta].joined(separator: "\n")) == true, "one of Claude Code's own commands (/model): over")
        check(AgentLife.turnIsOver(tail: [replied, skill].joined(separator: "\n")) == false, "a skill's command, which Claude takes on: not over")
        check(AgentLife.turnIsOver(tail: [prompt, sidechain].joined(separator: "\n")) == false, "a subagent's reply passed over: the prompt's, not over")
        check(AgentLife.turnIsOver(tail: "{\"type\":\"user\",\"message\":{\"content\":\"cut off") == nil
              && AgentLife.turnIsOver(tail: bookkeeping) == nil, "nothing to tell by: no telling")
        // For real, by their transcripts.
        let lifeFolder = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-life-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: lifeFolder, withIntermediateDirectories: true)
        func transcript(_ name: String, _ lines: [String], age: TimeInterval) -> String {
            let url = lifeFolder.appendingPathComponent(name + ".jsonl")
            try? Data(lines.joined(separator: "\n").utf8).write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: lifeNow.addingTimeInterval(-age)], ofItemAtPath: url.path)
            return url.path
        }
        let big = entry("user", [["type": "tool_result", "content": String(repeating: "x", count: 600_000)]])
        let lifeSessions = [lifeSession("fresh", .thinking, heard: 5), lifeSession("asks", .waiting, heard: 5),
                            lifeSession("finished", .thinking, heard: 300, transcript: transcript("finished", [prompt, replied, bookkeeping], age: 300)),
                            lifeSession("command", .running, heard: 300, transcript: transcript("command", [prompt, toolCall], age: 300)),
                            lifeSession("thinking", .thinking, heard: 300, transcript: transcript("thinking", [prompt, toolCall, big], age: 300)),
                            lifeSession("written", .coding, heard: 300, transcript: transcript("written", [prompt, replied], age: 3)),
                            lifeSession("esc", .coding, heard: 300, transcript: transcript("esc", [prompt, toolCall, stopped], age: 300)),
                            lifeSession("unread", .thinking, heard: 300),
                            lifeSession("tab", .browsing, heard: 900, transcript: nil),
                            lifeSession("done", .done, heard: 1)]
        let lifeIDs = AgentLife.atIt(lifeSessions, now: lifeNow).map(\.id)
        check(lifeIDs == ["fresh", "command", "thinking", "written", "unread", "tab"],
              "at work: heard from lately, a command going, a big tool's result (read further back), its transcript just written, unreadable (as its hooks say), looked at anyway; not waiting, finished, stopped or done: \(lifeIDs)")
        try? FileManager.default.removeItem(at: lifeFolder)
        // A swipe across while the list's up: it's to go, as the swipe begins.
        check(DockSwipes.Gate.swipesAway(kind: 23, motion: 1, phase: 1, blocking: true), "a swipe across beginning with the list up: away")
        check(!DockSwipes.Gate.swipesAway(kind: 23, motion: 1, phase: 2, blocking: true), "a swipe across going on: once, as it began")
        check(!DockSwipes.Gate.swipesAway(kind: 23, motion: 2, phase: 1, blocking: true), "up or down (held back): not")
        check(!DockSwipes.Gate.swipesAway(kind: 23, motion: 1, phase: 1, blocking: false), "the list away: nothing")
        check(!DockSwipes.Gate.swipesAway(kind: 8, motion: 1, phase: 1, blocking: true), "a pinch: not")
        // On another desktop with the list up: away if it's been up a while; just up, or coming up
        // with the fingers (four up as a swipe across was still sliding), brought along instead.
        check(DesktopsViewer.goesAway(moved: true, following: false, upFor: 6), "up a while, gone to another desktop: away")
        check(!DesktopsViewer.goesAway(moved: true, following: false, upFor: 0.4), "just up as the desktop changed: brought along, not away")
        check(!DesktopsViewer.goesAway(moved: true, following: true, upFor: 6), "coming up with the fingers: brought along")
        check(!DesktopsViewer.goesAway(moved: false, following: false, upFor: 6), "the same desktop still (Mission Control come and gone): stays")

        // A window to be on every Space, left on just some: put back on the rest, in their order.
        let nine = [1, 1931, 895, 1229, 676, 1426, 1761, 1158, 1743]
        check(EverySpace.missing(from: [1, 1931], all: nine) == [895, 1229, 676, 1426, 1761, 1158, 1743], "left on two of nine: the other seven")
        check(EverySpace.missing(from: [1743, 1158, 1761, 676, 1229, 895, 1931, 1, 1426], all: nine).isEmpty, "on every one, in any order: none")
        check(EverySpace.missing(from: [], all: nine).isEmpty, "never up yet: none (it joins them all as it comes in)")
        check(EverySpace.missing(from: [], all: nine, shown: true) == nine, "up, and on none of them: every one")
        check(EverySpace.missing(from: [1, 2040], all: [1, 2041]) == [2041], "a Space gone and a new one: the new one")
        check(EverySpace.missing(from: [1], all: []).isEmpty, "no Spaces read: none")

        // Midnight's sky: the stars where they always were, and constellations of the close ones.
        let skySize = CGSize(width: 1512, height: 982)
        let sky = DesktopsSky.stars(in: skySize)
        var oldSeed: UInt64 = 7
        func oldNext() -> Double {
            oldSeed = oldSeed &* 6364136223846793005 &+ 1442695040888963407
            return Double(oldSeed >> 11) / Double(1 << 53)
        }
        let oldX = oldNext() * 1512, oldY = oldNext() * 982, oldBase = 0.3 + oldNext() * 0.8
        check(sky.count == 160 && sky[0].point == CGPoint(x: oldX, y: oldY) && sky[0].base == oldBase && DesktopsSky.stars(in: skySize) == sky,
              "160 stars, where they always were")
        let brightCount = sky.filter { $0.base >= DesktopsSky.brightest }.count
        let skyReach = DesktopsSky.reach(in: skySize, bright: brightCount)
        let skyClear = DesktopsSky.clear(in: skySize)
        var skies: Set<[Int]> = []
        var counts: [Int] = []
        for seed: UInt64 in [1, 2, 3, 42, 99, 12345, 987654321, .max] {
            let made = DesktopsSky.constellations(of: sky, in: skySize, seed: seed)
            counts.append(made.count)
            check(DesktopsSky.constellations(of: sky, in: skySize, seed: seed) == made, "seed \(seed): the same sky for the same seed")
            check((3...DesktopsSky.most).contains(made.count), "seed \(seed): a few constellations (\(made.count))")
            let members = made.flatMap(\.stars)
            check(Set(members).count == members.count, "seed \(seed): no star in two")
            check(made.allSatisfy { (3...DesktopsSky.sizes.upperBound).contains($0.stars.count) && $0.lines.count == $0.stars.count - 1 },
                  "seed \(seed): three to seven stars each, joined by a line fewer (\(made.map(\.stars.count)))")
            check(made.allSatisfy { c in c.lines.enumerated().allSatisfy { n, line in c.stars.prefix(n + 1).contains(line.from) && c.stars[n + 1] == line.to } },
                  "seed \(seed): each line from a star it had to the next it took in")
            let segments = made.flatMap { c in c.lines.map { (sky[$0.from].point, sky[$0.to].point) } }
            check(segments.allSatisfy { hypot($0.1.x - $0.0.x, $0.1.y - $0.0.y) <= skyReach + 0.001 }, "seed \(seed): only close stars joined")
            var crossing = false
            for (i, a) in segments.enumerated() { for b in segments[(i + 1)...] where DesktopsSky.crosses(a, b) { crossing = true } }
            check(!crossing, "seed \(seed): no line crossing another")
            check(members.allSatisfy { !skyClear.contains(sky[$0].point.x) && sky[$0].base >= DesktopsSky.brightest },
                  "seed \(seed): all bright ones, none behind the list's column")
            let lit = DesktopsSky.lit(made)
            check(Set(lit.keys) == Set(members), "seed \(seed): each joined star lit")
            check(made.enumerated().allSatisfy { index, c in
                c.lines.enumerated().allSatisfy { n, line in lit[line.to]! >= DesktopsSky.begins(index, line: n) + DesktopsSky.drawing - 1e-9 }
                    && lit[c.stars[0]]! == DesktopsSky.begins(index, line: 0)
            }, "seed \(seed): a star lit as its line reaches it, the first as its first line sets out")
            skies.insert(members.sorted())
        }
        check(skies.count == 8, "a new sky for each seed (\(skies.count) of 8 different)")
        check(DesktopsSky.begins(0, line: 0) == DesktopsSky.first && DesktopsSky.begins(1, line: 0) > DesktopsSky.begins(0, line: 0)
              && DesktopsSky.begins(0, line: 1) > DesktopsSky.begins(0, line: 0), "drawn in one after another, line by line")
        check(DesktopsSky.crosses((CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)), (CGPoint(x: 0, y: 10), CGPoint(x: 10, y: 0))), "an X crosses")
        check(!DesktopsSky.crosses((CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)), (CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 0))), "meeting at an end isn't crossing")
        check(!DesktopsSky.crosses((CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), (CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5))), "side by side isn't crossing")
        check(DesktopsSky.eased(-1) == 0 && DesktopsSky.eased(2) == 1 && DesktopsSky.eased(0.5) == 0.5, "eased: 0 to 1")
        let small = CGSize(width: 1280, height: 800)
        check(!DesktopsSky.constellations(of: DesktopsSky.stars(in: small), in: small, seed: 5).isEmpty, "a smaller screen: some still")
        print("  constellations per sky: \(counts)")

        // A flick of the wrist: the fingers swung quickly up (the list) or down (away), the hand where it is.
        func flicked(_ angles: [Double], every: Double = 0.04, drift: CGFloat = 0, gesture: HandGesture? = .openPalm) -> [Bool?] {
            var flick = WristFlick()
            return angles.enumerated().map { index, angle in
                flick.take(angle: angle, anchor: CGPoint(x: 0.5 + drift * CGFloat(index), y: 0.5), size: 0.15, aspect: 4.0 / 3,
                           gesture: gesture, at: Double(index) * every)
            }
        }
        func none(_ said: [Bool?]) -> Bool { said.allSatisfy { $0 == nil } }
        let up = Double.pi / 2, flat = 0.0
        let fromUpright = flicked([up, up, up - 0.5, up - 1.0, up - 1.1, up - 1.1])
        check(fromUpright.contains(false) && !fromUpright.contains(true), "held up, the fingers swung down 60° in a sixth of a second: a flick down")
        check(fromUpright.compactMap { $0 }.count == 1, "told once")
        let fromFlat = flicked([flat, flat, flat + 0.5, flat + 1.0, flat + 1.1, flat + 1.1])
        check(fromFlat.contains(true) && !fromFlat.contains(false), "pointing across, swung up: a flick up")
        check(flicked([-up, -up, -up + 0.6, -up + 1.0, -up + 1.1]).contains(true), "hanging down, swung up: a flick up")
        check(none(flicked([up, up - 0.2, up - 0.4, up - 0.6, up - 0.8, up - 1.0], every: 0.12)), "tipped over slowly (a tilt's way): not one")
        check(none(flicked([up, up, up - 1.0, up, up, up])), "one misread frame: not one")
        check(none(flicked([up, up, up - 0.5, up - 1.0, up - 1.1, up - 1.1], drift: 0.08)), "the whole hand swept across (a wave): not one")
        check(none(flicked([up, up, up - 0.5, up - 1.0, up - 1.1, up - 1.1], gesture: .pinch)), "a pinch turned like a knob: not one")
        check(none(flicked([up, up, up - 0.3, up - 0.45, up - 0.5])), "a small turn: not one")
        check(flicked([flat, flat, flat + 0.9, flat + 1.0], every: 0.083).contains(true), "seen at 12 frames a second (a busy Mac): still one")
        check(HandGesture.openPalm.actionSymbol == "playpause.fill" && HandGesture.pointRight.actionSymbol == "forward.fill"
              && HandGesture.flickUp.actionSymbol == HandGesture.flickUp.symbol && HandGesture.fist.actionSymbol == nil,
              "what each does, as a symbol, for the closed notch")
        check(HandGesture.allShown.allSatisfy { NSImage(systemSymbolName: $0.shapeSymbol, accessibilityDescription: nil) != nil
                  && ($0.actionSymbol.map { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? true) },
              "every shape's and action's symbol is one macOS has")

        // The closed notch while the right Shift's camera is on: wide enough to say it, over a held timer.
        let watching = CompactLayout(notchHeight: 32, watch: GestureWatch(seen: .openPalm))
        check(!watching.isEmpty && watching.wing == CompactLayout.watchWing, "the camera watching: on the closed notch")

        // The time over the list.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        utc.locale = Locale(identifier: "en_US")
        let evening = Date(timeIntervalSince1970: 1795557720)  // tuesday 24 nov 2026, 22:02 utc
        let twelve = DesksClock.time(evening, twelveHour: true, calendar: utc), twentyFour = DesksClock.time(evening, twelveHour: false, calendar: utc)
        check(twelve.hours == "10" && twelve.minutes == "02" && twelve.half == "PM", "12-hour: 10:02 PM (\(twelve))")
        check(twentyFour.hours == "22" && twentyFour.minutes == "02" && twentyFour.half == nil, "24-hour: 22:02")
        check(DesksClock.time(Date(timeIntervalSince1970: 1795478400), twelveHour: true, calendar: utc).hours == "12", "midnight: 12, not 0")
        check(DesksClock.written(evening, calendar: utc) == "tuesday, the 24th of november", "Midnight's day: \(DesksClock.written(evening, calendar: utc))")
        check([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 31].map(DesksClock.ordinal) == ["st", "nd", "rd", "th", "th", "th", "th", "st", "nd", "rd", "st"],
              "1st, 2nd, 3rd, 4th, 11th–13th, 21st, 22nd, 23rd, 31st")
        check(DesksClock.written(half: "PM") == "p.m." && DesksClock.written(half: "AM") == "a.m.", "a.m. and p.m.")

        // Right Shift twice: the list, as four fingers up. The left one doesn't count, nor either with a key.
        func flags(_ device: UInt) -> NSEvent.ModifierFlags { device == 0 ? [] : NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | device) }
        var shift = ModifierTaps(.shift, side: ModifierTaps.rightShift, most: 2, gap: ModifierTaps.shiftGap)
        var heard: [Int?] = []
        for (time, device) in [(0.0, ModifierTaps.rightShift.this), (0.1, 0), (0.25, ModifierTaps.rightShift.this), (0.35, 0)] {
            heard.append(shift.changed(flags(device), at: time))
        }
        check(heard.last == 2, "right Shift twice, quickly: the list (\(heard))")
        var left = ModifierTaps(.shift, side: ModifierTaps.rightShift, most: 2, gap: ModifierTaps.shiftGap)
        heard = []
        for (time, device) in [(0.0, ModifierTaps.rightShift.other), (0.1, 0), (0.25, ModifierTaps.rightShift.other), (0.35, 0)] {
            heard.append(left.changed(flags(device), at: time))
        }
        check(heard.allSatisfy { $0 == nil }, "the left Shift twice: nothing")
        var slow = ModifierTaps(.shift, side: ModifierTaps.rightShift, most: 2, gap: ModifierTaps.shiftGap)
        heard = []
        for (time, device) in [(0.0, ModifierTaps.rightShift.this), (0.1, 0), (0.6, ModifierTaps.rightShift.this), (0.7, 0)] {
            heard.append(slow.changed(flags(device), at: time))
        }
        check(heard.allSatisfy { $0 == nil }, "twice, half a second apart: nothing")
        var typing = ModifierTaps(.shift, side: ModifierTaps.rightShift, most: 2, gap: ModifierTaps.shiftGap)
        _ = typing.changed(flags(ModifierTaps.rightShift.this), at: 0)
        typing.interrupted()
        _ = typing.changed([], at: 0.1)
        check(typing.changed(flags(ModifierTaps.rightShift.this), at: 0.2) == nil && typing.changed([], at: 0.3) == nil,
              "a capital typed, then a tap: not twice")

        // A screenshot keeps its name once something's been dragged since it came.
        check(Shelf.keepsName(dragsThen: 4, dragsNow: 5) && !Shelf.keepsName(dragsThen: 4, dragsNow: 4),
              "dragged since: kept; not: renamed")
        check(Shelf.keepsItsName >= 20, "a new screenshot keeps macOS's name a while first (\(Shelf.keepsItsName) s)")

        // The trackpads' framework is there to read them with.
        check(Trackpads.isAvailable, "the multitouch framework's there")

        // The glyphs.
        let radar = DockGlyphs.radar(), maps = DockGlyphs.symbol("location.fill")
        check(radar != nil && (radar?.sparkles.count ?? 0) > 6, "Find My's radar drawn, glints along it (\(radar?.sparkles.count ?? 0))")
        check(maps != nil, "Maps' arrow drawn")

        guard let folder else { return }
        func save(_ image: CGImage?, _ name: String) {
            guard let image else { return check(false, "\(name): no picture") }
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "\(name) drawn")
        }
        func render(_ view: some View, scale: CGFloat = 1) -> CGImage? {
            let renderer = ImageRenderer(content: view.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = scale
            return renderer.cgImage
        }
        // The closed notch while the right Shift's camera watches: seeing, and done.
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            for (state, watch) in [("seeing", GestureWatch(seen: .openPalm)), ("acted", GestureWatch(seen: nil, acted: .flickUp)), ("none", GestureWatch())] {
                let size = CGSize(width: 200 + 2 * CompactLayout.watchWing, height: 32)
                save(render(WatchedHand(watch: watch, size: size, notchWidth: 200)
                    .background(Color.black).environment(\.notchTheme, look), scale: 2), "\(name)-watch-\(state)")
            }
        }
        // Apps' icons, from the system's own apps (nothing of the user's).
        func icon(_ name: String) -> NSImage { NSWorkspace.shared.icon(forFile: "/System/Applications/\(name).app") }
        let apps = ["Notes", "Safari", "Calendar", "Mail", "Music", "Maps", "Photos", "Messages", "Reminders"].enumerated().map {
            DesktopsModel.App(id: pid_t($0.offset + 1), name: $0.element, icon: icon($0.element))
        }
        let screen = CGSize(width: 1512, height: 982)
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            for state in ["up", "coming", "picking", "quitting"] {
                let model = DesktopsModel()
                model.theme = look
                model.size = screen
                model.interactive = true
                model.progress = state == "coming" ? 0.5 : 1
                let desks: [(String, String, Bool, [Int])] = [
                    ("desktop 1", "desktop 1", false, [0, 2]), ("writing", "desktop 2", false, [0, 1, 3, 4, 5, 6, 7, 8]),
                    ("safari", "safari", true, [1]), ("music", "music", true, [4]), ("mail", "mail", true, [3]),
                    ("desktop 3", "desktop 3", false, []),
                ]
                model.desks = desks.enumerated().map { index, desk in
                    DesktopsModel.Desk(id: "s\(index)", name: desk.0, standard: desk.1, isFullscreen: desk.2, isCurrent: index == 1,
                                       apps: desk.3.map { apps[$0] })
                }
                if state == "up" { model.hovered = "s3" }
                if state == "picking" { model.selected = "s4" }
                if state == "quitting" {
                    // Option held over "writing": each icon that can be quit marked (Safari's on "safari" too).
                    model.hovered = "s1"
                    model.optionHeld = true
                    check(model.desktops(with: apps[1].id) == 2 && model.desktops(with: apps[2].id) == 1, "how many desktops an app's on")
                    check(apps.allSatisfy(\.quittable) && !DesktopsModel.App(id: 9, name: "Finder", icon: nil, quittable: false).quittable,
                          "an app quittable unless it's said not to be")
                }
                save(render(DesktopsView(model: model)), "\(name)-\(state)")
                // Midnight's sky caught as it's drawn in, a moment after it came up.
                if look == .midnight, state == "up" {
                    model.sky = DesktopsSky.Opening(seed: 31, at: Date().addingTimeInterval(-1.2))
                    save(render(DesktopsView(model: model)), "\(name)-sky-drawing")
                    model.sky = DesktopsSky.Opening(seed: 31, at: .distantPast)
                    save(render(DesktopsView(model: model)), "\(name)-sky-31")
                }
            }
            for state in ["grouped", "dragging", "folded", "spanning", "sounds", "gapping", "rang", "working"] {
                let model = DesktopsModel()
                model.theme = look
                model.size = screen
                model.interactive = true
                model.progress = 1
                let desks: [(String, String, Bool, [Int], String?)] = [
                    ("desktop 1", "desktop 1", false, [0, 2], nil), ("writing", "desktop 2", false, [0, 1, 3], "school"),
                    ("safari", "safari", true, [1], "school"), ("music", "music", true, [4], "play"), ("mail", "mail", true, [3], nil),
                    ("photos", "photos", true, [6], "play"), ("desktop 3", "desktop 3", false, [7], "school"),
                ]
                model.groups = [DesktopsModel.Group(id: "school", name: state == "grouped" ? "cs 106b" : "school", folded: false),
                                DesktopsModel.Group(id: "play", name: "play", folded: state == "folded")]
                if state == "folded" { model.groups[0].folded = true }
                model.desks = desks.enumerated().map { index, desk in
                    DesktopsModel.Desk(id: "s\(index)", name: desk.0, standard: desk.1, isFullscreen: desk.2, isCurrent: index == 1,
                                       apps: desk.3.map { apps[$0] }, group: desk.4)
                }
                if state == "grouped" { model.hovered = "group:school" }
                if state == "working" {
                    model.groups[1].folded = true
                    model.atWork = ["s0": 1, "s2": 2, "s5": 1]
                }
                if state == "rang" {
                    model.groups[1].folded = true
                    model.rang = ["s1": DeskChimes.Rang(keys: [], kind: .waiting, at: Date()), "s0": DeskChimes.Rang(keys: [], kind: .done, at: Date()),
                                  "s5": DeskChimes.Rang(keys: [], kind: .done, at: Date())]
                }
                if state == "gapping" {
                    model.dragging = "s6"
                    let height = model.rowHeight
                    model.dragAt = CGPoint(x: 120, y: 5 * height + 3)
                    model.dragShift = CGSize(width: 10, height: 0.6 * height)
                }
                if state == "sounds" {
                    model.picksSounds = true
                    model.soundNames = ["s1": "Moonrise", "s4": "Pebble"]
                    model.picking = "s1"
                    model.hovered = "s1"
                    model.soundChoices = { ChimeVoice.tones + [ChimeVoice(id: "file:iconic.wav", name: "iconic"), .silent] }
                    model.soundOf = { $0 == "s1" ? ChimeVoice.tones[4] : nil }
                }
                if state == "spanning" {
                    model.groups[1].folded = true
                    model.anchor = "s0"
                    model.hovered = "s4"
                }
                if state == "dragging" {
                    model.dragging = "s4"
                    let height = model.rowHeight
                    model.dragAt = CGPoint(x: 120, y: 1.5 * height)
                    model.dragShift = CGSize(width: 14, height: -CGFloat(7) * height + 8)
                }
                save(render(DesktopsView(model: model)), "\(name)-\(state)")
            }
            // The glyphs as the Dock shows them, pointed at and not.
            for (glyphName, glyph) in [("findmy", radar), ("maps", maps)] {
                guard let glyph else { continue }
                let tiles = HStack(spacing: 16) {
                    DockGlyphTile(glyph: glyph, tile: 96, hovered: false, active: false)
                    DockGlyphTile(glyph: glyph, tile: 96, hovered: true, active: false)
                }
                .padding(20)
                .background(look == .midnight ? Midnight.ink : Color(white: 0.12))
                .environment(\.notchTheme, look)
                save(render(tiles, scale: 2), "\(name)-glyph-\(glyphName)")
            }
        }
    }
}
