import AppKit
import SwiftUI

/// Claude's 5-hour window on the notch: what Claude Code's /usage says, read; the closed notch's
/// wing for it, and when it gives way; and pictures of it in both looks. Nothing's run.
@MainActor
enum ClaudeLimitTest {
    static func run(render folder: String?) {
        let check = Harness.check
        // A bar's pointed at only on the bar: four 25-wide slots in 100, 84 tall; the second a tenth of the tallest.
        let bars = [84.0, 8.4, 0, 42], area = CGSize(width: 100, height: 84)
        check(ClaudeGraph.touched(CGPoint(x: 12, y: 10), in: area, sums: bars, peak: 84) == 0, "on the tallest: it")
        check(ClaudeGraph.touched(CGPoint(x: 37, y: 30), in: area, sums: bars, peak: 84) == nil, "over a short one, in the space above it: none")
        check(ClaudeGraph.touched(CGPoint(x: 37, y: 80), in: area, sums: bars, peak: 84) == 1, "on the short one: it")
        check(ClaudeGraph.touched(CGPoint(x: 62, y: 83), in: area, sums: bars, peak: 84) == nil, "an empty slot: none")
        check(ClaudeGraph.touched(CGPoint(x: 75.5, y: 80), in: area, sums: bars, peak: 84) == nil, "the gap between two: none")
        check(ClaudeGraph.touched(CGPoint(x: 87, y: 45), in: area, sums: bars, peak: 84) == 3, "half height, just inside it: it")

        // What Claude used without you: a run no one's at, or long after your last prompt.
        let prompt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        check(TranscriptReader.isWithoutYou(entrypoint: "sdk-cli", at: prompt, lastPrompt: prompt), "claude -p: without you")
        check(!TranscriptReader.isWithoutYou(entrypoint: "claude-vscode", at: prompt.addingTimeInterval(600), lastPrompt: prompt), "ten minutes after you: yours")
        check(TranscriptReader.isWithoutYou(entrypoint: "cli", at: prompt.addingTimeInterval(3600), lastPrompt: prompt), "an hour after: without you")
        check(!TranscriptReader.isWithoutYou(entrypoint: "cli", at: prompt.addingTimeInterval(36_000), lastPrompt: nil), "no prompt known (from before they were marked): yours")
        // And read so from a made-up transcript (in a scratch folder): a prompt, a reply 5 minutes on, one 50, and a headless one.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-away-\(UUID().uuidString)", isDirectory: true)
        let project = scratch.appendingPathComponent("-tmp-away", isDirectory: true)
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter()
        let readAt = Date(), asked = readAt.addingTimeInterval(-3 * 3600)
        func reply(_ id: String, at time: Date, entry: String, tokens: Int) -> String {
            #"{"type":"assistant","sessionId":"s1","entrypoint":"\#(entry)","timestamp":"\#(iso.string(from: time))","message":{"id":"\#(id)","model":"claude-opus-5-5","usage":{"input_tokens":\#(tokens),"output_tokens":0}}}"#
        }
        let lines = [#"{"type":"user","sessionId":"s1","entrypoint":"cli","origin":{"kind":"human"},"timestamp":"\#(iso.string(from: asked))","message":{"role":"user","content":"look at the usage"}}"#,
                     reply("a", at: asked.addingTimeInterval(300), entry: "cli", tokens: 100),
                     reply("b", at: asked.addingTimeInterval(3000), entry: "cli", tokens: 40),
                     reply("c", at: asked.addingTimeInterval(60), entry: "sdk-cli", tokens: 7)]
        try? (lines.joined(separator: "\n") + "\n").write(to: project.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)
        let readBack = TranscriptReader(roots: { [(account: "", folder: scratch)] }).refresh(now: readAt)
        let away = readBack.accounts[""]?.hoursWithoutYou.reduce(0, +), all = readBack.accounts[""]?.hours.reduce(0, +)
        check(all == 147 && away == 47, "read: 147 tokens, 47 of them without you (\(String(describing: all)), \(String(describing: away)))")
        try? FileManager.default.removeItem(at: scratch)

        // One account's alone, on the year's grid: another computer's under an account no one here has goes with the first's.
        let pair = [ClaudeAccount.default, ClaudeAccount(name: "personal", folder: URL(fileURLWithPath: "/tmp/none"))]
        let days = ["2026-12-01": ["school": 5, "personal": 7], "2026-12-02": ["personal": 3], "2026-12-03": ["pc": 2]]
        check(ClaudeUsageRows.history(days, of: pair, at: 1) == ["2026-12-01": ["personal": 7], "2026-12-02": ["personal": 3]],
              "personal's alone: its days only")
        check(ClaudeUsageRows.history(days, of: pair, at: 0) == ["2026-12-01": ["school": 5], "2026-12-03": ["pc": 2]],
              "school's alone, with a name no account has")
        var calendar = Calendar(identifier: .gregorian)
        let la = TimeZone(identifier: "America/Los_Angeles")!
        calendar.timeZone = la
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
        }
        let said = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 87% used · resets Nov 23 at 11:09pm (America/Los_Angeles)

