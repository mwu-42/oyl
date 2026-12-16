import AppKit
import SwiftUI

/// Groups over Mission Control: the runs marked (and split ones), Oyl's own list saying a group's
/// split, and pictures of the marks over a made-up row of desktops in both looks. Mission Control
/// itself isn't opened or read.
@MainActor
enum MissionGroupsTest {
    static func run(render folder: String?) {
        let check = Harness.check
        // Another app in front just as Mission Control comes up is its own doing; later, its end.
        let opened = Date()
        check(MissionControl.isSettling(since: opened, now: opened.addingTimeInterval(0.015)), "15 ms after it opened: still coming up")
        check(!MissionControl.isSettling(since: opened, now: opened.addingTimeInterval(1.5)), "1.5 s on: an app in front is its end")
        check(!MissionControl.isSettling(since: nil), "never opened: nothing to wait for")
        let frames = (0..<7).map { CGRect(x: 200 + CGFloat($0) * 150, y: 20, width: 130, height: 80) }
        let school: (id: String, name: String)? = ("school", "school"), play: (id: String, name: String)? = ("play", "play")
        var marks = MissionMark.marks(frames: frames, groups: [nil, school, school, play, nil, school, play])
        check(marks.map(\.id) == ["school#0", "play#0", "school#1", "play#1"], "each run of a group, in the row's order: \(marks.map(\.id))")
        check(marks[0].frame == frames[1].union(frames[2]) && marks[0].centers == [frames[1].midX, frames[2].midX],
              "a run spans its desktops, a star under each")
        check(marks.allSatisfy(\.isSplit) && marks[0].parts == 2, "apart: split, in two parts")
        marks = MissionMark.marks(frames: frames, groups: [school, school, school, nil, play, play, nil])
        check(marks.count == 2 && !marks.contains(where: \.isSplit), "together: one mark each, not split")
        check(MissionMark.marks(frames: frames, groups: [nil, nil]).isEmpty, "the row and the Spaces disagreeing: nothing marked")
        check(MissionMark.marks(frames: Array(frames.prefix(2)), groups: [nil, nil]).isEmpty, "no groups: nothing marked")
        // A fullscreen Space's name, by default: its app's, or with apps side by side, theirs left to right.
        func tile(_ app: String, x: Int) -> [String: Any] { ["appName": app, "TileRect": ["X": x, "Y": 0, "Width": 800, "Height": 1107]] }
        let spacesDisplay: [String: Any] = ["Spaces": [
            ["ManagedSpaceID": 1, "type": 0, "uuid": "a"],
            ["ManagedSpaceID": 2, "type": 4, "uuid": "b", "pid": [523, 610], "fs_wid": 77,
             "TileLayoutManager": ["TileSpaces": [tile("Claude", x: 1012), tile("Google Chrome", x: 0)]]],
            ["ManagedSpaceID": 3, "type": 4, "uuid": "c", "pid": 901, "fs_wid": 78,
             "TileLayoutManager": ["TileSpaces": [tile("Code", x: 0), tile("Code", x: 860)]]],
            ["ManagedSpaceID": 4, "type": 4, "uuid": "d", "pid": 523, "fs_wid": 79,
             "TileLayoutManager": ["TileSpaces": [tile("Google Chrome", x: 0)]]],
        ]]
        let names = Spaces.all(in: spacesDisplay, boot: 1) { $0 == 523 ? "Google Chrome" : $0 == 901 ? "Code" : nil }.spaces.map(\.standard)
        check(names == ["desktop 1", "google + claude", "code", "google"],
              "side by side, the apps left to right; one app's two windows, its name; Chrome as Google: \(names)")
        // Leaving Mission Control, so the marks go at once.
        let row = [CGRect(x: 400, y: 30, width: 160, height: 100), CGRect(x: 580, y: 30, width: 160, height: 100)]
        check(MissionGroups.leaves(clickAt: CGPoint(x: 480, y: 80), pressedAt: CGPoint(x: 481, y: 80), row: row), "a click on a desktop in the row leaves it")
        check(MissionGroups.leaves(clickAt: CGPoint(x: 700, y: 600), pressedAt: CGPoint(x: 700, y: 600), row: row), "a click on a window (or the desktop) under the row leaves it")
        check(!MissionGroups.leaves(clickAt: CGPoint(x: 900, y: 80), pressedAt: CGPoint(x: 900, y: 80), row: row), "its + (or a gap in the row) doesn't")
        check(MissionGroups.leaves(clickAt: CGPoint(x: 480, y: 142), pressedAt: CGPoint(x: 480, y: 142), row: row), "a click on a desktop's name, under its picture, leaves it too")
        check(!MissionGroups.leaves(clickAt: CGPoint(x: 700, y: 80), pressedAt: CGPoint(x: 480, y: 80), row: row), "a desktop dragged along the row doesn't")
        check(MissionGroups.leaves(key: 53, control: false) && MissionGroups.leaves(key: 160, control: false) && MissionGroups.leaves(key: 124, control: true),
              "Escape, the Mission Control key, and Control-arrow leave it")
        check(!MissionGroups.leaves(key: 124, control: false) && !MissionGroups.leaves(key: 0, control: true), "an arrow alone, or another key, doesn't")
        let named = MissionName.names(frames: Array(frames.prefix(3)), named: [(id: "a", name: nil), (id: "b", name: "writing"), (id: "c", name: "cs 106b")])
        check(named.map(\.name) == ["writing", "cs 106b"] && named.first?.frame == frames[1], "only the desktops given names are named, each over its own place")
        check(MissionName.names(frames: frames, named: [(id: "a", name: "x")]).isEmpty, "the row and the Spaces disagreeing: none named")
        check(!named[0].isShut && MissionName(id: "s", name: "x", frame: CGRect(x: 0, y: 0, width: 90, height: 24)).isShut,
              "a picture's opened out; a name-high row's shut")
        check(named[0].bar.minY > frames[1].maxY && named[0].bar.width == frames[1].width, "opened out, the bar's under the picture, as wide as it")
        let strip = MissionName.strip(named)
        check(strip.map { s in named.allSatisfy { s.contains($0.bar) } && s.minX < named[0].bar.minX && s.maxX > named[1].bar.maxX } == true
              && MissionName.strip([]) == nil, "one long bar under them all, a little past either end")
        check(strip.map { $0.minY > frames.map(\.maxY).max()! } == true, "the long bar starts under the pictures, not over their edge")

        // Desktops combined into one fullscreen Space: their group done away with, if it took them all.
        let display: [String: Any] = ["Spaces": [
            ["ManagedSpaceID": 1, "uuid": "", "type": 0],
            ["ManagedSpaceID": 20, "uuid": "AAA", "type": 4, "fs_wid": 501, "pid": 7,
             "TileLayoutManager": ["TileSpaces": [["fs_wid": 501, "TileWindowID": 501, "fromSpace": ""],
                                                  ["fs_wid": 602, "TileWindowID": 602, "fromSpace": "BBB"]]]],
            ["ManagedSpaceID": 30, "uuid": "CCC", "type": 4, "fs_wid": 700, "pid": 8,
             "TileLayoutManager": ["TileSpaces": [["fs_wid": 700, "TileWindowID": 700, "fromSpace": ""]]]],
        ]]
        let together = Spaces.combined(in: display, boot: 100)
        check(together == [["space:AAA", "window:100-501", "window:100-602", "space:BBB"]],
              "a Space of two windows: its own, both windows', and where the second came from (\(together))")
        let present = Set(["space:id1", "space:AAA", "window:100-501", "space:CCC", "window:100-700"]).union(together[0])
        func group(_ members: [String]) -> SpaceGroups.Group { SpaceGroups.Group(id: "g", name: "g", folded: false, members: members) }
        check(SpaceGroups.isCombined(group(["space:AAA", "window:100-501", "space:BBB", "window:100-602"]), into: together, present: present),
              "both its desktops put together: done away with")
        check(SpaceGroups.isCombined(group(["space:AAA", "window:100-501", "space:BBB", "window:100-602", "window:99-5"]), into: together, present: present),
              "a window's from before a restart doesn't keep it")
        check(!SpaceGroups.isCombined(group(["space:AAA", "window:100-501", "space:CCC", "window:100-700"]), into: together, present: present),
              "another of its desktops not in it: kept")
        check(!SpaceGroups.isCombined(group(["space:AAA", "window:100-501", "space:id1"]), into: together, present: present),
              "a desktop of it left on its own: kept")

        // Where a sound just came from.
        let rangs = DeskChimes()
        let deskA = CurrentSpace(key: "space:a", window: nil, standard: "desktop 1", isFullscreen: false, id: 1)
        let deskB = CurrentSpace(key: "space:b", window: "window:1-7", standard: "safari", isFullscreen: true, id: 2)
        let t0 = Date()
        rangs.rang(deskA, .done, at: t0)
        rangs.rang(deskB, .waiting, at: t0)
        check(rangs.latest(for: deskA, at: t0)?.kind == .done && rangs.latest(for: deskB, at: t0)?.kind == .waiting, "each desktop's, as it rang")
        let backAgain = CurrentSpace(key: "space:new", window: "window:1-7", standard: "safari", isFullscreen: true, id: 9)
        check(rangs.latest(for: backAgain, at: t0)?.kind == .waiting, "a fullscreen app's, back in fullscreen: still its")
        check(rangs.latest(for: deskA, at: t0.addingTimeInterval(16 * 60)) == nil, "after a quarter hour: let go of")
        rangs.rang(deskA, .waiting, at: t0.addingTimeInterval(5))
        check(rangs.all.count == 2 && rangs.latest(for: deskA, at: t0)?.kind == .waiting, "a new sound for it: in place of the last")
        rangs.visited(deskB)
        check(rangs.latest(for: deskB, at: t0) == nil, "gone to: seen to")
        check(DeskRangMark.says(DeskChimes.Rang(keys: [], kind: .waiting, at: t0), now: t0.addingTimeInterval(130)) == "a Claude here is waiting for you (2 minutes ago)",
              "said when it's pointed at")

        // Where each Claude was last seen, for a sound its windows can't place.
        func claude(_ id: String, _ project: String, _ host: String) -> AgentSession {
            AgentSession(id: id, project: project, cwd: nil, host: host, activity: .idle, detail: nil, since: t0, lastEvent: t0, pid: 1)
        }
        let oyl = claude("c1", "Oyl", "VS Code"), toyl = claude("c2", "toyl", "VS Code"), term = claude("c3", "notes", "Terminal")
        check(SeenDesks.looking(at: [oyl, toyl], title: "Desktops.swift — Oyl").map(\.id) == ["c1"], "an editor: the one whose folder its window names")
        check(SeenDesks.looking(at: [oyl, toyl], title: nil).isEmpty && SeenDesks.looking(at: [oyl], title: "Welcome").isEmpty,
              "an editor's window that names neither: none taken as seen")
        check(SeenDesks.looking(at: [term], title: "zsh — 80×24").map(\.id) == ["c3"], "a terminal's only Claude: it")
        check(SeenDesks.looking(at: [term, claude("c4", "other", "Terminal")], title: "zsh").isEmpty, "two in a terminal, neither named: neither")
        check(SeenDesks.names(of: oyl) == ["session:c1", "place:VS Code|Oyl"], "kept by the session, and by its app and folder")
        let seenDesks = SeenDesks(store: nil)
        seenDesks.remember(oyl, on: deskB, at: t0)
        check(seenDesks.seen["session:c1"]?.keys == ["space:b", "window:1-7"] && seenDesks.seen["place:VS Code|Oyl"] != nil,
              "seen on a fullscreen app's desktop: kept by its Space and its window")
        // Kept across Oyl's relaunches (in a store of the test's own), a fortnight at most.
        let seenSuite = "oyl-test-seen-\(UUID().uuidString)"
        if let seenStore = UserDefaults(suiteName: seenSuite) {
            SeenDesks(store: seenStore, now: t0).remember(oyl, on: deskB, at: t0)
            check(SeenDesks(store: seenStore, now: t0.addingTimeInterval(3600)).keys(of: oyl) == ["space:b", "window:1-7"],
                  "where a Claude was seen: still known once Oyl's started again")
            check(SeenDesks(store: seenStore, now: t0.addingTimeInterval(3600)).keys(of: toyl) == nil, "one never seen: not")
            check(SeenDesks(store: seenStore, now: t0.addingTimeInterval(15 * 24 * 3600)).keys(of: oyl) == nil, "a fortnight on: let go of")
            seenStore.removePersistentDomain(forName: seenSuite)
        } else {
            check(false, "a store for the test")
        }

        // The right Option's way to the latest Claude: its window on its desktop, by its folder.
        check(LatestClaude.window(among: ["Welcome", "Desktops.swift — Oyl", nil], folder: "Oyl") == 1, "the window naming its folder")
        check(LatestClaude.window(among: [nil, "zsh"], folder: "notes") == 0, "none named: the one in front")
        check(LatestClaude.window(among: [], folder: "Oyl") == nil, "no windows here: none")

        // Oyl's list says so too.
        let model = DesktopsModel()
        func desk(_ n: Int, _ group: String?) -> DesktopsModel.Desk {
            DesktopsModel.Desk(id: "s\(n)", name: "desktop \(n)", standard: "desktop \(n)", isFullscreen: false, isCurrent: false, group: group)
        }
        model.desks = [desk(1, "school"), desk(2, nil), desk(3, "school"), desk(4, "play"), desk(5, "play")]
        check(model.isSplit("school") && !model.isSplit("play") && !model.isSplit("none"), "a group apart in macOS's order is split; together, not")

        // Three fingers up, seen as Mission Control's swipe begins; four aren't three.
        var three = SwipeRecognizer(fingers: 3)
        var events = DesktopsTest.swipe(&three, from: 0.3, to: 0.45, touching: 3)
        check(events.first == .began(up: true), "three fingers up: begun")
        events = DesktopsTest.swipe(&three, from: 0.3, to: 0.45)
        check(events.isEmpty, "four fingers aren't three")
        var four = SwipeRecognizer()
        check(DesktopsTest.swipe(&four, from: 0.3, to: 0.45, touching: 3).isEmpty, "and four's own recognizer leaves three alone")

        // A sound when a Claude's done, or waiting for you.
        check(AgentChimes.chime(from: .running, to: .done) == .done && AgentChimes.chime(from: .coding, to: .idle) == .done, "at work, then done: done")
        check(AgentChimes.chime(from: .thinking, to: .waiting) == .waiting && AgentChimes.chime(from: .done, to: .waiting) == .waiting, "newly waiting for you")
        check(AgentChimes.chime(from: nil, to: .waiting) == nil && AgentChimes.chime(from: nil, to: .done) == nil, "first seen already so (as Oyl starts): nothing")
        // Not again so soon: a chat's done twice in 90 s, or one app twice in 20 (Cowork's the Claude app's).
        let soundedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let chat = ["c1": soundedAt], app = ["Claude app": soundedAt]
        check(!AgentChimes.lets(.done, session: "c1", source: "VS Code", at: soundedAt.addingTimeInterval(40), sessions: chat, apps: [:]),
              "the same chat done again in 40 s: no")
        check(AgentChimes.lets(.done, session: "c1", source: "VS Code", at: soundedAt.addingTimeInterval(100), sessions: chat, apps: [:]),
              "in 100 s: yes")
        check(AgentChimes.lets(.waiting, session: "c1", source: "VS Code", at: soundedAt.addingTimeInterval(40), sessions: chat, apps: [:]),
              "the same chat waiting for you after: yes")
        check(!AgentChimes.lets(.done, session: "c2", source: "Cowork", at: soundedAt.addingTimeInterval(2), sessions: [:], apps: app),
              "Cowork's task 2 s after the Claude app's chat: no (one app, one sound)")
        check(AgentChimes.lets(.done, session: "c2", source: "VS Code", at: soundedAt.addingTimeInterval(2), sessions: [:], apps: app),
              "another app's: yes")
        check(AgentChimes.chime(from: .waiting, to: .waiting) == nil && AgentChimes.chime(from: .idle, to: .done) == nil
              && AgentChimes.chime(from: .running, to: .coding) == nil, "no change, or not after work: nothing")
        // Looking at it already: an editor's window in front names its folder.
        check(AgentChimes.title("NotchView.swift — Oyl", names: "Oyl") && AgentChimes.title("Oyl", names: "oyl")
              && AgentChimes.title("● README.md - my-project - Visual Studio Code", names: "my-project"), "its folder's window")
        check(!AgentChimes.title("Quick.swift — toyl", names: "Oyl") && !AgentChimes.title("my-project-2 — x", names: "my-project"),
              "another folder's (toyl isn't Oyl)")

        // Oyl's tones: low, round, never clipping, each a sound macOS can play.
        check(ChimeVoice.tones.map(\.name) == ["Ember", "Hearth", "Driftwood", "Lantern", "Moonrise", "Pebble", "Low Tide", "Ripple"]
              && ChimeVoice.round.id == "tone:round", "eight named, ember first (kept as before)")
        for style in ChimeVoice.tones.map({ String($0.id.dropFirst(5)) }) {
            for kind in [AgentChimes.Kind.done, .waiting] {
                for midnight in [false, true] {
                    let notes = ChimeTone.notes(kind, style: style, midnight: midnight)
                    let samples = ChimeTone.samples(notes)
                    let peak = samples.map(abs).max() ?? 0
                    let wav = ChimeTone.wav(notes)
                    check(peak > 0.1 && peak <= 1 && samples.count < ChimeTone.rate * 4, "\(style) \(kind) (midnight \(midnight)): heard, not clipped, short")
                    check(wav.prefix(4) == Data("RIFF".utf8) && wav.count == 44 + samples.count * 2 && NSSound(data: wav) != nil, "\(style) \(kind): a sound")
                    check(notes.allSatisfy { $0.pitch < 340 }, "\(style) \(kind): low (\(notes.map(\.pitch)))")
                }
            }
        }
        // The look swapped with Control: nightfall into Midnight, daybreak back.
        for toMidnight in [true, false] {
            let notes = ThemeChime.notes(toMidnight: toMidnight), samples = ChimeTone.samples(notes)
            let peak = samples.map(abs).max() ?? 0
            check(peak > 0.1 && peak <= 1 && samples.count < ChimeTone.rate * 3 && NSSound(data: ChimeTone.wav(notes)) != nil,
                  "the look's sound (to midnight \(toMidnight)): heard, not clipped, short")
        }
        let night = ThemeChime.notes(toMidnight: true).filter { $0.level > 0.1 }.map(\.pitch), day = ThemeChime.notes(toMidnight: false).map(\.pitch)
        check(zip(night, night.dropFirst()).allSatisfy { $1 > $0 } && zip(day, day.dropFirst()).allSatisfy { $1 > $0 },
              "into Midnight rises, and back rises (\(night), \(day))")
        check(night.last! > day.last! && ThemeChime.notes(toMidnight: true)[1].at > ThemeChime.notes(toMidnight: false)[1].at,
              "Midnight's higher and slower")
        check(ThemeChime.notes(toMidnight: true).contains { $0.pitch > 450 && $0.level < 0.06 }, "Midnight's stars: high and faint")

        let done = ChimeTone.notes(.done, midnight: false), waiting = ChimeTone.notes(.waiting, midnight: false)
        check(done.count == 3 && zip(done, done.dropFirst()).allSatisfy { $1.pitch > $0.pitch }, "done rises (\(done.map(\.pitch)))")
        check(waiting.count == 2 && waiting[0].pitch == waiting[1].pitch, "waiting: two taps of one note")
        check(ChimeVoice.tones.map({ String($0.id.dropFirst(5)) }).allSatisfy { style in
            let notes = ChimeTone.notes(.done, style: style, midnight: false)
            return zip(notes, notes.dropFirst()).allSatisfy { $1.pitch > $0.pitch }
        }, "every style's done rises")
        check(ChimeTone.notes(.done, midnight: true)[0].fade > done[0].fade, "midnight's fade slower")
        let tunes = ChimeVoice.tones.map { voice in ChimeTone.notes(.done, style: String(voice.id.dropFirst(5)), midnight: false).map(\.pitch) }
        check(Set(tunes.map { $0.map { Int($0) } }).count == tunes.count, "each its own tune, not just its own sound: \(tunes.map { $0.map { Int($0) } })")
        let asks = ChimeVoice.tones.map { voice in ChimeTone.notes(.waiting, style: String(voice.id.dropFirst(5)), midnight: false).map(\.pitch) }
        check(asks.allSatisfy { zip($0, $0.dropFirst()).allSatisfy { $1 >= $0 } || $0.count == 4 }, "waiting never falls to an end (it asks)")

        // Which sound each place has (in a scratch domain, and a scratch sounds folder).
        let suite = "local.scratch.oyl-chimes"
        func removeFile() { try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(suite).plist") }
        removeFile()
        let defaults = UserDefaults(suiteName: suite)!
        let sounds = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-sounds-\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        try? ChimeTone.wav(done).write(to: sounds.appendingPathComponent("iconic.wav"))
        try? Data("not a sound".utf8).write(to: sounds.appendingPathComponent("notes.txt"))
        defer {
            for key in [ChimeSettings.sourcesKey, ChimeSettings.voicesKey] { defaults.removeObject(forKey: key) }
            CFPreferencesAppSynchronize(suite as CFString)
            removeFile()
            try? FileManager.default.removeItem(at: sounds)
        }
        let all = ChimeVoice.all(folder: sounds)
        check(all.first == .round && all.last == .silent && all.contains { $0.id == "file:iconic.wav" && $0.name == "iconic" }
              && !all.contains { $0.id.hasSuffix(".txt") } && all.contains { $0.id == "system:Submarine" },
              "oyl's tones, the folder's sound files (only), macOS's, and none")
        let chimes = ChimeSettings(defaults: defaults)
        chimes.saw("VS Code")
        chimes.saw("Terminal")
        chimes.saw("VS Code")
        check(chimes.sources == ["VS Code", "Terminal"], "each place once, as first seen")
        check(chimes.voice(for: "VS Code", among: all) == .round && chimes.says("VS Code") == "as everywhere else", "to begin with: oyl's low round, as everywhere else")
        chimes.step(ChimeSettings.elsewhere, by: 1, among: all)
        check(chimes.voice(for: ChimeSettings.elsewhere, among: all) == all[1] && chimes.voice(for: "Terminal", among: all) == all[1],
              "everywhere else changed: every place without its own follows")
        chimes.step("VS Code", by: 1, among: all)
        check(chimes.own("VS Code", among: all) == all[0], "a place's own, the first after as-everywhere-else")
        chimes.step("VS Code", by: -1, among: all)
        check(chimes.own("VS Code", among: all) == nil, "and back to as everywhere else")
        chimes.step("VS Code", by: -1, among: all)
        check(chimes.own("VS Code", among: all) == .silent, "round from the start to none")
        check(ChimeSettings(defaults: defaults).own("VS Code", among: all) == .silent && ChimeSettings(defaults: defaults).sources.count == 2, "kept")
        // A desktop's own.
        let writing = CurrentSpace(key: "space:w", window: nil, standard: "desktop 2", isFullscreen: false, id: 5)
        let safari = CurrentSpace(key: "space:s", window: "window:1-9", standard: "safari", isFullscreen: true, id: 6)
        check(!chimes.hasDeskSounds && chimes.desk(writing, among: all) == nil, "a desktop has none of its own to begin with")
        chimes.setDesk(writing, to: all[4])
        chimes.setDesk(safari, to: all[2])
        check(chimes.desk(writing, among: all) == all[4] && chimes.hasDeskSounds, "given its own")
        let again = CurrentSpace(key: "space:new", window: "window:1-9", standard: "safari", isFullscreen: true, id: 9)
        check(chimes.desk(again, among: all) == all[2], "a fullscreen app's, back in fullscreen (a new Space): still its")
        chimes.setDesk(writing, to: nil)
        check(chimes.desk(writing, among: all) == nil && ChimeSettings(defaults: defaults).desk(safari, among: all) == all[2], "back to its app's; kept")
        defaults.removeObject(forKey: ChimeSettings.desksKey)
        // How loud: as they always were to begin with, by tenths from a tenth to half again, kept.
        check(chimes.volume == 1 && chimes.volumeSaid == "100%", "as loud as ever to begin with")
        chimes.stepVolume(by: -3)
        check(abs(chimes.volume - 0.7) < 1e-9 && chimes.volumeSaid == "70%", "three tenths quieter: 70%")
        check(abs(ChimeSettings(defaults: defaults).volume - 0.7) < 1e-9, "kept")
        chimes.stepVolume(by: -20)
        check(abs(chimes.volume - 0.1) < 1e-9 && chimes.volumeSaid == "10%", "never quieter than a tenth (off is the switch's)")
        chimes.stepVolume(by: 30)
        check(abs(chimes.volume - 1.5) < 1e-9 && chimes.volumeSaid == "150%", "never louder than half again")
        check(abs(ChimeSettings.stepped(0.73, by: 1) - 0.8) < 1e-9, "an odd one kept: to the tenth, then on")
        defaults.set(9.0, forKey: ChimeSettings.volumeKey)
        check(abs(ChimeSettings(defaults: defaults).volume - 1.5) < 1e-9, "one out of range read back in range")
        defaults.removeObject(forKey: ChimeSettings.volumeKey)
        check(ChimeSettings(defaults: defaults).volume == 1, "none kept: as ever")
        // Past 100%, Oyl's tones louder themselves, never clipped; at 100% or less, just as made.
        for style in ChimeVoice.tones.map({ String($0.id.dropFirst(5)) }) {
            let made = ChimeTone.samples(ChimeTone.notes(.done, style: style, midnight: false))
            let peak = made.map(abs).max() ?? 0
            let loud = ChimeTone.louder(made, by: 1.5).map(abs).max() ?? 0
            check(loud > peak * 1.2 && loud <= ChimeTone.loudest + 1e-9, "\(style) at 150%: louder (\(String(format: "%.2f", peak)) to \(String(format: "%.2f", loud))), not clipped")
            check(ChimeTone.louder(made, by: 1) == made && ChimeTone.louder(made, by: 0.5) == made, "\(style) at 100% or less: as made")
        }
        check(ChimeTone.louder([0.9, -0.95], by: 1.5).map(abs).max()! <= ChimeTone.loudest + 1e-9, "one already loud: no louder than just under full")
        check(ChimeTone.louder([0, 0], by: 1.5) == [0, 0], "silence: still silence")
        let wav = ChimeTone.wav(ChimeTone.notes(.waiting, style: "round", midnight: true), louder: 1.5)
        check(wav.prefix(4) == Data("RIFF".utf8) && NSSound(data: wav) != nil, "a louder one: a sound")

        guard let folder else { return }
        let screen = CGSize(width: 1512, height: 400)
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let marksModel = MissionMarksModel()
            marksModel.theme = look
            marksModel.size = screen
            marksModel.shown = true
            marksModel.marks = MissionMark.marks(frames: frames, groups: [nil, school, school, play, nil, school, play])
            let names = ["desktop 1", "writing", "safari", "music", "mail", "notes", "photos"]
            // Every desktop's name (as Oyl's list calls them, given or not), as the app has them.
            marksModel.names = MissionName.names(frames: frames, named: [(id: "0", name: "desktop 1"), (id: "1", name: "Writing"), (id: "2", name: "CS 106B problem set and its long name"),
                                                                         (id: "3", name: "music"), (id: "4", name: "Email"), (id: "5", name: "notes"), (id: "6", name: "photos")])
            // One being typed over (right-clicked): what's typed, in the middle, a caret after it.
            marksModel.editing = "4"
            marksModel.draft = "email + cal"
            marksModel.fresh = false
            // The row shut, as it is till the pointer's over it: macOS's names, Oyl's over two.
            let shut = (0..<5).map { CGRect(x: 300 + CGFloat($0) * 110, y: 330, width: 96, height: 24) }
            let shutModel = MissionMarksModel()
            shutModel.theme = look
            shutModel.size = screen
            shutModel.shown = true
            shutModel.names = MissionName.names(frames: shut, named: [(id: "0", name: nil), (id: "1", name: "Writing"), (id: "2", name: nil),
                                                                      (id: "3", name: "CS 106B"), (id: "4", name: nil)])
            let picture = ZStack(alignment: .topLeading) {
                Color(white: look == .midnight ? 0.16 : 0.32)
                // Mission Control's row, its grey as a screenshot's own pixels have it.
                Color(red: 58 / 255, green: 58 / 255, blue: 58 / 255).frame(width: screen.width, height: 128)
                Color(red: 58 / 255, green: 58 / 255, blue: 58 / 255).frame(width: screen.width, height: 40).offset(y: 322)
                ForEach(0..<frames.count, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.55))
                        .frame(width: frames[index].width, height: frames[index].height)
                        .position(x: frames[index].midX, y: frames[index].midY)
                    // macOS's own name, under its picture.
                    Text(names[index] + " (macOS)").font(.system(size: 12, weight: .medium)).foregroundStyle(.yellow)
                        .position(x: frames[index].midX, y: frames[index].maxY + 10)
                }
                MissionMarksView(model: marksModel)
                ForEach(0..<shut.count, id: \.self) { index in
                    Text(index == 4 ? "Safari" : "Desktop \(index + 1)").font(.system(size: 12, weight: .medium)).foregroundStyle(.yellow)
                        .position(x: shut[index].midX, y: shut[index].midY)
                }
                MissionMarksView(model: shutModel)
            }
            .frame(width: screen.width, height: screen.height)
            let renderer = ImageRenderer(content: picture.transaction { $0.animation = nil; $0.disablesAnimations = true })
            guard let image = renderer.cgImage else { check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("mission-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "mission-\(name) drawn")
        }
    }
}
