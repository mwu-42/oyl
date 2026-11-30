import AppKit
import SwiftUI

/// The GitHub grid: GitHub's answer read, `gh` run (fake ones, scripts in a scratch folder:
/// signed in, signed out, failing, hung, missing), the last grid kept, the months placed, the day
/// under the pointer found; and pictures of the row in both looks. Made-up contributions; GitHub
/// itself is never asked.
@MainActor
enum GitHubTest {
    /// A year of made-up days to Monday, November 23, 2026, Sunday-started weeks.
    static func madeUp() -> GitHubContributions.Grid {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let end = calendar.date(from: DateComponents(year: 2026, month: 11, day: 23))!
        let start = calendar.date(byAdding: .day, value: -365, to: end)!
        let first = calendar.date(byAdding: .day, value: -(calendar.component(.weekday, from: start) - 1), to: start)!
        var weeks: [[GitHubContributions.Day]] = [], week: [GitHubContributions.Day] = []
        var r: UInt64 = 11
        var day = first, total = 0
        while day <= end {
            r = r &* 6364136223846793005 &+ 1442695040888963407
            let roll = Int(r >> 33) % 100
            let weekday = calendar.component(.weekday, from: day) - 1
            let count = roll < 35 ? 0 : roll < 60 ? 1 + roll % 3 : roll < 85 ? 4 + roll % 5 : 10 + roll % 14
            let level = count == 0 ? 0 : count < 3 ? 1 : count < 6 ? 2 : count < 10 ? 3 : 4
            let c = calendar.dateComponents([.year, .month, .day], from: day)
            week.append(.init(date: String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!), weekday: weekday, count: count, level: level))
            total += count
            if weekday == 6 { weeks.append(week); week = [] }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        if !week.isEmpty { weeks.append(week) }
        return .init(login: "someone", total: total, weeks: weeks, read: Date(timeIntervalSince1970: 1_795_000_000))
    }

    static func reply(_ grid: GitHubContributions.Grid) -> String {
        let names = ["NONE", "FIRST_QUARTILE", "SECOND_QUARTILE", "THIRD_QUARTILE", "FOURTH_QUARTILE"]
        let weeks = grid.weeks.map { week in
            "{\"contributionDays\":[" + week.map { "{\"date\":\"\($0.date)\",\"weekday\":\($0.weekday),\"contributionCount\":\($0.count),\"contributionLevel\":\"\(names[$0.level])\"}" }.joined(separator: ",") + "]}"
        }
        return "{\"data\":{\"viewer\":{\"login\":\"\(grid.login)\",\"contributionsCollection\":{\"contributionCalendar\":{\"totalContributions\":\(grid.total),\"weeks\":[" + weeks.joined(separator: ",") + "]}}}}}"
    }