        What's contributing to your usage?
        Last 24h · 1551 requests · 5 sessions
          91%  Start fresh when you switch tasks · run /clear
        """
        let now = at(23, 22, 30)
        let read = ClaudeLimit.parse(said, now: now)
        check(read?.percent == 87, "the session's figure, not the others: \(read?.percent ?? -1)")
        check(read?.resets == at(23, 23, 9), "when it resets, in its own time zone: \(read?.resets.map { "\($0)" } ?? "none")")
        check(read?.isCurrent(at: now) == true && read?.isCurrent(at: at(23, 23, 10)) == false, "current till it resets")
        let timeOnly = ClaudeLimit.parse("Current session: 4% used · resets 3am", now: at(23, 22, 30))
        check(timeOnly?.percent == 4, "just a time: read")
        if let resets = timeOnly?.resets {
            check(Calendar.current.component(.hour, from: resets) == 3 && resets > at(23, 22, 30), "just a time already gone today: tomorrow's")
        } else {
            check(false, "just a time: when")
        }
        check(ClaudeLimit.parse("Current session: 100% used", now: now)?.resets == nil, "no reset said: none")
        check(ClaudeLimit.parse("Current session: 112% used · resets Jan 2 at 1am (America/Los_Angeles)",
                                now: calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!)?.resets
              == calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 1)), "over the limit, and a reset in the new year")
        check(ClaudeLimit.parse("Hello! How can I help you today?", now: now) == nil, "not a usage report: nothing")
        // The week's limit, on its own line under the session's (a personal plan's has one).
        let weekly = ClaudeLimit.parse("""
        Current session: 65% used · resets Nov 23 at 9:30pm (America/Los_Angeles)
        Current week (all models): 77% used · resets Nov 25 at 1pm (America/Los_Angeles)
        """, now: at(23, 18, 0))
        check(weekly?.percent == 65 && weekly?.week?.percent == 77, "the session's and the week's, each its own: \(weekly?.percent ?? -1), \(weekly?.week?.percent ?? -1)")
        check(weekly?.week?.resets == at(25, 13, 0), "the week's reset, in its own time zone")
        check(weekly?.weekIfCurrent(at: at(25, 12, 0)) != nil && weekly?.weekIfCurrent(at: at(25, 14, 0)) == nil, "the week's shown till it resets")
        check(read?.week == nil, "no week's line (school's has none): no week")
        let tuesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 13))!
        check(ClaudeLimit.weekResets(tuesday, calendar: calendar).hasPrefix("Tue") && ClaudeLimit.weekResets(tuesday, calendar: calendar).hasSuffix("1 PM"),
              "the week's reset, short: \(ClaudeLimit.weekResets(tuesday, calendar: calendar))")
        check(ClaudeLimit.weekResets(tuesday.addingTimeInterval(30 * 60), calendar: calendar).contains("1:30"), "off the hour, with its minutes")
        if let week = weekly?.week {
            check(ClaudeLimit.describe(week, account: .default).hasPrefix("77% of your \(ClaudeAccount.default.name) account's weekly limit used · resets "),
                  "the week's hint: \(ClaudeLimit.describe(week, account: .default))")
        }
        check(ClaudeLimit.parse("Weekly: 40% used\n", now: now) == nil, "another window's figure isn't the session's")
        // No window going (no prompt since the last ended): /usage reports with no session line.
        let idle = ClaudeLimit.parse("""
        You are currently using your subscription to power your Claude Code usage

