import Foundation

/// How long a first read of every account's transcripts takes, and how much is in it (counts only).
@MainActor
enum TokenTimeTest {
    static func run() {
        let reader = TranscriptReader()
        let start = Date()
        let totals = reader.refresh()
        let first = Date().timeIntervalSince(start)
        let again = Date()
        _ = reader.refresh()
        print(String(format: "first read %.2f s, again %.3f s", first, Date().timeIntervalSince(again)))
        for (id, series) in totals.accounts.sorted(by: { $0.key < $1.key }) {
            print(id.isEmpty ? "default" : "other", "days with any:", series.daily.filter { $0 > 0 }.count, "tokens today:", series.hours.suffix(24).reduce(0, +) > 0)
        }
    }
}