    static func run(render folder: String?) {
        let check = Harness.check
        let grid = madeUp()
        check(grid.weeks.count == 53, "a year is 53 weeks (\(grid.weeks.count))")
        check(grid.weeks.last?.count == 2 && grid.weeks.first?.count == 7, "the last week's short, Sunday and Monday")

        // GitHub's answer.
        let json = reply(grid)
        let read = Date(timeIntervalSince1970: 1_795_000_000)
        let parsed = GitHubContributions.parse(Data(json.utf8), read: read)
        check(parsed == grid, "the answer reads back as the grid")
        let odd = #"{"data":{"viewer":{"login":"x","contributionsCollection":{"contributionCalendar":{"totalContributions":5,"weeks":[{"contributionDays":[]},{"contributionDays":[{"date":"2026-11-22","weekday":0,"contributionCount":5,"contributionLevel":"SOMETHING_NEW"},{"date":"2026-11-23","weekday":1,"contributionCount":0,"contributionLevel":"SOMETHING_NEW"}]}]}}}}}"#
        let oddly = GitHubContributions.parse(Data(odd.utf8), read: read)
        check(oddly?.weeks.count == 1, "an empty week's left out")
        check(oddly?.weeks.first?.map(\.level) == [1, 0], "a level it doesn't know: some, or none")
        check(GitHubContributions.parse(Data(#"{"errors":[{"message":"Something went wrong"}]}"#.utf8), read: read) == nil, "an error isn't a grid")
        check(GitHubContributions.parse(Data("<html>".utf8), read: read) == nil, "nonsense isn't a grid")
        check(GitHubContributions.parse(Data(#"{"data":{"viewer":{"login":"x","contributionsCollection":{"contributionCalendar":{"totalContributions":0,"weeks":[]}}}}}"#.utf8), read: read) == nil,
              "no weeks isn't a grid")

        // Running gh: fakes.
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("oyl-github-\(getpid())", isDirectory: true)
        defer { try? files.removeItem(at: scratch) }
        try? files.createDirectory(at: scratch, withIntermediateDirectories: true)
        func script(_ name: String, _ body: String) -> URL {
            let url = scratch.appendingPathComponent(name)
            try! ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
            try! files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }
        let answer = scratch.appendingPathComponent("answer.json")
        try! Data(json.utf8).write(to: answer)
        let asked = scratch.appendingPathComponent("asked.txt")
        let good = script("gh", "printf '%s\\n' \"$@\" > '\(asked.path)'\necho \"prompt=$GH_PROMPT_DISABLED notify=$GH_NO_UPDATE_NOTIFIER\" >> '\(asked.path)'\ncat '\(answer.path)'\n")
        if case .success(let got) = GitHubContributions.fetch(tool: good) {
            check(got.weeks == grid.weeks && got.total == grid.total && got.login == "someone", "gh's answer is the grid")
        } else {
            check(false, "gh's answer wasn't read")
        }
        let args = (try? String(contentsOf: asked, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        check(args.prefix(3) == ["api", "graphql", "-f"], "asked as gh api graphql -f")
        check(args.count > 3 && args[3].hasPrefix("query=query { viewer { login contributionsCollection"), "with the query")
        check(args.last == "prompt=1 notify=1", "with no prompts and no update notices")
        let signedOut = script("out", "echo 'To get started with GitHub CLI, please run:  gh auth login' >&2\nexit 4\n")
        check(GitHubContributions.fetch(tool: signedOut) == .failure(.signedOut), "signed out, it says so")
        let failing = script("fail", "echo 'error connecting to api.github.com' >&2\nexit 1\n")
        check(GitHubContributions.fetch(tool: failing) == .failure(.failed), "can't reach GitHub")
        let garbled = script("garbled", "echo 'not json'\n")
        check(GitHubContributions.fetch(tool: garbled) == .failure(.failed), "an answer that isn't one")
        let hung = script("hung", "exec sleep 20\n")
        let began = Date()
        check(GitHubContributions.fetch(tool: hung, patience: 1) == .failure(.failed), "a hung gh is given up on")
        check(Date().timeIntervalSince(began) < 5, "after its patience runs out (\(Date().timeIntervalSince(began)) s)")
        check(GitHubContributions.fetch(tool: nil) == .failure(.noTool), "no gh at all")
        check(GitHubContributions.tool(home: scratch.appendingPathComponent("nobody")) == GitHubContributions.tool(home: scratch.appendingPathComponent("nobody2")),
              "found the same wherever home is, outside it")

        // Kept between launches; trouble doesn't lose it.
        let suite = "local.oyl.test.github.\(getpid())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GitHubContributions(defaults: defaults)
        check(store.grid == nil, "nothing read at first")
        store.take(.failure(.signedOut))
        check(store.trouble == .signedOut && store.grid == nil, "trouble, with nothing yet")
        store.take(.success(grid))
        check(store.grid == grid && store.trouble == nil, "a grid read clears the trouble")
        store.take(.failure(.failed))
        check(store.grid == grid && store.trouble == .failed, "trouble after keeps the grid")
        check(GitHubContributions(defaults: defaults).grid == grid, "and it's there next launch")

        // The months over it.
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let months = GitHubContributions.months(grid.weeks, names: names)
        check(months.map(\.name) == ["Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"],
              "each month once, the first (too near) left out: \(months.map(\.name))")
        check(months.allSatisfy { grid.weeks[$0.week].first.flatMap { GitHubContributions.month(of: $0.date) } == names.firstIndex(of: $0.name)! + 1 },
              "each over the week it starts in")
        check(zip(months, months.dropFirst()).allSatisfy { $1.week - $0.week >= 3 }, "none crowding the next")
        check(GitHubContributions.said("2026-11-05", names: names) == "Nov 5", "a day said: Nov 5")
        check(GitHubContributions.said("garbled", names: names) == "garbled", "something else, as it is")

        // The day under the pointer.
        let layout = ContributionLayout(size: CGSize(width: 330, height: Layout.githubHeight), weeks: grid.weeks.count)
        check(layout.origin.y + 7 * layout.pitch <= Layout.githubHeight + 0.01, "seven rows fit under the months")
        check(abs(layout.origin.x + CGFloat(grid.weeks.count) * layout.pitch - 330) < 0.01, "against the right")
        var found = 0, wrong = 0
        for (index, week) in grid.weeks.enumerated() {
            for day in week {
                let square = layout.rect(week: index, weekday: day.weekday)
                for point in [CGPoint(x: square.midX, y: square.midY), CGPoint(x: square.minX + 0.2, y: square.maxY - 0.2)] {
                    if layout.day(at: point, in: grid.weeks) == day { found += 1 } else { wrong += 1 }
                }
            }
        }
        check(wrong == 0 && found == 2 * grid.weeks.reduce(0) { $0 + $1.count }, "every day found where it's drawn (\(found), \(wrong) wrong)")
        let lastWeek = grid.weeks.count - 1
        check(layout.day(at: layout.center(week: lastWeek, weekday: 4), in: grid.weeks) == nil, "nothing where Thursday hasn't come yet")
        check(layout.day(at: CGPoint(x: layout.origin.x - 2, y: 30), in: grid.weeks) == nil, "nothing left of the grid")
        check(layout.day(at: CGPoint(x: 200, y: 3), in: grid.weeks) == nil, "nothing among the months")

        // The last week's or month's: a day to a column, in one row.
        let week = ContributionsRow.columns(grid.weeks, span: .week), month = ContributionsRow.columns(grid.weeks, span: .month)
        let days = grid.weeks.flatMap { $0 }
        check(week.count == 7 && month.count == 30 && week.allSatisfy { $0.count == 1 && $0[0].weekday == 0 }, "short spans: one row of days")
        check(week.last?.first?.date == days.last?.date && ContributionsRow.columns(grid.weeks, span: .year) == grid.weeks, "today last; the year as it is")
        check(ContributionsRow.total(grid, span: .week) == days.suffix(7).reduce(0) { $0 + $1.count } && ContributionsRow.total(grid, span: .year) == grid.total,
              "each span's total")
        let row = ContributionLayout(size: CGSize(width: 330, height: Layout.githubHeight), weeks: 7, rows: 1)
        check(row.cell > 30 && row.rect(week: 6, weekday: 0).maxX <= 330.5, "a week's days, big: \(row.cell)")
        check(ContributionsRow.weekday("2026-11-23").isEmpty == false, "a day's name over it")

        guard let folder else { return }
        let pointed = grid.weeks[40][3]
        let totals: TokenUsage.Totals = {
            var t = TokenUsage.Totals()
            t.today = 1_840_000; t.lastFiveHours = 420_000; t.outputToday = 61_000; t.hour = 14
            t.hourly = (0..<24).map { $0 < 9 || $0 > 14 ? 0 : 40_000 + $0 * 9_000 }
            t.spentToday = 12.4; t.spentLastFiveHours = 3.1
            t.hourlySpend = t.hourly.map { Double($0) / 150_000 }
            return t
        }()
        for (name, look) in [("gargoyle", NotchTheme.standard), ("midnight", NotchTheme.midnight)] {
            let midnight = look == .midnight
            let view = VStack(alignment: .leading, spacing: 8) {
                ContributionsRow(grid: grid, trouble: nil, reading: false)
                ContributionsRow(grid: grid, trouble: nil, reading: false, span: .month)
                ContributionsRow(grid: grid, trouble: nil, reading: false, span: .week)
                ContributionsRow(grid: grid, trouble: nil, reading: false, pointing: pointed)
                ContributionsRow(grid: nil, trouble: .signedOut, reading: false)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(width: Layout.expandedWidth, alignment: .leading)
            .background(midnight ? Midnight.ink : Color.black)
            .environment(\.notchTheme, look)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            guard let image = renderer.cgImage else { check(false, "\(name): no picture"); continue }
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            check(files.fileExists(atPath: url.path), "\(name) drawn")
        }
    }
}