        What's contributing to your usage?
        Approximate · sessions on this machine only · shares overlap
        """, now: now)
        check(idle?.going == false && idle?.percent == 0 && idle?.resets == nil, "a report with no session line: none going, 0% (not a misread, so not asked only hourly)")
        check(idle.map(ClaudeLimit.short)?.hasPrefix("no window going") == true, "said as none going: \(idle.map(ClaudeLimit.short) ?? "nil")")
        let idleWeek = ClaudeLimit.parse("""
        You are currently using your subscription to power your Claude Code usage
        Current week (all models): 95% used · resets Nov 25 at 1pm (America/Los_Angeles)
        """, now: now)
        check(idleWeek?.going == false && idleWeek?.week?.percent == 95, "none going, and the week's still read")
        check(read?.going == true, "with a session line: going")
        // What Claude Code kept in .claude.json, read when /usage doesn't say (offline).
        let kept = Data(#"""
        {"oauthAccount": {"x": 1}, "cachedUsageUtilization": {"fetchedAtMs": 1797930092778, "utilization": {
          "five_hour": {"utilization": 41, "utilization_precise": 40.6, "resets_at": "2026-12-22T13:50:00+00:00"},
          "seven_day": {"utilization": 60, "resets_at": "2026-12-23T21:00:00+00:00"}, "limits": []}}}
        """#.utf8)
        let fetched = Date(timeIntervalSince1970: 1797930092.778)
        let keptRead = ClaudeLimit.cached(kept, now: fetched)
        check(keptRead?.percent == 41 && keptRead?.going == true && keptRead?.at == fetched
              && keptRead?.resets == Date(timeIntervalSince1970: 1797947400), "kept: the window's figure, its reset, and when it was fetched")
        check(keptRead?.week?.percent == 60, "kept: the week's too")
        let keptLater = ClaudeLimit.cached(kept, now: fetched.addingTimeInterval(6 * 3600))
        check(keptLater?.going == false && keptLater?.percent == 0, "kept, but past its reset: none going")
        check(ClaudeLimit.cached(Data(#"{"oauthAccount": {}}"#.utf8)) == nil && ClaudeLimit.cached(Data("not json".utf8)) == nil,
              "nothing kept, or not json: nothing")
        if let read {
            check(ClaudeLimit.describe(read).hasPrefix("87% of Claude's 5-hour window used · resets "), "said on the notch's hint: \(ClaudeLimit.describe(read))")
        }

        if let read { check(ClaudeLimit.short(read).hasPrefix("87% used · resets "), "said on the usage page: \(ClaudeLimit.short(read))") }
        check(Layout.activitySystemHeight == 112 && Layout.activityHeight == 134, "the computer page: five rows")
        let sensed = Thermals.pick([("PMU tdie1", 50), ("PMU tdie2", 52), ("PMU2 tdie1", 48), ("PMU tdev1", -22), ("PMU tdie9", -22),
                                    ("gas gauge battery", 39), ("gas gauge battery", 35), ("NAND CH0 temp", 44)])
        check(sensed.chip == 50 && sensed.battery == 37, "the dies on average, the battery's, past reason left out: \(sensed)")
        check(Thermals.pick([("NAND CH0 temp", 44)]) == Thermals.Reading(chip: nil, battery: nil), "no sensors of either: none")
        check(Thermals.fraction(30) == 0 && Thermals.fraction(65) == 0.5 && Thermals.fraction(140) == 1, "its meter, cool to hot")

        // On the bar: what's left.
        let used19 = ClaudeLimit.Reading(percent: 19, resets: at(24, 3, 9), at: now)
        check(BarLimitView.says(used19) == "81% left" && BarLimitView.left(ClaudeLimit.Reading(percent: 112, resets: nil, at: now)) == 0,
              "what's left, never under none")
        check(BarLimitView.tint(81, theme: .standard) == .white && BarLimitView.tint(15, theme: .standard) != .white
              && BarLimitView.tint(3, theme: .standard) != BarLimitView.tint(15, theme: .standard), "white, amber under 20% left, coral under 5%")
        let barModel = BarLimitModel()
        barModel.windows = [BarLimitView.Window(reading: used19)]
        check(BarLimitView.width(barModel) > 60 && BarLimitView.width(barModel) < 140, "a small piece of the bar: \(BarLimitView.width(barModel))")

        // Two accounts: found, run as each, and told apart.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-accounts-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: home)
        defer { try? FileManager.default.removeItem(at: home) }
        func signIn(_ name: String, json: String?) {
            let url = home.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if let json { try? json.write(to: url.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8) }
        }
        signIn(".claude", json: nil)
        check(ClaudeAccount.all(home: home) == [.default], "just Claude Code's own: one")
        signIn(".claude-personal", json: #"{"oauthAccount":{"accountUuid":"x"},"numStartups":3}"#)
        signIn(".claude-accounts", json: nil)
        signIn(".claude-unsigned", json: #"{"numStartups":1}"#)
        signIn(".claude-", json: #"{"oauthAccount":{"accountUuid":"y"}}"#)
        let found = ClaudeAccount.all(home: home)
        check(found.map(\.name) == ["school", "personal"], "Claude Code's own, then each folder that's signed in: \(found.map(\.name))")
        let personal = found.last!
        check(personal.initial == "P" && ClaudeAccount.default.initial == "S" && personal.folder?.lastPathComponent == ".claude-personal"
              && personal.id != ClaudeAccount.default.id, "named and told apart")
        let base = ["PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": "/somewhere"]
        check(ClaudeCode.environment(base, account: .default)["CLAUDE_CONFIG_DIR"] == nil
              && ClaudeCode.environment(base, account: .default)["PATH"] == "/usr/bin", "Claude Code's own: run with no CLAUDE_CONFIG_DIR")
        check(ClaudeCode.environment(base, account: personal)["CLAUDE_CONFIG_DIR"] == personal.folder?.path
              && ClaudeCode.environment(base, account: personal)["NO_COLOR"] == "1", "another: run with its folder")
        let both = [ClaudeAccount.default, personal]
        let used5 = ClaudeLimit.Reading(percent: 5, resets: at(24, 3, 9), at: now)
        let used2 = ClaudeLimit.Reading(percent: 2, resets: at(24, 3, 39), at: now)
        let windows = BarLimitView.windows(of: both, readings: [ClaudeAccount.default.id: used5, personal.id: used2], now: now)
        check(windows.map(\.initial) == ["S", "P"] && windows.map(\.mark) == [0, 1], "on the bar: each, by its initial")
        check(BarLimitView.says(windows) == "S 95%  P 98% left", "said: \(BarLimitView.says(windows))")
        let stale = ClaudeLimit.Reading(percent: 50, resets: at(23, 20), at: at(23, 16))
        let one = BarLimitView.windows(of: both, readings: [ClaudeAccount.default.id: stale, personal.id: used2], now: now)
        check(one.map(\.initial) == ["P"] && BarLimitView.says(one) == "P 98% left", "one whose window's over: just the other, still named")
        check(BarLimitView.windows(of: [.default], readings: [ClaudeAccount.default.id: used5], now: now).map(\.initial) == [nil]
              && BarLimitView.says(BarLimitView.windows(of: [.default], readings: [ClaudeAccount.default.id: used5], now: now)) == "95% left",
              "one account: as ever")
        check(BarLimitView.windows(of: both, readings: [:], now: now).isEmpty, "nothing read: nothing on the bar")
        let twoModel = BarLimitModel()
        twoModel.windows = windows
        check(BarLimitView.width(twoModel) > BarLimitView.width(barModel) && BarLimitView.width(twoModel) < 200, "two: wider, still small: \(BarLimitView.width(twoModel))")
        check(ClaudeWindowRow.hue(0) != ClaudeWindowRow.hue(1) && ClaudeWindowRow.hue(0) != ActivityPage.tint, "school's cardinal, personal's blue, neither the computer's pink")
        let paled = NSColor(ClaudeWindowRow.color(0, theme: .midnight)).usingColorSpace(.sRGB)!
        check(paled.redComponent - paled.greenComponent > 0.35, "in Midnight's, the cardinal still red, not pink: \(paled)")

        // Claude's graph: how far back, and its bars.
        var series = TokenUsage.Series()
        series.hours[TokenUsage.hours - 15] = 1000; series.hoursSpend[TokenUsage.hours - 15] = 0.5; series.hoursOutput[TokenUsage.hours - 15] = 80
        series.hours[TokenUsage.hours - 30] = 2500
        series.daily[TokenUsage.days - 1] = 1000; series.daily[TokenUsage.days - 3] = 4000; series.daily[0] = 9000
        series.dailySpend[TokenUsage.days - 1] = 0.5; series.dailyOutput[TokenUsage.days - 1] = 80
        check(ClaudeSpan.today.values(series, spent: false).count == 24 && ClaudeSpan.today.values(series, spent: true)[9] == 0.5,
              "24 hours: by the hour, this one last")
        check(ClaudeSpan.today.values(series, spent: false, page: 1)[18] == 2500 && ClaudeSpan.today.sums(series, page: 1).tokens == 2500
              && ClaudeSpan.today.sums(series).tokens == 1000, "a page back: the 24 hours before")
        check(ClaudeSpan.today.pages == 30 && ClaudeSpan.week.pages == 5 && ClaudeSpan.month.pages == 1, "as many pages back as are kept")
        check(ClaudeSpan.week.values(series, spent: false, page: 4) == [0, 0, 0, 0, 0, 9000, 0], "the oldest week, partly before what's kept")
        check(ClaudeSpan.today.peak([series], spent: false) == 2500 && ClaudeSpan.week.peak([series, series], spent: false) == 18000,
              "one height for every page, all the accounts together")
        var paging = GraphPaging()
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 12, height: 1), began: true), pages: 5)
        check(paging.page == 0, "a little way across: not yet")
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 24, height: 2)), pages: 5)
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 80, height: 0)), pages: 5)
        check(paging.page == 1, "fingers right: back one, however far they go")
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 90, height: 0), isMomentum: true), pages: 5)
        paging.scrolled(ScrollInput(fingerDelta: .zero, ended: true), pages: 5)
        check(paging.page == 1, "nor for the glide after")
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 4, height: 40), began: true), pages: 5)
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 30, height: 60)), pages: 5)
        check(paging.page == 1, "mostly up or down: not across")
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: -40, height: 0), began: true), pages: 5)
        check(paging.page == 0, "fingers left: on again")
        paging.scrolled(ScrollInput(fingerDelta: CGSize(width: -60, height: 0), began: true), pages: 5)
        check(paging.page == 0, "never past the latest")
        for _ in 0..<9 { paging.scrolled(ScrollInput(fingerDelta: CGSize(width: 8, height: 0), phased: false), pages: 5) }
        check(paging.page == 4, "a mouse wheel's notches: a page each, never past the oldest")
        check(ClaudeSpan.week.values(series, spent: false) == [0, 0, 0, 0, 4000, 0, 1000], "a week: its days, today last")
        check(ClaudeSpan.month.values(series, spent: false).count == 30 && ClaudeSpan.month.sums(series).tokens == 14000, "a month: all thirty")
        check(ClaudeSpan.week.sums(series) == (tokens: 5000, output: 80, spent: 0.5) ? true : false, "a week's, in all")
        check(ClaudeSpan.today.times(now: now).count == 4 && ClaudeSpan.week.times(now: now).last == "today"
              && ClaudeSpan.month.times(now: now).count == 6, "the times under them: \(ClaudeSpan.month.times(now: now))")
        // (now is 10:30 PM: the 24 hours begin at 11 PM the night before.)
        check(ClaudeSpan.today.start(now: now, page: 0) == at(22, 23) && ClaudeSpan.today.start(now: now, page: 1) == at(21, 23),
              "24 hours: from the hour after this one a day ago")
        check(ClaudeSpan.week.times(now: now, page: 1).contains("today") == false && ClaudeSpan.today.range(now: now, page: 0) == nil
              && ClaudeSpan.today.range(now: now, page: 1)?.isEmpty == false, "a page back: no today, its span said: \(ClaudeSpan.today.range(now: now, page: 1) ?? "")")

        // Both accounts' transcripts: a chat copied to the other counted once, for whoever had it first.
        let roots = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-transcripts-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: roots)
        defer { try? FileManager.default.removeItem(at: roots) }
        let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60))
        func reply(_ id: String, _ tokens: Int) -> String {
            #"{"type":"assistant","timestamp":"\#(stamp)","requestId":"r-\#(id)","cwd":"/tmp/x","message":{"id":"\#(id)","model":"claude-opus-5-5","usage":{"input_tokens":\#(tokens),"output_tokens":10}}}"#
        }
        func write(_ root: String, _ lines: [String]) {
            let folder = roots.appendingPathComponent(root).appendingPathComponent("projects/-tmp-x", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("chat.jsonl"), atomically: true, encoding: .utf8)
        }
        write("school", [reply("m1", 100), reply("m2", 200)])
        Thread.sleep(forTimeInterval: 1.1)  // the copy made after, as claude-swap's is
        write("personal", [reply("m1", 100), reply("m2", 200), reply("m3", 400)])
        let reader = TranscriptReader { [("", roots.appendingPathComponent("school/projects")), ("p", roots.appendingPathComponent("personal/projects"))] }
        let tallied2 = reader.refresh()
        let school = tallied2.accounts[""]?.daily.last ?? -1, other = tallied2.accounts["p"]?.daily.last ?? -1
        check(school == 320 && other == 410, "the copied replies school's, the new one personal's: \(school), \(other)")
        check(tallied2.today == 730, "each reply once in all: \(tallied2.today)")
        check(ClaudeLimit.describe(used2, account: personal).hasPrefix("2% of your personal account's 5-hour window used"), "its hint: whose")
        check(ClaudeLimit.isBackedOff(misread: 2, asked: now.addingTimeInterval(-60), now: now)
              && !ClaudeLimit.isBackedOff(misread: 2, asked: now.addingTimeInterval(-3700), now: now)
              && !ClaudeLimit.isBackedOff(misread: 1, asked: now, now: now), "twice not said: left an hour, that account only")

        // Commits, hour by hour.
        let noon = at(24, 12)
        let made = [("oyl", at(24, 9, 5)), ("oyl", at(24, 9, 40)), ("toyl", at(24, 11)), ("oyl", at(23, 22)), ("oyl", at(24, 13))]
            .map { (repo: $0.0, time: $0.1) }
        var cal = calendar
        cal.timeZone = la
        let tallied = CommitTimeline.tally(made, repositories: 2, now: noon, calendar: cal)
        check(tallied.today == 3 && tallied.hourly[9] == 2 && tallied.hourly[11] == 1 && tallied.hour == 12, "today's, by hour (none from yesterday, none to come)")
        check(tallied.lastFiveHours == 3 && tallied.busiest == "oyl", "the last five hours', and the busiest")
        check(tallied.daily.last == 3 && tallied.daily[CommitTimeline.days - 2] == 1 && tallied.count(in: .week) == 4,
              "each day's, today last: \(tallied.daily.suffix(3))")
        check(tallied.weekly.reduce(0, +) == 4 && tallied.count(in: .year) == 4 && tallied.bars(.month).count == 30 && tallied.bars(.year).count == 53,
              "each week's, and the bars for each span")
        check(tallied.busiestIn[.week] == "oyl" && CommitRow.says(tallied, span: .week) == "4 past week · 3 today"
              && CommitRow.says(CommitTimeline.Totals(repositories: 2), span: .month) == "none, the past month", "said, for a span")
        check(Calendar.current.component(.weekday, from: CommitTimeline.since(noon)) == 1, "read from a Sunday, as the grid's weeks begin")
        check(CommitRow.says(tallied) == "3 today · 3 last 5 h" && CommitRow.says(nil) == "reading git…"
              && CommitRow.says(CommitTimeline.Totals(repositories: 0)) == "no repositories yet"
              && CommitRow.says(CommitTimeline.Totals(repositories: 3)) == "none today", "said")

        // From git itself, in a scratch repository.
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("oyl-commits-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: repo)
        try? FileManager.default.createDirectory(at: repo.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repo) }
        let path = repo.path
        _ = CommitTimeline.git(["-C", path, "init", "-q"])
        _ = CommitTimeline.git(["-C", path, "config", "user.email", "me@example.com"])
        _ = CommitTimeline.git(["-C", path, "config", "user.name", "Me"])
        _ = CommitTimeline.git(["-C", path, "config", "commit.gpgsign", "false"])
        _ = CommitTimeline.git(["-C", path, "commit", "-q", "--allow-empty", "-m", "one"])
        _ = CommitTimeline.git(["-C", path, "commit", "-q", "--allow-empty", "-m", "two"])
        _ = CommitTimeline.git(["-C", path, "commit", "-q", "--allow-empty", "-m", "theirs", "--author", "Someone <other@example.com>"])
        let mine = CommitTimeline.commits(in: path, since: Date().addingTimeInterval(-3600))
        check(mine.count == 2, "only yours, by the repository's own email: \(mine.count)")
        let root = CommitTimeline.root(repo.appendingPathComponent("sub").path)
        check(root.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == repo.resolvingSymlinksInPath().path, "a folder in it: its repository")
        check(CommitTimeline.root(FileManager.default.temporaryDirectory.appendingPathComponent("nowhere-\(getpid())").path) == nil, "no folder: none")
        let store = CommitTimeline(defaults: UserDefaults(suiteName: "local.scratch.oyl-commits")!)
        check(store.repositories.isEmpty, "none remembered to begin with")
        UserDefaults(suiteName: "local.scratch.oyl-commits")!.removeObject(forKey: CommitTimeline.reposKey)
        try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/local.scratch.oyl-commits.plist")

        guard let folder else { return }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let row = VStack(alignment: .leading, spacing: 8) { ForEach(GitHubSpan.allCases, id: \.self) { CommitRow(span: $0, given: tallied) } }
                .padding(16)
                .frame(width: 420, alignment: .leading)
                .background(look == .midnight ? Midnight.ink : Color.black)
                .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: row.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "commits \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("commits-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "commits-\(name) drawn")
        }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let rows = VStack(alignment: .leading, spacing: 10) {
                ForEach([19, 85, 97], id: \.self) { percent in
                    let model: BarLimitModel = {
                        let model = BarLimitModel()
                        model.theme = look
                        model.windows = [BarLimitView.Window(reading: ClaudeLimit.Reading(percent: percent, resets: at(24, 3, 9), at: now))]
                        model.shown = true
                        model.height = 32
                        return model
                    }()
                    HStack(spacing: 0) {
                        Color.black.frame(width: 120, height: 32)
                        BarLimitView(model: model).frame(width: BarLimitView.width(model), height: 32)
                    }
                }
                ForEach([(5, 2), (85, 30), (97, 12)], id: \.0) { work, other in
                    let model: BarLimitModel = {
                        let model = BarLimitModel()
                        model.theme = look
                        model.windows = [BarLimitView.Window(initial: "S", mark: 0, reading: ClaudeLimit.Reading(percent: work, resets: at(24, 3, 9), at: now)),
                                         BarLimitView.Window(initial: "P", mark: 1, reading: ClaudeLimit.Reading(percent: other, resets: at(24, 3, 39), at: now))]
                        model.shown = true
                        model.height = 32
                        return model
                    }()
                    HStack(spacing: 0) {
                        Color.black.frame(width: 120, height: 32)
                        BarLimitView(model: model).frame(width: BarLimitView.width(model), height: 32)
                    }
                }
            }
            .padding(16)
            .background(look == .midnight ? Color(white: 0.3) : Color(white: 0.85))
            .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: rows.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "bar \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("bar-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "bar-\(name) drawn")
        }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let rows = VStack(alignment: .leading, spacing: 10) {
                ForEach([3, 42, 87, 98], id: \.self) { percent in
                    ClaudeWindowRow(reading: ClaudeLimit.Reading(percent: percent, resets: at(24, 3, 9), at: now), now: now)
                }
                ClaudeWindowRow(reading: nil, now: now)
                Divider()
                ClaudeWindowRow(reading: used5, account: .default, mark: 0, now: now)
                ClaudeWindowRow(reading: ClaudeLimit.Reading(percent: 64, resets: at(24, 3, 39), at: now,
                                                             week: .init(percent: 77, resets: at(26, 13, 0))), account: personal, mark: 1, now: now)
                ClaudeWindowRow(reading: nil, account: personal, mark: 1, now: now)
            }
            .padding(16)
            // About the usage page's own width (the open notch, with every tab, less its margins).
            .frame(width: 740, alignment: .leading)
            .background(look == .midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: rows.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("limit-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "limit-\(name) drawn")
        }
        // Another computer's usage, as it's sent over the tailnet.
        let sentAt = Int(now.timeIntervalSince1970)
        let body = #"{"device":"PC","account":"Personal","models":["claude-opus-5-5","claude-sonnet-5-5"],"rows":[[\#(sentAt - 1800),0,1000,100,400,100,9000,0,1],[\#(sentAt - 90000),1,500,50,0,0,0,1,0],[\#(sentAt),7,1,1,1,1,1,0,0],[\#(sentAt),0,-5,1,1,1,1,0,0],[\#(sentAt),0,1,1]]}"#
        let pc = RemoteUsage.decode(Data(body.utf8), now: now)
        check(pc?.name == "PC" && pc?.account == "personal" && pc?.replies.count == 2, "read: its name, its account, its good rows only (\(pc?.replies.count ?? -1))")
        check(pc?.replies.first?.model == "claude-opus-5-5" && pc?.replies.first?.writes == 400 && pc?.replies.first?.hourWrites == 100
              && pc?.replies.last?.fast == true, "each row's numbers")
        check(RemoteUsage.decode(Data("not json".utf8), now: now) == nil && RemoteUsage.decode(Data(#"{"device":" ","account":"x","models":[],"rows":[]}"#.utf8), now: now) == nil
              && RemoteUsage.decode(Data(("{\"device\":\"" + String(repeating: "x", count: 41) + "\",\"account\":\"p\",\"models\":[],\"rows\":[]}").utf8), now: now) == nil,
              "not what's sent, or no name, or too long a one: nothing")
        check(RemoteUsage.matches("abc123", "abc123") && !RemoteUsage.matches("abc124", "abc123") && !RemoteUsage.matches("abc", "abc123")
              && !RemoteUsage.matches("", ""), "the code, all of it")
        if let pc {
            let pcSeries = RemoteUsage.series(pc.replies, now: now)
            check(pcSeries.hours.last == 1500 && pcSeries.hours[TokenUsage.hours - 2] == 0 && pcSeries.daily.last == 1500
                  && pcSeries.daily[TokenUsage.days - 2] == 550, "by hour and day, as this Mac's: \(pcSeries.daily.suffix(2))")
            check((pcSeries.hoursSpend.last ?? 0) > 0.01 && pcSeries.dailyOutput.last == 100, "priced as this Mac's are")
        }
        let large = "POST /usage HTTP/1.1\r\nContent-Length: 20000\r\n\r\n" + String(repeating: "x", count: 20000)
        check(PhoneRequest.parse(Data(large.utf8)) == .tooLarge, "the phone's limit as it was")
        if case .complete(let request) = PhoneRequest.parse(Data(large.utf8), bodyLimit: RemoteUsage.largest) {
            check(request.body.count == 20000, "a sending's bigger limit")
        } else {
            check(false, "a sending's bigger limit")
        }

        // Claude's graph, both accounts', today, a week and a month.
        var usage = TokenUsage.Totals()
        usage.hour = 16
        var schoolSeries = TokenUsage.Series(), personalSeries = TokenUsage.Series()
        // The last two days, hour by hour (4 PM now): a working day's worth each.
        let schoolDay = [0, 0, 0, 0, 0, 0, 0, 0, 0, 120, 340, 520, 260, 80, 610, 700, 380, 300, 450, 200, 90, 0, 0, 0]
        let personalDay = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 90, 140, 300, 60, 0, 220, 0, 0, 160, 240, 120, 0, 0]
        for back in 0..<48 {
            let slot = TokenUsage.hours - 1 - back, hourOfDay = ((16 - back) % 24 + 24) % 24
            schoolSeries.hours[slot] = schoolDay[hourOfDay] * (back < 24 ? 1000 : 800)
            personalSeries.hours[slot] = personalDay[hourOfDay] * (back < 24 ? 1000 : 1200)
            schoolSeries.hoursSpend[slot] = Double(schoolSeries.hours[slot]) / 40_000
            personalSeries.hoursSpend[slot] = Double(personalSeries.hours[slot]) / 50_000
        }
        for day in 0..<TokenUsage.days {
            schoolSeries.daily[day] = (day % 7 == 5 || day % 7 == 6 ? 400 : 2600 + 90 * (day * 7 % 11)) * 1000
            personalSeries.daily[day] = day >= TokenUsage.days - 3 ? [800, 1400, 810][day - TokenUsage.days + 3] * 1000 : 0
            schoolSeries.dailySpend[day] = Double(schoolSeries.daily[day]) / 40_000
            personalSeries.dailySpend[day] = Double(personalSeries.daily[day]) / 50_000
            schoolSeries.dailyOutput[day] = schoolSeries.daily[day] / 30
            personalSeries.dailyOutput[day] = personalSeries.daily[day] / 30
        }
        schoolSeries.hoursOutput = schoolSeries.hours.map { $0 / 30 }
        personalSeries.hoursOutput = personalSeries.hours.map { $0 / 30 }
        // Some of school's without you: most of three hours, and a share of yesterday.
        for back in [1, 2, 3] { schoolSeries.hoursWithoutYou[TokenUsage.hours - 1 - back] = schoolSeries.hours[TokenUsage.hours - 1 - back] * 3 / 4 }
        schoolSeries.dailyWithoutYou[TokenUsage.days - 2] = schoolSeries.daily[TokenUsage.days - 2] / 3
        usage.accounts = ["": schoolSeries, personal.id: personalSeries]
        // And the PC's, on personal's.
        var pcShare = TokenUsage.Series()
        for back in 0..<20 { pcShare.hours[TokenUsage.hours - 1 - back] = (back % 4 == 0 ? 0 : 150 + 20 * back) * 1000 }
        pcShare.daily[TokenUsage.days - 1] = 2_000_000; pcShare.daily[TokenUsage.days - 2] = 900_000
        pcShare.hoursSpend = pcShare.hours.map { Double($0) / 50_000 }
        pcShare.dailySpend = pcShare.daily.map { Double($0) / 50_000 }
        // The PC's on both accounts: its school's chats sent apart from its personal's.
        var pcSchool = pcShare
        pcSchool.daily = pcShare.daily.map { $0 / 2 }; pcSchool.hours = pcShare.hours.map { $0 / 3 }
        pcSchool.dailySpend = pcSchool.daily.map { Double($0) / 50_000 }; pcSchool.hoursSpend = pcSchool.hours.map { Double($0) / 50_000 }
        usage.remote = [TokenUsage.RemoteShare(device: "PC", account: "personal", series: pcShare),
                        TokenUsage.RemoteShare(device: "PC", account: "school", series: pcSchool)]
        let sent = { (account: String) in RemoteUsage.Device(name: "PC", account: account, heard: Date(), replies: []) }
        check(RemoteUsage.key(sent("school")) != RemoteUsage.key(sent("personal")), "one PC's two accounts kept apart")
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            for (span, page, only) in ClaudeSpan.allCases.map({ ($0, 0, "") }) + [(ClaudeSpan.today, 1, ""), (ClaudeSpan.week, 1, ""), (ClaudeSpan.week, 0, personal.name), (ClaudeSpan.week, 0, "pointed")] {
                UserDefaults.standard.set(span.rawValue, forKey: "usage.claudeSpan")
                UserDefaults.standard.set(only == "pointed" ? "" : only, forKey: ClaudeGraph.onlyKey)
                let graph = ClaudeGraph(totals: usage, accounts: [.default, personal], now: at(26, 16, 20), startingPage: page, swipes: false,
                                        pointedAt: only == "pointed" ? 5 : nil)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .frame(width: Layout.expandedWidth, height: ClaudeGraph.height(accounts: 2) + 20)
                    .background(look == .midnight ? Midnight.ink : Color.black)
                    .environment(\.notchTheme, look)
                let renderer = ImageRenderer(content: graph.transaction { $0.animation = nil; $0.disablesAnimations = true })
                renderer.scale = 2
                guard let image = renderer.cgImage else { check(false, "graph \(name): no picture"); continue }
                let url = URL(fileURLWithPath: folder).appendingPathComponent("graph-\(name)-\(span.rawValue)\(page > 0 ? "-back" : "")\(only.isEmpty ? "" : "-" + (only == "pointed" ? "pointed" : "personal")).png")
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                check(FileManager.default.fileExists(atPath: url.path), "graph-\(name)-\(span.rawValue) drawn")
            }
        }
        UserDefaults.standard.removeObject(forKey: "usage.claudeSpan")
        UserDefaults.standard.removeObject(forKey: ClaudeGraph.onlyKey)

        // The system's part of the usage page, close, with a battery and three busy apps.
        let stats = SystemStats()
        stats.snapshot = .init(cpu: 0.34, memoryUsed: 11.2 * 1_073_741_824, memoryTotal: 16 * 1_073_741_824, down: 1_300_000, up: 42_000,
                               battery: 85, charging: true,
                               busiest: [.init(pid: 1, name: "Safari", cpu: 0.42), .init(pid: 2, name: "Xcode", cpu: 0.18), .init(pid: 3, name: "WindowServer", cpu: 0.09)],
                               ownCPU: 0.02, ownMemory: 84 * 1_048_576, chipTemp: 51.4, batteryTemp: 38.6)
        stats.history = (0..<30).map { 0.2 + 0.15 * sin(Double($0) / 3) }
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let page = ActivityPage(stats: stats).system
                .padding(.horizontal, 24)
                .frame(width: Layout.expandedWidth, height: Layout.activitySystemHeight + 12, alignment: .top)
                .background(look == .midnight ? Midnight.ink : Color.black)
                .environment(\.notchTheme, look)
            let renderer = ImageRenderer(content: page.transaction { $0.animation = nil; $0.disablesAnimations = true })
            renderer.scale = 2
            guard let image = renderer.cgImage else { check(false, "system \(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("system-\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(FileManager.default.fileExists(atPath: url.path), "system-\(name) drawn")
        }
    }
}
