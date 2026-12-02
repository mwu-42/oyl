import AppKit
import SwiftUI

/// toyl's list in Oyl, on a scratch list in a scratch folder (filled by toyl's own command, with
/// TOYL_HOME set to it, and a few fields only toyl's app writes added by hand): read as toyl's;
/// every field kept through Oyl's edits; ideas through toyl's command; timers started in toyl,
/// mirrored, paused, stopped; the inbox page's adding; tod's own list unchanged. Nothing of the user's is read or written.
@MainActor
enum ToylTest {
    static let files = FileManager.default

    /// Runs the main run loop till `done` (or `timeout`).
    @discardableResult
    static func settle(_ timeout: TimeInterval = 5, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return done()
    }

    static func json(_ url: URL) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
    }

    static func toyl(_ arguments: [String], in folder: URL) -> [String: Any]? {
        ToylCommand.run(arguments, in: folder)
    }

    /// Every key in `before` is still in `after` with the same value, but for `changing` keys;
    /// nested dictionaries and arrays of dictionaries (by id) compared the same way. What's lost
    /// or changed, by path.
    static func lost(_ before: Any, _ after: Any?, at path: String, changing: Set<String>) -> [String] {
        if let a = before as? [String: Any] {
            guard let b = after as? [String: Any] else { return [path] }
            return a.flatMap { key, value -> [String] in
                changing.contains(key) ? [] : lost(value, b[key], at: path + "." + key, changing: changing)
            }
        }
        if let a = before as? [Any], a.allSatisfy({ ($0 as? [String: Any])?["id"] != nil }) {
            guard let b = after as? [Any] else { return [path] }
            let byId = Dictionary(b.compactMap { item -> (String, Any)? in
                ((item as? [String: Any])?["id"]).map { ("\($0)", item) } }, uniquingKeysWith: { x, _ in x })
            return a.flatMap { item -> [String] in
                let id = "\((item as! [String: Any])["id"]!)"
                return lost(item, byId[id], at: path + "[\(id)]", changing: changing)
            }
        }
        guard let after else { return [path] }
        return NSDictionary(dictionary: ["v": before]).isEqual(to: ["v": after]) ? [] : [path]
    }

    /// The ideas field's reading of days, as toyl's copy reads them now (entry 5): a count is a
    /// span only with a word to say it's one; the month you're in is this one; an aim's time kept.
    static func dates() {
        let check = Harness.check
        var parts = DateComponents()
        parts.year = 2026; parts.month = 11; parts.day = 23; parts.hour = 10
        let now = IdeaQuick.calendar.date(from: parts)!
        func read(_ line: String, at: Date = now) -> IdeaQuick { IdeaQuick.parse(line, now: at, weekStart: 1) }
        let months = read("review 3 months of statements")
        check(months.target == nil && months.due == nil && months.title == "review 3 months of statements", "a count of months isn't a day: \(months)")
        let weeks = read("plan 2 weeks of meals")
        check(weeks.target == nil && weeks.title == "plan 2 weeks of meals", "nor of weeks: \(weeks)")
        check(read("finish the essay in 3 weeks").target == "2026-12-14", "in 3 weeks still is: \(read("finish the essay in 3 weeks"))")
        check(read("tidy the garage within 2 weeks").target == "2026-12-07", "within 2 weeks too")
        check(read("call grandma 3 weeks or so").target == "2026-12-14", "3 weeks or so too")
        check(read("learn the cello in a month or so").target == "2026-12-23", "a month or so too")
        let nov = read("book flights in nov")
        check(nov.target == "2026-11-23" && nov.title == "book flights", "the month you're in is now, not next year's: \(nov)")
        check(read("book flights in nov", at: IdeaQuick.calendar.date(from: DateComponents(year: 2026, month: 11, day: 3))!).target == "2026-11-15",
              "early in it, its middle")
        check(read("late nov: finish it").target == "2026-11-30", "late in this month, its end")
        check(read("taxes in oct").target == "2027-10-15", "a month that's over, next year's")
        check(read("by dec").target == "2026-12-01", "a month to come, this year's")
        let timed = read("send the draft by fri 5pm")
        check(timed.target == "2026-11-27" && timed.targetTime == "17:00" && timed.title == "send the draft", "an aim's time kept: \(timed)")
        check(read("sauna by fri").targetTime == nil, "none said, none kept")
        var line = "post it by fri 9am"
        let aim = IdeaQuick.takeAimTimed(&line, now: now, weekStart: 1)
        check(aim?.day == "2026-11-27" && aim?.time == "09:00", "takeAimTimed, as toyl's")
        var plain = "post it by fri 9am"
        check(IdeaQuick.takeAim(&plain, now: now, weekStart: 1) == "2026-11-27", "takeAim, its day")
        let due = read("essay due fri 5pm")
        check(due.due == "2026-11-27" && due.time == "17:00" && due.target == nil, "a deadline as ever")

        // What toyl writes when it says no, read.
        check(ToylCommand.refusal("toyl: a list needs a name: /list groceries\n") == "a list needs a name: /list groceries", "toyl's no read")
        check(ToylCommand.refusal("Segmentation fault\n") == nil, "not something else gone wrong")
        check(ToylCommand.refusal("") == nil && ToylCommand.refusal("toyl: ") == nil, "nor nothing")
        check(ToylCommand.added(["id": "abc", "title": "x"]) == .task("abc"), "a task's answer")
        check(ToylCommand.added(["id": "p", "made": "project", "name": "final essay", "list": "l"]) == .made("project", id: "p", name: "final essay"),
              "a project's")
        check(ToylCommand.added(["made": "list"]) == nil, "no id, nothing")
        check(ToylCommand.Added.made("project", id: "p", name: "final essay").said == "made the project “final essay”", "said: a project")
        check(ToylCommand.Added.made("timer", id: "t", name: nil).said == "timer started", "said: a timer")
    }

    /// TickTick's shorthand for days, and a day said loosely: Oyl's own reading on toyl's list
    /// (when toyl's command isn't there) means what toyl's command does, line for line.
    static func shorthand(in home: URL) {
        let check = Harness.check
        try! files.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appendingPathComponent("toyl.json")
        let lines = ["essay td", "slides tdy", "rent tmro 9am", "pay back sam yd", "review nw", "plan nm", "taxes eom", "report eow",
                     "report eonw", "budget eonm", "clean wknd", "call mom nxt fri", "trip next wk", "plan trip in 3d", "dentist in 2w",
                     "renew in 3mo", "TD Bank call", "NW corner sign", "lunch yesterday 3pm", "book flights by fri 5pm", "essay by fri",
                     "nothing dated here", "standup 9am", "due td slides", "find out when rent is due", "groceries 2moro #home",
                     "/nextfri essay", "essay /tmr", "call /fri5pm", "fix /etc/hosts", "plan /dec5", "/in3d review",
                     "essay /endofmonth", "trip /nextweek", "read /weekend", "a/b test /tomorrow"]
        let now = Date()
        for line in lines {
            guard let id = toyl(["add", "--json", line], in: home)?["id"] as? String,
                  let task = (json(file)["tasks"] as? [String: Any])?[id] as? [String: Any] else {
                check(false, "toyl added “\(line)”")
                continue
            }
            let ours = ToylQuick.parse(line, now: now, weekStart: 1)
            let theirs = (task["title"] as? String ?? "", task["due"] as? String, task["time"] as? String)
            check(ours.title == theirs.0 && ours.due == theirs.1 && ours.time == theirs.2,
                  "“\(line)”: Oyl reads \(ours.title) \(ours.due ?? "-") \(ours.time ?? "-"), toyl \(theirs.0) \(theirs.1 ?? "-") \(theirs.2 ?? "-")")
        }
        // On tod's list, tod's reading: no shorthand.
        check(TodQuick.parse("essay td", now: now).title == "essay td", "tod's reading leaves “td” in the title")
        check(ToylQuick.parse("bank #cs td", now: now).list == "cs", "the #list read as ever")
    }

    static func run() {
        let check = Harness.check
        dates()
        let scratch = files.temporaryDirectory.appendingPathComponent("oyl-toyl-\(getpid())", isDirectory: true)
        defer { try? files.removeItem(at: scratch) }
        try? files.removeItem(at: scratch)
        let home = scratch.appendingPathComponent("toyl", isDirectory: true)
        try! files.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appendingPathComponent("toyl.json")
        guard ToylCommand.tool() != nil else { check(false, "toyl's command isn't installed"); return }
        shorthand(in: scratch.appendingPathComponent("shorthand", isDirectory: true))

        // A list made by toyl itself.
        _ = toyl(["add", "--json", "essay draft fri 5pm #cs"], in: home)
        _ = toyl(["add", "--json", "call bank tomorrow 9am // ask about fees"], in: home)
        _ = toyl(["add", "--json", "laundry"], in: home)
        _ = toyl(["idea", "--json", "learn to make pasta"], in: home)
        _ = toyl(["new-list", "--json", "school", "--group", "uni", "--section", "reading"], in: home)
        check(files.fileExists(atPath: file.path), "toyl made its list in the scratch folder")
        let base = home.appendingPathComponent(".toyl.md.base")
        check(files.fileExists(atPath: base.path), "toyl keeps the toyl.md it last wrote (.toyl.md.base)")
        // And what only toyl's app writes: a calendar event, an email task, someday, an archived
        // list, notes on a list, a group, unknown fields at every level.
        var raw = json(file)
        var tasks = raw["tasks"] as! [String: Any]
        let now = Date(), ms = Int(now.timeIntervalSince1970 * 1000)
        func day(_ offset: TimeInterval) -> (String, String) {
            let date = now.addingTimeInterval(offset)
            let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return (String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!), String(format: "%02d:%02d", c.hour!, c.minute!))
        }
        func task(_ id: String, _ title: String, list: String = "inbox", column: String = "inbox-main", at offset: TimeInterval?,
                  extra: [String: Any] = [:]) {
            var entry: [String: Any] = ["id": id, "listId": list, "columnId": column, "title": title, "notes": "", "subtasks": [Any](),
                                        "done": false, "doneAt": NSNull(), "createdAt": ms - 1000, "order": 5, "updatedAt": ms - 1000,
                                        "source": "toyl", "due": NSNull(), "time": NSNull(), "mystery": ["kept": true]]
            if let offset { let (d, t) = day(offset); entry["due"] = d; entry["time"] = t }
            entry.merge(extra) { _, new in new }
            tasks[id] = entry
        }
        task("t-hour-ago", "hand in the form", at: -3600)
        task("t-two-hours", "water the plants", at: -7200)
        task("t-event", "floor meeting", at: -1800, extra: ["event": ["id": "ev1", "calendar": "c1",
             "agreed": "2026-11-23|14:00|60|floor meeting", "seen": 1795490000000]])
        task("t-follows", "dentist", at: -900, extra: ["event": ["id": "ev2", "calendar": "c1", "follows": true]])
        task("t-done", "already done", at: -600, extra: ["done": true, "doneAt": ms - 500])
        task("t-long-ago", "yesterday's thing", at: -13 * 3600)
        task("t-later", "later today", at: 3 * 3600)
        task("t-email", "pick up the package", at: -1200, extra: ["source": "email",
             "email": ["account": "a", "id": "m1", "from": "Shop", "subject": "Your package"]])
        task("t-color", "read ch. 3", at: -3000, extra: ["color": "#e0a030"])
        task("t-cal", "lab prep", at: -3600, extra: ["source": "calendar"])
        task("t-watch", "land the fix", at: -4200, extra: ["watch": ["link": "https://github.com/example/repo/pull/7", "kind": "pr",
                                                                        "since": 1795400000000, "state": "merged", "title": "fix the thing"]])
        task("t-canvas", "pset 4", at: -2400, extra: ["source": "canvas", "notes": "https://canvas.example/a/4",
             "canvas": ["id": "a4", "course": "cs 106b", "url": "https://canvas.example/a/4", "due": "2026-12-01 23:59"]])
        task("t-someday", "learn the cello", at: nil, extra: ["someday": true, "tags": ["music"], "pinned": true])
        var lists = raw["lists"] as! [Any]
        lists.append(["id": "old", "name": "old stuff", "color": "#123456", "archived": true, "notes": "from last term",
                      "columns": [["id": "old-1", "name": "to do"]]])
        raw["lists"] = lists
        lists = lists.map { item in
            guard var list = item as? [String: Any], list["id"] as? String == "inbox" else { return item }
            list["projects"] = [["id": "p1", "name": "move house", "notes": "by march"]]
            return list
        }
        raw["lists"] = lists
        task("t-in-project", "pack the books", at: nil, extra: ["project": "p1"])
        task("t-repeat", "water the fern", at: nil, extra: ["repeat": "weekly", "color": "#336699", "project": "p1", "tags": ["home"],
             "subtasks": [["id": "s-a", "title": "mist", "done": true], ["id": "s-b", "title": "turn it", "done": false]]])
        task("t-archived", "in an archived list", list: "old", column: "old-1", at: -1500)
        // toyl 12: a list with an "in progress" section, and a task in it with subtasks.
        var withProgress = raw["lists"] as! [Any]
        withProgress.append(["id": "work", "name": "work", "color": "#336633",
                             "columns": [["id": "w-todo", "name": "to do"], ["id": "w-prog", "name": "In Progress"]],
                             "projects": [["id": "wp1", "name": "launch", "color": "#aa5500"],
                                          ["id": "wp2", "name": "launch copy", "parent": "wp1", "color": "#5500aa"]]])
        raw["lists"] = withProgress
        task("t-progress", "ship it", list: "work", column: "w-prog", at: nil, extra: ["project": "wp2",
             "subtasks": [["id": "t-progress-0", "title": "tests", "done": false], ["id": "t-progress-1", "title": "notes", "done": true]]])
        raw["tasks"] = tasks
        raw["journal"] = [["id": "j1", "day": "2026-11-25", "text": "a good day", "importance": 2, "createdAt": ms, "updatedAt": ms]]
        raw["filters"] = [["id": "f1", "name": "mail", "query": "is:email"]]
        raw["timerLog"] = [["id": "x", "label": "earlier", "seconds": 60, "ended": ms - 99999, "kind": "countdown"]]
        raw["futureThing"] = ["a": 1]
        try! JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: file)
        let original = json(file)

        // Found as toyl's, not tod's.
        check(TodStore.toylFolder(environment: ["TOYL_HOME": home.path])?.standardizedFileURL.path == home.standardizedFileURL.path,
              "TOYL_HOME is honoured")
        check(TodStore.toylFolder(environment: ["TOYL_HOME": scratch.appendingPathComponent("empty").path]) == nil,
              "a folder without toyl's list isn't toyl's")
        let store = TodStore(toyl: home)
        check(settle { store.isAvailable }, "toyl's list read")
        check(store.source == .toyl, "it's toyl's list")
        check(store.toylFolder?.standardizedFileURL.path == home.standardizedFileURL.path, "and it says where")
        check(!store.hasAims, "toyl's ideas have no aims")
        let titles = Set(store.tasks.map(\.title))
        check(["essay draft", "call bank", "laundry", "learn to make pasta"].allSatisfy(titles.contains), "toyl's tasks are there")
        check(store.tasks.first { $0.id == "t-event" }?.hasEvent == true, "a task on the calendar is seen as one")
        check(store.tasks.first { $0.id == "t-email" }?.isEmail == true, "an email task is seen as one")
        check(store.tasks.first { $0.id == "t-canvas" }?.course == "cs 106b", "a Canvas assignment's course is read")
        // toyl 8 and 9: a task's own color, and one from the calendar.
        let colored = store.tasks.first { $0.id == "t-color" }
        check(colored?.color == "#e0a030" && colored?.ringColor != nil, "a task's own color is read, for its ring")
        check(store.tasks.first { $0.id == "t-email" }?.ringColor == nil, "one without: no color of its own")
        check(store.tasks.first { $0.id == "t-cal" }.map { $0.mark == "calendar" && !$0.isEmail && !$0.isCanvas } == true,
              "one from the calendar: shown as any other, with a calendar mark")
        store.edit("t-color") { $0.title = "read ch. 3 and 4" }
        store.toggle("t-color")
        let kept = (json(file)["tasks"] as? [String: Any])?["t-color"] as? [String: Any]
        check(kept?["color"] as? String == "#e0a030", "its color kept when Oyl writes it back")
        store.toggle("t-color")
        // toyl 12: checked off here as in toyl, subtasks ticked and out of "in progress"; the journal and
        // sublists' parents and colors kept; a day set by hand on one that follows its event, the event let go.
        store.toggle("t-progress")
        _ = settle { (((json(file)["tasks"] as? [String: Any])?["t-progress"] as? [String: Any])?["done"] as? Bool) == true }
        let progressed = (json(file)["tasks"] as? [String: Any])?["t-progress"] as? [String: Any]
        check(progressed?["columnId"] as? String == "w-todo", "checked off: out of in progress, to the list's first other section")
        check(((progressed?["subtasks"] as? [[String: Any]]) ?? []).allSatisfy { $0["done"] as? Bool == true }, "its subtasks ticked too")
        check(progressed?["project"] as? String == "wp2", "its sublist kept")
        let journal = (json(file)["journal"] as? [[String: Any]])?.first
        check(journal?["text"] as? String == "a good day" && (journal?["importance"] as? Int) == 2, "the journal kept whole")
        let workList = (json(file)["lists"] as? [[String: Any]])?.first { $0["id"] as? String == "work" }
        let nested = (workList?["projects"] as? [[String: Any]])?.first { $0["id"] as? String == "wp2" }
        check(nested?["parent"] as? String == "wp1" && nested?["color"] as? String == "#5500aa", "a sublist's parent and color kept")
        store.edit("t-follows", to: "dentist tomorrow")
        _ = settle { (((json(file)["tasks"] as? [String: Any])?["t-follows"] as? [String: Any])?["event"]) == nil }
        check(((json(file)["tasks"] as? [String: Any])?["t-follows"] as? [String: Any])?["event"] == nil, "a day set by hand: no longer its event's")
        check(((json(file)["tasks"] as? [String: Any])?["t-event"] as? [String: Any])?["event"] != nil, "one that doesn't follow its event: kept")

        // toyl 11: watching's gone; a watch already in the file is kept as any field Oyl doesn't know.
        store.edit("t-watch") { $0.title = "land the fix today" }
        let keptWatch = ((json(file)["tasks"] as? [String: Any])?["t-watch"] as? [String: Any])?["watch"] as? [String: Any]
        check(keptWatch?["link"] as? String == "https://github.com/example/repo/pull/7" && keptWatch?["state"] as? String == "merged"
              && (keptWatch?["since"] as? NSNumber)?.int64Value == 1795400000000, "a watch left in the file is kept whole when Oyl writes it back")
        // toyl 11: the next of a repeating task keeps its color and project, its subtasks' ids made from its own.
        store.toggle("t-repeat")
        _ = settle { ((json(file)["tasks"] as? [String: Any]) ?? [:]).values.contains { ($0 as? [String: Any])?["repeatOf"] as? String == "t-repeat" } }
        let allTasks = (json(file)["tasks"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
        let nextOne = allTasks.first { $0["repeatOf"] as? String == "t-repeat" }
        let nextId = nextOne?["id"] as? String ?? "?"
        check(nextOne?["color"] as? String == "#336699" && nextOne?["project"] as? String == "p1"
              && (nextOne?["tags"] as? [String]) == ["home"], "the next of a repeating task: its color, project and tags carried")
        let nextSubs = (nextOne?["subtasks"] as? [[String: Any]]) ?? []
        check(nextSubs.map { $0["id"] as? String ?? "" } == ["\(nextId)-0", "\(nextId)-1"] && nextSubs.allSatisfy { $0["done"] as? Bool == false },
              "its subtasks unticked, their ids made from its own")
        check(((json(file)["tasks"] as? [String: Any])?["t-repeat"] as? [String: Any])?["repeated"] as? Bool == true, "the done one marked repeated")
        check(store.lists.first { $0.id == "old" }?.isArchived == true, "an archived list is seen as one")
        let ideas = Set(store.ideas.map(\.title))
        check(ideas.contains("learn to make pasta") && ideas.contains("learn the cello"), "ideas: toyl's ideas list and someday tasks")
        check(!ideas.contains("laundry"), "but not the rest")

        // Ideas through toyl's command: read as toyl reads them ("by next month" a deadline).
        let pasta = store.addIdea("bake bread by next month")
        check(pasta != nil, "an idea added through toyl's command")
        let bread = store.tasks.first { $0.id == pasta }
        check(bread?.listId == "dump" && bread?.due != nil && bread?.target == nil, "into toyl's ideas, with a deadline, no aim")
        let rows = IdeaBoard.rows(store.ideas, now: now, aims: false)
        check(!rows.contains { $0.kind == .soon || $0.kind == .later }, "no aims among toyl's ideas")
        // Without toyl's command: the same, by Oyl's own reading, the aim a deadline.
        let fallback = store.add(title: "x", due: nil, time: nil, listId: "dump")
        check(fallback != nil, "added the built-in way too")
        settle { store.tasks.contains { $0.id == fallback?.id } }

        // Moved to another list, a task leaves its toyl project (the list keeps its projects).
        store.edit("t-in-project") { $0.listId = "dump" }
        check(settle { ((json(file)["tasks"] as? [String: Any])?["t-in-project"] as? [String: Any])?["listId"] as? String == "dump" },
              "moved to another list")
        check(((json(file)["tasks"] as? [String: Any])?["t-in-project"] as? [String: Any])?["project"] == nil, "and out of its project")
        let inbox = (json(file)["lists"] as? [[String: Any]] ?? []).first { $0["id"] as? String == "inbox" }
        check((inbox?["projects"] as? [[String: Any]])?.first?["name"] as? String == "move house", "the list's projects kept")

        // Oyl's own edits keep every field.
        let essay = store.tasks.first { $0.title == "essay draft" }!
        store.edit(essay.id) { $0.title = "essay final draft" }
        store.toggle("t-later")
        store.edit("t-someday") { $0.notes = "a note" }
        settle(2) { false }
        let edited = json(file)
        let missing = lost(original, edited, at: "", changing: ["updatedAt", "title", "done", "doneAt", "notes", "tasks", "timers"])
        check(missing.isEmpty, "toyl's top-level fields kept: \(missing.prefix(5))")
        let editedTasks = edited["tasks"] as! [String: Any], originalTasks = original["tasks"] as! [String: Any]
        let taskLoss = originalTasks.filter { !["t-in-project", "t-progress", "t-follows"].contains($0.key) }.flatMap { id, entry in
            lost(entry, editedTasks[id], at: id, changing: ["updatedAt", "title", "done", "doneAt", "notes"])
        }
        check(taskLoss.isEmpty, "every task's fields kept: \(taskLoss.prefix(5))")
        let essayAfter = editedTasks[essay.id] as? [String: Any]
        check(essayAfter?["title"] as? String == "essay final draft", "the edit's there")
        check((essayAfter?["updatedAt"] as? NSNumber)?.intValue ?? 0 > (originalTasks[essay.id] as? [String: Any])?["updatedAt"] as? Int ?? 0,
              "and toyl's updatedAt moved on")
        check((essayAfter?["tags"] as? [String]) == ["cs"], "its tags kept")
        check((editedTasks["t-later"] as? [String: Any])?["done"] as? Bool == true, "checked off")
        let made = editedTasks[fallback?.id ?? ""] as? [String: Any]
        check(made?["source"] as? String == "oyl" && made?["updatedAt"] != nil, "one Oyl makes says it's Oyl's, as toyl's do")
        // A #name with no list: a list with one section.
        _ = store.add("read chapter 4 #philosophy")
        settle { (json(file)["lists"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "philosophy" } }
        let philosophy = (json(file)["lists"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "philosophy" }
        check((philosophy?["columns"] as? [Any])?.count == 1, "a new list has one section, as toyl's do")

        // Timers: started in toyl, mirrored, changed and stopped here.
        let suite = "local.oyl.test.toyl.\(getpid())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let timers = TimerStore(defaults: defaults, chime: {}, tap: {})
        let mirroring = store.$toylTimers.sink { mirrored in MainActor.assumeIsolated { timers.mirror(mirrored) } }
        timers.onMirroredChange = { change in store.saveToylTimer(change) }
        timers.startsElsewhere = { duration, label, pin in store.startToylTimer(duration: duration, label: label, pin: pin) }
        timers.start(duration: 30 * 60, label: "laundry", pin: false)
        timers.start(duration: 600, label: "tea", pin: true)
        check(settle { timers.timers.count == 2 }, "both show here, from toyl's file")
        settle(1) { false }
        var saved = (json(file)["timers"] as? [[String: Any]]) ?? []
        let laundry = saved.first { $0["label"] as? String == "laundry" }
        let laundryTask = store.tasks.first { $0.title == "laundry" }?.id
        check(laundry?["duration"] as? Int == 1800 && laundry?["kind"] as? String == "countdown", "in toyl's file: a half-hour countdown")
        check(laundry?["oyl"] as? Bool == true && laundry?["pin"] as? Bool == false, "Oyl's to ring, not held")
        check(laundry?["task"] as? String == laundryTask, "on its task")
        check(saved.first { $0["label"] as? String == "tea" }?["pin"] as? Bool == true, "the pinned one held")
        check(timers.focused.map { id in saved.contains { $0["id"] as? String == id.uuidString && $0["label"] as? String == "tea" } } == true,
              "and held on the notch")
        check(defaults.data(forKey: "timers").map { (try? JSONDecoder().decode([ReminderTimer].self, from: $0))?.isEmpty } == true,
              "toyl's aren't kept in Oyl's own")
        // One toyl starts itself.
        _ = toyl(["timer", "start", "call bank", "10m", "--json"], in: home)
        store.readNow()
        check(settle { timers.timers.count == 3 }, "toyl's own shows too")
        check(settle { ((json(file)["timers"] as? [[String: Any]]) ?? []).allSatisfy { $0["oyl"] as? Bool == true } },
              "marked as shown here, so toyl leaves the ringing to Oyl")
        // Paused here.
        let laundryId = timers.timers.first { $0.label == "laundry" }!.id
        timers.togglePause(laundryId)
        check(settle { ((json(file)["timers"] as? [[String: Any]]) ?? []).first { $0["id"] as? String == laundryId.uuidString }?["pausedLeft"] != nil },
              "paused in toyl's file")
        saved = (json(file)["timers"] as? [[String: Any]]) ?? []
        check(saved.first { $0["id"] as? String == laundryId.uuidString }?["endsAt"] == nil, "no end while it's paused")
        // Stopped after running a while: off toyl's list, logged, its time on its task.
        store.saveToylTimer(.stopped(laundryId, worked: 95))
        timers.cancel(laundryId)
        check(settle { !(((json(file)["timers"] as? [[String: Any]]) ?? []).contains { $0["id"] as? String == laundryId.uuidString }) },
              "stopped: gone from toyl's file")
        let log = (json(file)["timerLog"] as? [[String: Any]]) ?? []
        check(log.first?["label"] as? String == "laundry" && log.contains { $0["label"] as? String == "earlier" }, "logged first, the old log kept")
        let spent = ((json(file)["tasks"] as? [String: Any])?[laundryTask ?? ""] as? [String: Any])?["spent"] as? Int
        check((spent ?? 0) >= 95, "its time on its task (\(spent ?? -1) s)")
        check(settle { !timers.timers.contains { $0.id == laundryId } }, "and off the notch")
        // Gone from toyl: off the notch.
        _ = toyl(["timer", "stop", "call bank", "--json"], in: home)
        store.readNow()
        check(settle { !timers.timers.contains { $0.label == "call bank" } }, "one stopped in toyl goes from the notch")
        mirroring.cancel()

        // The inbox page: through toyl's quick add, into toyl's inbox, at the top.
        var dentist: String?
        if case .task(let id)? = store.addToInbox("call the dentist tomorrow 3pm") { dentist = id }
        check(dentist != nil, "a task added to the inbox through toyl's command")
        let added = store.tasks.first { $0.id == dentist }
        check(added?.listId == "inbox" && added?.time == "15:00" && added?.due != nil && added?.title == "call the dentist",
              "read as toyl reads it, into the inbox")
        check(store.inbox.first?.id == dentist, "at the top of the inbox")
        check(store.inbox.allSatisfy { $0.listId == "inbox" && !$0.done }, "the inbox is its open tasks")
        check(store.addToInbox("   ") == nil, "nothing to add, nothing added")
        // Oyl's own add, as when toyl's command isn't there: toyl's reading of the days.
        let owed = store.add("taxes eom")
        check(owed?.title == "taxes" && owed?.due != nil && owed?.due == ToylQuick.parse("taxes eom").due,
              "Oyl's own add on toyl's list reads its shorthand (\(owed?.title ?? "-") \(owed?.due ?? "-"))")
        if let owed { store.delete(owed.id) }

        // A slash word first makes something else (toyl's sync entry 4).
        let before = store.tasks.count
        let groceries = store.addToInbox("/list groceries")
        if case .made("list", let id, "groceries")? = groceries {
            check(settle { (json(file)["lists"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == id && $0["name"] as? String == "groceries" } },
                  "/list makes a list in toyl's file")
        } else { check(false, "/list made a list: \(String(describing: groceries))") }
        check(groceries?.said == "made the list “groceries”", "and says so: \(groceries?.said ?? "nothing")")
        let group = store.addToInbox("/group school")
        check({ if case .made("group", _, "school")? = group { return true }; return false }(), "/group makes a group")
        let filter = store.addToInbox("/filter #cs due:week")
        check({ if case .made("filter", _, "#cs due:week")? = filter { return true }; return false }(), "/filter makes a filter, its query its name")
        check(filter?.said == "made the filter “#cs due:week”", "and says so")
        let timer = store.addToInbox("/timer 25m")
        check({ if case .made("timer", _, nil)? = timer { return true }; return false }(), "/timer alone starts a timer")
        check(timer?.said == "timer started", "and says so")
        check(settle { ((json(file)["timers"] as? [[String: Any]]) ?? []).contains { $0["duration"] as? Int == 1500 } }, "a 25-minute timer in toyl's file")
        let noName = store.addToInbox("/list")
        check(noName == .refused("a list needs a name: /list groceries"), "/list with no name: toyl's no, its words: \(String(describing: noName))")
        check(noName?.said == "a list needs a name: /list groceries", "said as toyl says it")
        let event = store.addToInbox("/event lunch fri")
        check({ if case .refused(let why)? = event { return why.contains("toyl cal add") }; return false }(), "/event: toyl says where events go")
        store.readNow()
        settle(1) { false }
        check(!store.tasks.contains { $0.title.hasPrefix("/") }, "no task made of a slash word toyl said no to, or made something of")
        check(store.tasks.count == before, "nothing added as a task (\(before) then \(store.tasks.count))")
        let essayTimer = store.addToInbox("/timer 25m essay")
        check({ if case .task? = essayTimer { return true }; return false }(), "/timer with a title is still a task")
        check(essayTimer?.said == nil, "which says nothing, being in the list")

        // A task tied to its event, moved here: toyl's record of where they last agreed is left
        // alone (toyl sees the change), and a Canvas task's own date likewise (entry 5).
        store.edit("t-event") { $0.due = "2026-12-24"; $0.time = "10:30" }
        store.edit("t-canvas") { $0.due = "2026-12-03" }
        check(settle { ((json(file)["tasks"] as? [String: Any])?["t-event"] as? [String: Any])?["due"] as? String == "2026-12-24" },
              "the linked task moved")
        let movedEvent = ((json(file)["tasks"] as? [String: Any])?["t-event"] as? [String: Any])?["event"] as? [String: Any]
        check(movedEvent?["agreed"] as? String == "2026-11-23|14:00|60|floor meeting", "its event's agreed left alone")
        check((movedEvent?["seen"] as? NSNumber)?.int64Value == 1795490000000, "and seen")
        check(movedEvent?["id"] as? String == "ev1" && movedEvent?["calendar"] as? String == "c1", "and the rest of the link")
        let movedCanvas = ((json(file)["tasks"] as? [String: Any])?["t-canvas"] as? [String: Any])?["canvas"] as? [String: Any]
        check(movedCanvas?["due"] as? String == "2026-12-01 23:59", "Canvas's own date left alone")
        // toyl's own files there are left alone too.
        check(files.fileExists(atPath: base.path), "toyl's .toyl.md.base still there after Oyl's edits")

        // The whole file, through all of that: every field it had is still there.
        let end = json(file)
        let finalLoss = lost(original, end, at: "", changing: ["updatedAt", "title", "done", "doneAt", "notes", "timers", "timerLog",
                                                              "due", "time", "spent", "lists", "tasks"])
        check(finalLoss.isEmpty, "top level kept: \(finalLoss.prefix(5))")
        let endTasks = end["tasks"] as! [String: Any]
        let endLoss = originalTasks.filter { !["t-in-project", "t-progress", "t-follows"].contains($0.key) }.flatMap { id, entry in
            lost(entry, endTasks[id], at: id, changing: ["updatedAt", "title", "done", "doneAt", "notes", "due", "time", "spent"])
        }
        check(endLoss.isEmpty, "every task kept: \(endLoss.prefix(5))")
        let listLoss = lost(original["lists"]!, end["lists"], at: "lists", changing: [])
        check(listLoss.isEmpty, "every list kept: \(listLoss.prefix(5))")
        check(end["toyl"] as? Int == 1 && end["futureThing"] != nil && end["filters"] != nil, "toyl's own keys kept")
        // Laid out as toyl lays it out: pretty, sorted keys, unescaped slashes.
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        check(text.hasPrefix("{\n  \"") && !text.contains("\\/"), "written as toyl writes it")
        check(files.fileExists(atPath: home.appendingPathComponent("toyl.backup.json").path), "toyl's backup's there")

        // tod's list as it was: three lanes for a new list, no toyl fields.
        let todRoot = scratch.appendingPathComponent("tod", isDirectory: true)
        try! files.createDirectory(at: todRoot.appendingPathComponent("data"), withIntermediateDirectories: true)
        let todState: [String: Any] = ["version": 3, "lists": [["id": "inbox", "name": "Inbox", "columns": [["id": "c1", "name": "To do"]]],
                                                              ["id": "dump", "name": "Brain dump", "kind": "dump", "columns": [["id": "u", "name": "Unsorted"]]]],
                                       "tasks": [String: Any](), "settings": ["weekStart": 1]]
        let todFile = todRoot.appendingPathComponent("data/state.json")
        try! JSONSerialization.data(withJSONObject: todState, options: [.prettyPrinted, .sortedKeys]).write(to: todFile)
        let tod = TodStore(root: todRoot, port: nil)
        check(settle { tod.isAvailable }, "tod's list read")
        check(tod.source == .tod && tod.hasAims && tod.toylFolder == nil, "it's tod's: aims, no toyl")
        let todIdea = tod.addIdea("sauna by next month")
        check(settle { tod.tasks.contains { $0.id == todIdea } }, "an idea in tod's brain dump, the built-in way")
        check(tod.tasks.first { $0.id == todIdea }?.target != nil, "with an aim, as tod's have")
        _ = tod.add("plan trip #travel")
        check(settle { (json(todFile)["lists"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "travel" } }, "a new tod list")
        let travel = (json(todFile)["lists"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "travel" }
        check((travel?["columns"] as? [Any])?.count == 3, "with tod's three lanes")
        let todTasks = (json(todFile)["tasks"] as? [String: Any] ?? [:]).values.compactMap { $0 as? [String: Any] }
        check(todTasks.allSatisfy { $0["source"] == nil && $0["updatedAt"] == nil }, "and none of toyl's fields")
        check(tod.startToylTimer(duration: 60, label: "x", pin: false) == nil, "no toyl timers on tod's list")
        var trip: String?
        if case .task(let id)? = tod.addToInbox("book flights fri") { trip = id }
        // Without toyl, a slash word's just words: a task, as tod reads it.
        var slash: String?
        if case .task(let id)? = tod.addToInbox("/list groceries") { slash = id }
        check(settle { tod.tasks.contains { $0.id == slash && $0.title == "/list groceries" } }, "with tod, a slash word's left be (a task)")
        check(settle { tod.inbox.contains { $0.id == trip } }, "into tod's inbox, the built-in way")
        check(tod.tasks.first { $0.id == trip }?.due != nil, "its day read")
    }

    /// Pictures of the inbox page, in both looks, on a scratch toyl list.
    static func render(to folder: String) {
        let scratch = files.temporaryDirectory.appendingPathComponent("oyl-inbox-\(getpid())", isDirectory: true)
        defer { try? files.removeItem(at: scratch) }
        try? files.createDirectory(at: scratch, withIntermediateDirectories: true)
        for line in ["/list cs", "/list groceries", "return library books", "call the dentist tomorrow 3pm", "essay draft fri 5pm #cs",
                     "pay rent yesterday", "buy stamps",
                     "problem set 4 mon #cs", "read chapter 7 #cs", "milk #groceries", "eggs #groceries", "bread #groceries"] {
            _ = toyl(["add", "--json", line], in: scratch)
        }
        let store = TodStore(toyl: scratch)
        guard settle(until: { store.isAvailable }) else { Harness.check(false, "no scratch list"); return }
        let all = store.allLists
        Harness.check(all.count >= 2 && !all.contains { $0.list.id == "inbox" || $0.list.isDump } && all.allSatisfy { !$0.tasks.isEmpty },
                      "toyl's all: the lists out, not the inbox or the ideas, each with its open tasks (\(all.map(\.list.name)))")
        Harness.check(InboxLayout.allHeight(all, open: []) == 10 + 18 + CGFloat(all.count) * Layout.ideaRowHeight
                      && InboxLayout.allHeight(all, open: [all[0].list.id]) > InboxLayout.allHeight(all, open: []), "shut, a row a list; opened, its tasks too")
        let first = all.first?.list.id ?? ""
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let view = VStack(spacing: 20) {
                InboxLayout(tod: store, draft: LocalState(""), editing: false, listHeight: 400, resign: {}, open: .constant([]))
                InboxLayout(tod: store, draft: LocalState("water the plants"), editing: true, listHeight: 400, resign: {}, open: .constant([first]))
            }
            .frame(width: 440)
            .padding(.vertical, 12)
            .background(look == .midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            guard let image = renderer.cgImage else { Harness.check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-inbox.png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            Harness.check(files.fileExists(atPath: url.path), "\(name) drawn")
        }
    }
}
